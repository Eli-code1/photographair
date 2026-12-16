import SwiftUI
import IndoorAirMapperCore

/// Task 88 (code audit H15, APP-1): the app's state (`AppEnvironment`), built only once the iPad's data can be read. After
/// a restart iOS may start the process before the first unlock, when the saved settings read as defaults and the iPad's
/// ID is nil (`ProtectedDataRule`); then it waits for `protectedDataDidBecomeAvailableNotification`, or for the first
/// screen.
@MainActor @Observable final class AppEnvironmentHolder {
    private(set) var environment: AppEnvironment?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(disabled: Bool = false) {
        guard !disabled else { return }
        buildIfReady(protectedDataAvailable: nil)
        if environment == nil {
            AppLog.record("app", "launch before the iPad's data can be read: the app waits for the unlock")
            observer = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.buildIfReady(protectedDataAvailable: true) }
            }
        }
    }

    /// Builds the app's state the first time the iPad's data can be read; later calls do nothing.
    func buildIfReady(protectedDataAvailable: Bool?) {
        guard environment == nil,
              ProtectedDataRule.buildsTheApp(vendorIDKnown: UIDevice.current.identifierForVendor != nil, protectedDataAvailable: protectedDataAvailable) else { return }
        let environment = AppEnvironment.forLaunchArguments(ProcessInfo.processInfo.arguments)
        let engine = environment.syncEngine
        let tasks = SyncBackgroundTasks.shared
        tasks.engine = engine
        engine.askSystem = { tasks.apply($0) }
        engine.askRefresh = { tasks.scheduleRefresh() }
        // Task b94: after the engine is wired, so a switch changed in the Settings app (Pause Sync) holds
        // from this launch's first send on, also when iOS launches the app in the background.
        environment.settingsAppMirror?.start()
        self.environment = environment
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

@main
struct IndoorAirMapperApp: App {
    /// Task 90: registers the background tasks of the sync at launch and keeps the background
    /// upload session's completion.
    @UIApplicationDelegateAdaptor(SyncAppDelegate.self) private var appDelegate
    /// Task 88 (code audit H15): the app's state, once the iPad's data can be read.
    @State private var holder: AppEnvironmentHolder
    @State private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase

    /// Task 90: the environment is made here, at launch, so a launch by iOS in the background (where
    /// no window may show) finds the sync engine for its task. Task 88: unless the iPad's data can't be read yet.
    init() {
        _holder = State(initialValue: AppEnvironmentHolder(disabled: Self.startsRGBPrototype))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if Self.startsRGBPrototype {
                    #if DEBUG
                    LocalRGBScanPrototypeView()
                    #endif
                } else if let environment = holder.environment {
                    AppRoot(environment: environment, router: router) { rootView }
                } else {
                    Color(.systemBackground)
                        // Review H: iOS may give the iPad's ID a moment after the app shows; look again every second.
                        .task {
                            while holder.environment == nil, !Task.isCancelled {
                                holder.buildIfReady(protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable)
                                if holder.environment != nil { break }
                                try? await Task.sleep(for: .seconds(1))
                            }
                        }
                }
            }
            .preferredColorScheme(Self.uiTestColorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            guard !Self.startsRGBPrototype else { return }
            // Review should-fix 3: how long the app was away decides whether a failed people model gets fresh loads.
            if phase == .background { PersonDetectorModel.shared.leftTheFront() }
            guard phase == .active else { return }
            PersonDetectorModel.shared.cameBackToTheFront()
            holder.buildIfReady(protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable)
            guard let environment = holder.environment else { return }
            Self.keepScreenAwake()
            // Task b94: before the engine looks, so a switch changed in the Settings app counts.
            environment.settingsAppMirror?.appCameToTheFront()
            environment.syncEngine.appBecameActive()
            environment.picturePrecheck.nudge(.appCameBack)
            Self.stopCO2ReadingsPastTheirLimit(when: "the app came to the front", environment: environment)
        }
    }

    /// The first screen with its environment, and what the launch does once it shows.
    private struct AppRoot<Content: View>: View {
        let environment: AppEnvironment
        let router: AppRouter
        @ViewBuilder let content: () -> Content

        var body: some View {
            content()
                .environment(environment)
                .environment(router)
                .onAppear {
                    IndoorAirMapperApp.keepScreenAwake()
                    // Task 91 (audit H1, review finding 11): a scan set aside by a capture that ended with the app comes
                    // back first, before sending starts.
                    PendingScanRestore.settleAtLaunch(store: environment.projectStore)
                    environment.syncEngine.start()
                    // Task b110: pictures from before this launch get their look ahead of Check Pictures.
                    environment.picturePrecheck.nudge(.appOpened)
                    IndoorAirMapperApp.stopCO2ReadingsPastTheirLimit(when: "launch", environment: environment)
                    IndoorAirMapperApp.removeExportLeftovers()
                    // Task 81: the vent model loads in the background from launch (18 s the first time on an M1
                    // iPad Pro), so it is ready, or nearly, when a scan starts; nothing waits for it.
                    if environment.featureFlags.ventDetector { VentDetectorModel.shared.prepare() }
                    // Task 84: the people check's model loads in the background too, before Check Pictures needs it.
                    // Task 88 (bughunt-scan-ar.md, bug 3): only with no camera screen showing; else when the camera stops.
                    PersonDetectorModel.cameraGate.setCameraRuns(environment.arSessionManager.activeRoomID != nil)
                    if PicturePrecheckRule.startsThePeopleModelLoad(cameraRuns: environment.arSessionManager.activeRoomID != nil) {
                        PersonDetectorModel.shared.prepare()
                    }
                }
        }
    }

    /// Audit STORE-10: an export cut short and finished exports older than a day, cleaned at launch, not only by the
    /// next export. Off the main thread: a staging copy can be the size of the whole project.
    /// Review of task 93, F1: once per process, and only staging folders made before this moment.
    @MainActor private static var exportSweep = ExportLeftovers.OncePerProcess()

    @MainActor static func removeExportLeftovers() {
        guard exportSweep.claim() else { return }
        let launchedAt = Date()
        Task.detached(priority: .background) {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
            ExportLeftovers.sweep(temporaryDirectory: FileManager.default.temporaryDirectory,
                                  outputDirectories: [caches.appendingPathComponent("Exports", isDirectory: true),
                                                      caches.appendingPathComponent("ModelExports", isDirectory: true)],
                                  now: Date(), launchedAt: launchedAt)
        }
    }

    /// Build 84: a CO2 reading that reached its last safe date while the app was closed stops at that date.
    static func stopCO2ReadingsPastTheirLimit(when: String, environment: AppEnvironment) {
        Task {
            let engine = environment.syncEngine
            await CO2LimitSweep.run(store: environment.projectStore, when: when) { engine.roomChanged() }
        }
    }

    /// The iPad stays awake for as long as the app is in front. Nobody touches the screen while
    /// walking around a room, and a screen lock interrupts the AR session, after which the
    /// position in the room has to be confirmed again. It applies to this app only: the iPad
    /// follows its own Auto-Lock setting again as soon as the app is left.
    static func keepScreenAwake() {
        UIApplication.shared.isIdleTimerDisabled = true
        AppLog.record("app", "screen stays awake while the app is in front")
    }

    @ViewBuilder
    private var rootView: some View {
        let root = firstScreen
        #if DEBUG
        // Shows the device self test instead of the app when it was asked for (see DeviceSelfTest.swift),
        // or the annotation form harness for UI tests (see AnnotateFormHarness.swift).
        // Task 58: or the outlines of the scan with their badges (see ScanOverlayHarness.swift).
        // The iPad's self-driving mode (IPadDrive.swift), when it was asked for.
        // Task b109: or a scan of a new room with a simulated location (see RoomLocationHarness.swift).
        // Task 104: or the CO2 sensor guide's screen pieces (see CO2GuideHarness.swift).
        PictureCheckSelfTestGate { IPadDriveGate { ScanCompleteHarnessGate { ScanOverlayHarnessGate { CO2GuideHarnessGate { AnnotateFormHarnessGate { DeviceSelfTestGate { RoomLocationHarnessGate { root } } } } } } } }
        #else
        root
        #endif
    }

    /// Build 84: a device without LiDAR opens to one calm screen (`LiDARGate`). The simulator always opens
    /// the app; `-uiTestingNoLiDAR` (debug builds) forces the screen there for its picture and test.
    @ViewBuilder
    private var firstScreen: some View {
        if Self.showsNeedsLiDAR {
            NeedsLiDARView()
        } else {
            #if DEBUG
            RootView(seedsDemoProject: ProcessInfo.processInfo.arguments.contains(LaunchArgument.seedDemoProject))
            #else
            RootView(seedsDemoProject: false)
            #endif
        }
    }

    private static let showsNeedsLiDAR: Bool = {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        var forced = false
        #if DEBUG
        forced = ProcessInfo.processInfo.arguments.contains(LaunchArgument.uiTestingNoLiDAR)
        #endif
        return LiDARGate.firstScreen(hasLiDAR: DeviceCapability.isLiDARSupported, isSimulator: isSimulator,
                                     forcedNoLiDAR: forced) == .needsLiDAR
    }()

    /// The camera-only test, debug builds only: from the home screen on a device without LiDAR, or with
    /// `-rgbPrototype` (`CameraOnlyTestLaunch`). UI tests, the simulator and an iPad with LiDAR get the ordinary app.
    private static let startsRGBPrototype: Bool = {
        #if DEBUG
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        return CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: ProcessInfo.processInfo.arguments,
                                          hasLiDAR: DeviceCapability.isLiDARSupported, isSimulator: isSimulator)
        #else
        return false
        #endif
    }()

    /// UI tests only: `-uiTestingDarkMode` opens the app in dark mode, for the contrast test.
    private static var uiTestColorScheme: ColorScheme? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestingDarkMode") { return .dark }
        #endif
        return nil
    }
}
