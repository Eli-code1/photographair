import CoreLocation
import Foundation
import IndoorAirMapperCore

/// Task b109 (the owner, 2026-11-18: "I think location should be automatically recorded"): when a room scan starts,
/// the iPad's location is measured once and held until the scan result is saved. It asks iPadOS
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
        let id: UUID
        let startedAt: Date
        var manager: CLLocationManager?
        var best: RoomLocation?
    }

    private let mode: RoomLocationMode
    private var permissionManager: CLLocationManager?
    private var attempt: Attempt?
    private var deadline: Task<Void, Never>?
    private var answerWaiters: [CheckedContinuation<Void, Never>] = []

    /// Debug builds: off for `-roomLocationOff` and every launch nobody answers questions in (the UI tests, the iPad
    /// drive, the device self test: `RoomLocationSwitch`), or a simulated place. A TestFlight build reads no launch
    /// argument (audit APP-5).
    private init(arguments: [String]) {
        #if DEBUG
        mode = RoomLocationSwitch.mode(arguments: arguments, isDebugBuild: true)
        assert(RoomLocationSwitch.unattendedArguments.contains(DeviceSelfTest.launchArgument), "the self test must not ask")
        assert(RoomLocationSwitch.unattendedArguments.contains(IPadDriveScenario.launchArgument), "the iPad drive must not ask")
        #else
        mode = RoomLocationSwitch.mode(arguments: arguments, isDebugBuild: false)
        #endif
        super.init()
    }

    /// Task b116: what the person last told iPadOS about this app's location, read fresh each time (the room screen
    /// reads it when it shows and when the app becomes active again after the iPad's Settings).
    var permission: LocationPermission {
        switch (permissionManager ?? CLLocationManager()).authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorizedWhenInUse, .authorizedAlways: .allowed
        @unknown default: .notDetermined
        }
    }

    /// Task b116: whether this launch takes the real location (`RoomLocationSwitch`).
    var launchMode: RoomLocationMode { mode }

    /// Asks before the camera is running. This step never starts an observation.
    func requestPermissionIfNeeded() async {
        guard mode == .live else { return }
        let manager = permissionManager ?? makeManager()
        permissionManager = manager
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
        await waitForTheAnswer()
    }

    /// Starts observing for this capture only, without waiting for a fix.
    func beginScan() -> UUID? {
        stopListening()
        attempt = nil
        let id = UUID()
        let startedAt = Date()
        switch mode {
        case .off:
            return nil
        case .simulated(let latitude, let longitude):
            let fix = RoomLocation(latitude: latitude, longitude: longitude, horizontalAccuracyMeters: 5, isApproximate: false, takenAt: startedAt)
            attempt = Attempt(id: id, startedAt: startedAt, best: fix)
        case .live:
            guard permission == .allowed else {
                AppLog.record("location", "not taken: the location isn't allowed")
                return nil
            }
            // A dedicated manager lets us identify callbacks queued by an earlier attempt.
            let manager = makeManager()
            attempt = Attempt(id: id, startedAt: startedAt, manager: manager)
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.startUpdatingLocation()
            deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(RoomLocationRule.longestWaitSeconds))
                guard !Task.isCancelled, let self, self.attempt?.id == id else { return }
                self.stopListening()
            }
            AppLog.record("location", "listening for one fix, approximate=\(manager.accuracyAuthorization == .reducedAccuracy)")
        }
        return id
    }

    /// Ends the observation and hands its fix to the scan's save, which may also fail.
    func takeFix(for id: UUID?) -> RoomLocation? {
        guard let id, let current = attempt, current.id == id else { return nil }
        discardScan(id)
        guard let best = current.best else { return nil }
        if mode == .live {
            guard permission == .allowed else { return nil }
            if permissionManager?.accuracyAuthorization == .reducedAccuracy, !best.isApproximate { return nil }
        }
        return best
    }

    func discardScan(_ id: UUID?) {
        guard let id, attempt?.id == id else { return }
        stopListening()
        attempt = nil
    }

    private func makeManager() -> CLLocationManager {
        // Made on the main thread, so iPadOS calls the delegate there.
        let manager = CLLocationManager()
        manager.delegate = self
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

    private func heard(_ fixes: [RoomLocation], from managerID: ObjectIdentifier) {
        guard var current = attempt, let manager = current.manager, ObjectIdentifier(manager) == managerID else { return }
        for fix in fixes where RoomLocationRule.isUsable(fix, startedAt: current.startedAt) {
            current.best = RoomLocationRule.better(current.best, fix)
        }
        attempt = current
        if RoomLocationRule.stops(best: current.best, startedAt: current.startedAt, now: Date()) {
            stopListening()
        }
    }

    /// Stops listening while retaining the best fix in memory for the matching scan result.
    private func stopListening() {
        deadline?.cancel()
        deadline = nil
        let manager = attempt?.manager
        attempt?.manager = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
    }
}

extension RoomLocationRecorder: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        let managerID = ObjectIdentifier(manager)
        MainActor.assumeIsolated {
            if let permissionManager, ObjectIdentifier(permissionManager) == managerID { resumeAnswerWaiters() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let managerID = ObjectIdentifier(manager)
        let approximate = manager.accuracyAuthorization == .reducedAccuracy
        let fixes = locations.map {
            RoomLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                         horizontalAccuracyMeters: $0.horizontalAccuracy, isApproximate: approximate, takenAt: $0.timestamp)
        }
        MainActor.assumeIsolated { heard(fixes, from: managerID) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // `locationUnknown` only means "not yet": the wait goes on until its end. Anything else ends it now.
        if let error = error as? CLError, error.code == .locationUnknown { return }
        let managerID = ObjectIdentifier(manager)
        MainActor.assumeIsolated {
            if let current = attempt?.manager, ObjectIdentifier(current) == managerID { stopListening() }
        }
    }
}
