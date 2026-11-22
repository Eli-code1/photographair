import CoreLocation
import Foundation
import IndoorAirMapperCore

/// Task b109 (the owner, 2026-11-18: "I think location should be automatically recorded"): when a room scan starts,
/// the iPad's location is taken once and saved with the room (`RoomLocationRule`, `RoomLocationSaving`). It asks iPadOS
/// for "When In Use" only, never Always. The first time, iPadOS asks the person; the scan waits for that answer only,
/// so the question is gone before the camera session starts (a system question makes the app inactive, which would
/// interrupt a running session). It never waits for the fix itself. A no, or an approximate location, changes nothing
/// else: the room saves what the iPad gave, or nothing, and no screen asks again.
@MainActor
final class RoomLocationRecorder: NSObject {
    static let shared = RoomLocationRecorder(arguments: ProcessInfo.processInfo.arguments)

    /// The longest the scan waits for the person's answer to iPadOS's question, so a question left open can't hold it.
    static let longestAnswerWait: Duration = .seconds(30)

    private struct Attempt {
        let store: any ProjectStoring
        let projectID: UUID
        let roomID: UUID
        let startedAt: Date
        var best: RoomLocation?
    }

    private let mode: RoomLocationMode
    private var manager: CLLocationManager?
    private var attempt: Attempt?
    private var deadline: Task<Void, Never>?
    private var answerWaiters: [CheckedContinuation<Void, Never>] = []

    /// Off for `-roomLocationOff` and every launch nobody answers questions in (the UI tests, the iPad drive, the
    /// device self test: `RoomLocationSwitch`); a simulated place only in debug builds.
    private init(arguments: [String]) {
        #if DEBUG
        mode = RoomLocationSwitch.mode(arguments: arguments, allowsSimulated: true)
        assert(RoomLocationSwitch.unattendedArguments.contains(DeviceSelfTest.launchArgument), "the self test must not ask")
        assert(RoomLocationSwitch.unattendedArguments.contains(IPadDriveScenario.launchArgument), "the iPad drive must not ask")
        #else
        mode = RoomLocationSwitch.mode(arguments: arguments, allowsSimulated: false)
        #endif
        super.init()
    }

    /// Task b116: what the person last told iPadOS about this app's location, read fresh each time (the room screen
    /// reads it when it shows and when the app becomes active again after the iPad's Settings).
    var permission: LocationPermission {
        switch (manager ?? CLLocationManager()).authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorizedWhenInUse, .authorizedAlways: .allowed
        @unknown default: .notDetermined
        }
    }

    /// Task b116: whether this launch takes the real location (`RoomLocationSwitch`).
    var launchMode: RoomLocationMode { mode }

    /// Called once by `ScanFlowModel.start()` when a scan starts (Scan Again starts one too). Returns as soon as the
    /// iPad may listen, or right away when it may not; the fix is saved later, on its own.
    func takeLocationForScan(store: any ProjectStoring, projectID: UUID, roomID: UUID) async {
        switch mode {
        case .off:
            return
        case .simulated(let latitude, let longitude):
            let fix = RoomLocation(latitude: latitude, longitude: longitude, horizontalAccuracyMeters: 5, isApproximate: false, takenAt: Date())
            Task { await Self.save(fix, store: store, projectID: projectID, roomID: roomID) }
        case .live:
            await takeLiveLocation(store: store, projectID: projectID, roomID: roomID)
        }
    }

    private func takeLiveLocation(store: any ProjectStoring, projectID: UUID, roomID: UUID) async {
        let manager = self.manager ?? makeManager()
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
            await waitForTheAnswer()
        }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            break
        case .notDetermined, .denied, .restricted:
            AppLog.record("location", "not taken: the location isn't allowed")
            return
        @unknown default:
            return
        }
        // A scan that started before this one ended keeps what it heard.
        finish()
        attempt = Attempt(store: store, projectID: projectID, roomID: roomID, startedAt: Date())
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.startUpdatingLocation()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(RoomLocationRule.longestWaitSeconds))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
        AppLog.record("location", "listening for one fix, approximate=\(manager.accuracyAuthorization == .reducedAccuracy)")
    }

    private func makeManager() -> CLLocationManager {
        // Made on the main thread, so iPadOS calls the delegate there.
        let manager = CLLocationManager()
        manager.delegate = self
        self.manager = manager
        return manager
    }

    private func waitForTheAnswer() async {
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.longestAnswerWait)
            // An answer that came first cancels this; it must not wake a later scan's wait.
            guard !Task.isCancelled else { return }
            self?.resumeAnswerWaiters()
        }
        await withCheckedContinuation { answerWaiters.append($0) }
        timeout.cancel()
    }

    private func resumeAnswerWaiters() {
        let waiters = answerWaiters
        answerWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func heard(_ fixes: [RoomLocation]) {
        guard var current = attempt else { return }
        for fix in fixes where RoomLocationRule.isUsable(fix, startedAt: current.startedAt) {
            current.best = RoomLocationRule.better(current.best, fix)
        }
        attempt = current
        if RoomLocationRule.stops(best: current.best, startedAt: current.startedAt, now: Date()) {
            finish()
        }
    }

    /// Stops listening and saves the best fix heard, if any.
    private func finish() {
        deadline?.cancel()
        deadline = nil
        guard let ended = attempt else { return }
        attempt = nil
        manager?.stopUpdatingLocation()
        guard let best = ended.best else {
            AppLog.record("location", "no fix in \(Int(RoomLocationRule.longestWaitSeconds)) s, nothing saved")
            return
        }
        Task { await Self.save(best, store: ended.store, projectID: ended.projectID, roomID: ended.roomID) }
    }

    private static func save(_ fix: RoomLocation, store: any ProjectStoring, projectID: UUID, roomID: UUID) async {
        let saved = await RoomLocationSaving.save(fix, store: store, projectID: projectID, roomID: roomID)
        // The place itself is never written to the log.
        AppLog.record("location", saved
            ? "saved with the room, within \(Int(fix.horizontalAccuracyMeters.rounded())) m, approximate=\(fix.isApproximate)"
            : "not saved: the room is gone or couldn't be written")
    }
}

extension RoomLocationRecorder: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        MainActor.assumeIsolated { resumeAnswerWaiters() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let approximate = manager.accuracyAuthorization == .reducedAccuracy
        let fixes = locations.map {
            RoomLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                         horizontalAccuracyMeters: $0.horizontalAccuracy, isApproximate: approximate, takenAt: $0.timestamp)
        }
        MainActor.assumeIsolated { heard(fixes) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // `locationUnknown` only means "not yet": the wait goes on until its end. Anything else ends it now.
        if let error = error as? CLError, error.code == .locationUnknown { return }
        MainActor.assumeIsolated { finish() }
    }
}
