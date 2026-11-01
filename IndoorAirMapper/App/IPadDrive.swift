#if DEBUG
// Debug builds only: none of this is in a Release build. Runs the app's real code on a real iPad with
// no taps and no one moving it, for when XCUITest can't run there:
//
//   xcrun devicectl device process launch --device <id> --terminate-existing edu.wisc.pathology.IndoorAirMapper.dev -- -ipadDrive <scenario>
//
// Scenarios: aranet, background (IPadDriveAranet.swift), ar (IPadDriveAR.swift), screens
// (IPadDriveScreens.swift). A run uses a store folder of its own in the temporary folder, never the
// iPad's own projects. It writes Documents/ipad-drive-<scenario>.log, one line per check, and ends
// with DRIVE FINISHED. A build with a key for the lab refuses to run at all.

import AVFoundation
import CoreBluetooth
import IndoorAirMapperCore
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class IPadDrive {
    /// What the real screen shows now.
    private(set) var screen: AnyView?
    /// A new value for every view shown, so each is made afresh.
    private(set) var screenID = UUID()
    /// `arwalk`: what the person holding the iPad should do now, large over everything.
    var instruction: String?
    private(set) var hasFinished = false

    @ObservationIgnored let scenario: IPadDriveScenario
    @ObservationIgnored let environment: AppEnvironment
    @ObservationIgnored private let logURL: URL
    @ObservationIgnored private var passed = 0
    @ObservationIgnored private var failed = 0
    @ObservationIgnored private var askedOwner = 0
    /// Camera pictures saved in this run (`maximumCameraPictures`).
    @ObservationIgnored var cameraPicturesSaved = 0
    static let maximumCameraPictures = 3
    /// How long the iPad's permission question is waited for, in case the owner is there to answer it.
    static let ownerAnswerSeconds = 120.0
    /// The trip through the background of the `background` scenario.
    @ObservationIgnored var leftTheFront = false
    @ObservationIgnored var cameBackToTheFront = false

    var store: any ProjectStoring { environment.projectStore }

    init(scenario: IPadDriveScenario, environment: AppEnvironment) {
        self.scenario = scenario
        self.environment = environment
        logURL = Self.documents.appendingPathComponent(scenario.logFileName)
    }

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    // MARK: The store and the switches of a drive

    /// A store of its own for this run. It stays where it is: the temporary folder is the iPad's to
    /// clear, and the drive deletes nothing.
    static func temporaryStore(for arguments: [String]) -> ProjectStore? {
        guard let scenario = IPadDriveScenario.requested(in: arguments) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ipad-drive-store-\(scenario.rawValue)-\(stamp)", isDirectory: true)
        return ProjectStore(rootDirectory: root)
    }

    /// Nothing that saves camera pictures by itself. A screen that needs a switch turns it on for itself.
    static var flags: FeatureFlags {
        var flags = FeatureFlags.defaults
        flags.automaticHVACDetection = false
        flags.hvacTrainingDataCapture = false
        flags.datasetFrameCapture = false
        flags.scanVentHighlights = false
        flags.ventTypeSuggestion = false
        flags.worldMapPersistence = true
        return flags
    }

    // MARK: A run

    func run() async {
        try? Data().write(to: logURL)
        write("DRIVE STARTED scenario=\(scenario.rawValue) at=\(ISO8601DateFormatter().string(from: Date())) \(deviceFacts)")
        // The hard rule: nothing goes to the lab. A build with a key does nothing at all.
        guard !environment.syncEngine.isSetUp else {
            fail("no key in this build", "this build has a key for the lab, so the drive ran nothing")
            finish()
            return
        }
        pass("no key in this build", "sync isSetUp=false")
        UIApplication.shared.isIdleTimerDisabled = true
        let watchdog = Task { [weak self, scenario] in
            try? await Task.sleep(for: .seconds(scenario.longestSeconds))
            guard !Task.isCancelled, let self, !self.hasFinished else { return }
            self.fail("the run", "ran past its limit of \(Int(scenario.longestSeconds)) s")
            self.finish()
        }
        do {
            switch scenario {
            case .aranet: try await runAranet()
            case .background: try await runBackground()
            case .ar: try await runAR()
            case .arwalk: try await runAR(walks: true)
            case .screens: try await runScreens()
            }
        } catch {
            fail("the run", "stopped on an error: \(String(describing: error))")
        }
        watchdog.cancel()
        instruction = nil
        show(nil)
        environment.hvacPipeline.stop()
        environment.arSessionManager.endRoom()
        finish()
    }

    private func finish() {
        guard !hasFinished else { return }
        write("SUMMARY pass=\(passed) fail=\(failed) needsOwner=\(askedOwner)")
        write(IPadDriveLog.finished)
        hasFinished = true
    }

    private var deviceFacts: String {
        let info = Bundle.main.infoDictionary
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "bundle=\(Bundle.main.bundleIdentifier ?? "?") build=\(info?["CFBundleVersion"] as? String ?? "?") device=\(machine) os=\(UIDevice.current.systemVersion)"
    }

    // MARK: The results file

    func pass(_ check: String, _ facts: String = "") {
        passed += 1
        write(IPadDriveLog.line(.pass, check: check, facts: facts))
    }

    func fail(_ check: String, _ facts: String = "") {
        failed += 1
        write(IPadDriveLog.line(.fail, check: check, facts: facts))
    }

    func note(_ check: String, _ facts: String = "") {
        write(IPadDriveLog.line(.note, check: check, facts: facts))
    }

    func needsOwner(_ what: String) {
        askedOwner += 1
        write(IPadDriveLog.needsOwner(what))
    }

    func check(_ isGood: Bool, _ check: String, _ facts: String = "") {
        if isGood {
            pass(check, facts)
        } else {
            fail(check, facts)
        }
    }

    /// A line for the script on the Mac to act on.
    func signal(_ line: String) {
        write(line)
    }

    private func write(_ line: String) {
        guard !hasFinished else { return }
        print("IPADDRIVE \(line)")
        fflush(stdout)
        AppLog.record("drive", line)
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL)
        }
    }

    // MARK: Helpers of every scenario

    func show<Content: View>(_ view: Content) {
        screen = AnyView(view)
        screenID = UUID()
    }

    func show(_ nothing: AnyView?) {
        screen = nothing
        screenID = UUID()
    }

    func wait(upTo seconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    func makeRoom(named name: String) async throws -> (project: Project, room: RoomRecord) {
        let project = try await store.createProject(ProjectDraft(name: "iPad drive \(scenario.rawValue)", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: name)
        return (project, room)
    }

    /// True when the camera may be used. The iPad's question can't be tapped from here: it is
    /// left on the screen for a while, then the owner is asked to answer it.
    func cameraIsAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            pass("camera allowed")
            return true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in }
            _ = await wait(upTo: Self.ownerAnswerSeconds) { AVCaptureDevice.authorizationStatus(for: .video) != .notDetermined }
            if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                pass("camera allowed", "just now")
                return true
            }
            needsOwner("camera for the developer copy of the app: tap Allow on the iPad's question, then run this again")
            return false
        case .denied, .restricted:
            needsOwner("camera for the developer copy of the app: turn it on in Settings > Indoor Air Mapper, then run this again")
            return false
        @unknown default:
            needsOwner("camera for the developer copy of the app: its permission reads as unknown")
            return false
        }
    }

    /// Bluetooth once the real scanner has been asked to listen: ready, or the owner is asked.
    func bluetoothIsReady() async -> Bool {
        _ = await wait(upTo: Self.ownerAnswerSeconds) { CBCentralManager.authorization != .notDetermined }
        switch CBCentralManager.authorization {
        case .allowedAlways:
            break
        case .notDetermined:
            needsOwner("Bluetooth for the developer copy of the app: tap Allow on the iPad's question, then run this again")
            return false
        case .denied, .restricted:
            needsOwner("Bluetooth for the developer copy of the app: turn it on in Settings > Indoor Air Mapper, then run this again")
            return false
        @unknown default:
            needsOwner("Bluetooth for the developer copy of the app: its permission reads as unknown")
            return false
        }
        let scanner = environment.co2Sensors
        _ = await wait(upTo: 15) { scanner.access != .unknown }
        switch scanner.access {
        case .ready:
            pass("Bluetooth ready")
            return true
        case .off:
            needsOwner("Bluetooth is off on the iPad: turn it on in Settings, then run this again")
        case .refused:
            needsOwner("Bluetooth for the developer copy of the app: turn it on in Settings > Indoor Air Mapper, then run this again")
        case .unavailable, .unknown:
            fail("Bluetooth ready", "access=\(scanner.access)")
        }
        return false
    }
}

/// Shows the drive instead of the app when the launch arguments ask for it.
struct IPadDriveGate<Content: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var drive: IPadDrive?
    @ViewBuilder let content: () -> Content

    private var scenario: IPadDriveScenario? {
        IPadDriveScenario.requested(in: ProcessInfo.processInfo.arguments)
    }

    var body: some View {
        if let scenario {
            ZStack {
                Color(.systemBackground).ignoresSafeArea()
                if let screen = drive?.screen {
                    screen.id(drive?.screenID)
                } else {
                    // Under the screen of a scenario, so its screenshots don't change. The white
                    // screen alone looked like a fault.
                    Text(drive?.hasFinished == true ? IPadDriveScreenLine.finished : IPadDriveScreenLine.running)
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .padding(32)
                        .accessibilityIdentifier("ipadDrive.line")
                }
                if let instruction = drive?.instruction {
                    Text(instruction)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .padding(32)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                        .padding(32)
                        .accessibilityIdentifier("ipadDrive.instruction")
                }
            }
            .task {
                guard drive == nil else { return }
                let started = IPadDrive(scenario: scenario, environment: environment)
                drive = started
                await started.run()
            }
        } else {
            content()
        }
    }
}

private struct IPadDriveOpensBetaKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The drive's way to open the beta group of the fresh air section, which only a tap opens.
    var ipadDriveOpensBeta: Bool {
        get { self[IPadDriveOpensBetaKey.self] }
        set { self[IPadDriveOpensBetaKey.self] = newValue }
    }
}
#endif
