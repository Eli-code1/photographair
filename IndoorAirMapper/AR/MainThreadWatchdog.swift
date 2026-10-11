import Foundation
import IndoorAirMapperCore

/// Point 7 of task 54: pings the main thread from a background queue every 250 ms, and records
/// one line when a ping waited longer than 500 ms, with how long and the last named step
/// (`MainThreadHitchWatch`, `AppLog.step`). So the next time the camera stops by itself, the
/// recording says whether the main thread was held and by what. It records, nothing else.
///
/// It runs while the app is active: a ping that waits through the background is no hitch.
final class MainThreadWatchdog: @unchecked Sendable {
    private let queue = DispatchQueue(label: "edu.wisc.pathology.IndoorAirMapper.mainThreadWatchdog", qos: .utility)
    private let lock = NSLock()
    private var watch = MainThreadHitchWatch()
    private var timer: (any DispatchSourceTimer)?

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }
        watch.reset()
        let interval = DispatchTimeInterval.milliseconds(Int(MainThreadHitchWatch.pingIntervalSeconds * 1000))
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(50))
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume()
        timer = source
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
        watch.reset()
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func tick() {
        lock.lock()
        let sends = watch.shouldPing(at: Self.now)
        lock.unlock()
        guard sends else { return }
        DispatchQueue.main.async { [weak self] in self?.served() }
    }

    private func served() {
        let now = Self.now
        lock.lock()
        let held = watch.pingServed(at: now)
        lock.unlock()
        guard let held else { return }
        let sent = now - held
        let step = AppSteps.shared.last
        AppLog.record("app", MainThreadHitchWatch.line(heldSeconds: held, step: step?.name, stepSecondsBefore: step.map { sent - $0.uptime }))
    }
}
