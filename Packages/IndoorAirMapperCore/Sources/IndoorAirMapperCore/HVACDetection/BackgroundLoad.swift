import Foundation

/// Task 81: something slow to load (the vent model: 18 s the first time on an M1 iPad Pro) loaded once on a
/// background queue, whose state any thread can read at any time without waiting. Build 93 loaded the model inside the
/// first frame's detection and held a lock while it loaded: the 5 s detection timer stopped the vent search for the
/// whole scan, and the main thread then waited 13 s on that lock to write one flight-recorder line.
///
/// The lock guards only the state, never the load, so `value`, `isFailed` and `loadMilliseconds` return at once.
/// Until the load finishes `value` is nil, and the caller goes on without it (the rectangle search alone proposes
/// candidates). A failed load is recorded once, and `start` never loads again. Task 102: its owner may try again with
/// `tryAgain(upTo:)`, a set number of attempts in all, so it never loops.
public final class BackgroundLoad<Value>: @unchecked Sendable {
    private enum State {
        case notStarted
        case loading
        case ready(Value, milliseconds: Double)
        case failed
    }

    private let lock = NSLock()
    private var state = State.notStarted
    private var startedAttempts = 0
    private let load: @Sendable () throws -> Value
    private let onFinish: @Sendable (Result<Value, any Error>, Double) -> Void

    /// `onFinish` runs once for each load (task 102: a load tried again finishes again), on the loading queue, with the
    /// outcome and how long the load took.
    public init(
        load: @escaping @Sendable () throws -> Value,
        onFinish: @escaping @Sendable (Result<Value, any Error>, Double) -> Void = { _, _ in }
    ) {
        self.load = load
        self.onFinish = onFinish
    }

    /// Starts the load on a background queue the first time it is called; later calls do nothing. Never waits.
    public func start(queue: DispatchQueue = .global(qos: .utility)) {
        lock.lock()
        guard case .notStarted = state else {
            lock.unlock()
            return
        }
        state = .loading
        startedAttempts += 1
        lock.unlock()
        run(on: queue)
    }

    /// Task 102: loads again after a failed load, while fewer than `maximumAttempts` loads were started. False (and
    /// nothing happens) before a start, while it loads, once loaded, and at the limit. Never waits.
    @discardableResult
    public func tryAgain(upTo maximumAttempts: Int, queue: DispatchQueue = .global(qos: .utility)) -> Bool {
        lock.lock()
        guard case .failed = state, startedAttempts < maximumAttempts else {
            lock.unlock()
            return false
        }
        state = .loading
        startedAttempts += 1
        lock.unlock()
        run(on: queue)
        return true
    }

    /// Review should-fix 3: after a failed load, the count of loads starts again (it stays failed until a load works).
    /// False, and nothing changes, unless it failed.
    @discardableResult
    public func resetAttempts() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard case .failed = state else { return false }
        startedAttempts = 0
        return true
    }

    /// Task 102: how many loads were started.
    public var attempts: Int {
        lock.lock()
        defer { lock.unlock() }
        return startedAttempts
    }

    /// Task 102: true while a load runs.
    public var isLoading: Bool {
        lock.lock()
        defer { lock.unlock() }
        if case .loading = state { return true }
        return false
    }

    private func run(on queue: DispatchQueue) {
        queue.async { [self] in
            let started = DispatchTime.now().uptimeNanoseconds
            let result = Result { try load() }
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            lock.lock()
            switch result {
            case .success(let value): state = .ready(value, milliseconds: milliseconds)
            case .failure: state = .failed
            }
            lock.unlock()
            onFinish(result, milliseconds)
        }
    }

    /// The loaded value; nil before the start, while loading, and after a failed load.
    public var value: Value? {
        lock.lock()
        defer { lock.unlock() }
        if case let .ready(value, _) = state { return value }
        return nil
    }

    /// True once the load has failed.
    public var isFailed: Bool {
        lock.lock()
        defer { lock.unlock() }
        if case .failed = state { return true }
        return false
    }

    /// How long the load took, once loaded.
    public var loadMilliseconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        if case let .ready(_, milliseconds) = state { return milliseconds }
        return nil
    }
}
