import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 81: build 93 froze for 13 s and found no vents on an M1 iPad because the vent model (18 s to load the first
/// time there) loaded inside the first frame's detection: the 5 s detection timer stopped the vent search, and the
/// main thread then waited on the model's lock. A background load must never make a reader wait.
final class BackgroundLoadTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    private struct Broken: Error {}

    func testNothingBeforeStart() {
        let load = BackgroundLoad<Int>(load: { 7 })
        XCTAssertNil(load.value)
        XCTAssertFalse(load.isFailed)
        XCTAssertNil(load.loadMilliseconds)
    }

    func testReadersNeverWaitWhileItLoads() {
        let release = DispatchSemaphore(value: 0)
        let load = BackgroundLoad<Int>(load: { release.wait(); return 7 })
        load.start()
        // Audit TEST-12: no wall clock bound. The load is held until the reads are done, so a read that waited for
        // the load would never finish: the reads must end while the load is still held.
        let readsDone = expectation(description: "every read came back while the load was held")
        DispatchQueue.global().async {
            for _ in 0..<100 {
                XCTAssertNil(load.value, "still loading")
                XCTAssertNil(load.loadMilliseconds)
                XCTAssertFalse(load.isFailed)
            }
            readsDone.fulfill()
        }
        wait(for: [readsDone], timeout: 60)
        release.signal()
        let done = expectation(description: "loaded")
        DispatchQueue.global().async {
            while load.value == nil { usleep(1000) }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(load.value, 7)
    }

    func testItLoadsOnceAndRecordsTheTime() {
        let calls = Counter()
        let finished = expectation(description: "finished once")
        let load = BackgroundLoad<Int>(load: { calls.add(); usleep(50_000); return 7 }, onFinish: { result, milliseconds in
            XCTAssertEqual(try? result.get(), 7)
            XCTAssertGreaterThanOrEqual(milliseconds, 40)
            finished.fulfill()
        })
        load.start()
        load.start()
        wait(for: [finished], timeout: 5)
        load.start()
        XCTAssertEqual(load.value, 7)
        XCTAssertEqual(calls.value, 1, "a second start does not load again")
        XCTAssertGreaterThanOrEqual(load.loadMilliseconds ?? 0, 40)
    }

    func testAFailedLoadIsRecordedOnceAndNeverRetried() {
        let calls = Counter()
        let finished = expectation(description: "failed once")
        let load = BackgroundLoad<Int>(load: { calls.add(); throw Broken() }, onFinish: { result, _ in
            if case .success = result { XCTFail("it failed") }
            finished.fulfill()
        })
        load.start()
        wait(for: [finished], timeout: 5)
        load.start()
        XCTAssertTrue(load.isFailed)
        XCTAssertNil(load.value)
        XCTAssertNil(load.loadMilliseconds)
        XCTAssertEqual(calls.value, 1)
    }

    /// Task 102: on the owner's iPad the people model's load failed once (its practice ran on leftover memory) and that was
    /// final for the launch. Its owner may now try again, up to a limit, so it never loops.
    func testAFailedLoadCanBeTriedAgainUpToALimit() {
        let calls = Counter()
        let settled = Counter()
        let load = BackgroundLoad<Int>(load: {
            calls.add()
            if calls.value < 3 { throw Broken() }
            return 7
        }, onFinish: { _, _ in settled.add() })
        XCTAssertFalse(load.tryAgain(upTo: 3), "nothing failed yet")
        load.start()
        waitUntil { settled.value == 1 }
        XCTAssertTrue(load.isFailed)
        XCTAssertEqual(load.attempts, 1)
        XCTAssertTrue(load.tryAgain(upTo: 3))
        waitUntil { settled.value == 2 }
        XCTAssertTrue(load.isFailed)
        XCTAssertFalse(load.tryAgain(upTo: 2), "two attempts were the limit asked for")
        XCTAssertTrue(load.tryAgain(upTo: 3))
        waitUntil { settled.value == 3 }
        XCTAssertEqual(load.value, 7)
        XCTAssertEqual(load.attempts, 3)
        XCTAssertFalse(load.tryAgain(upTo: 5), "a loaded value is never loaded again")
        XCTAssertEqual(calls.value, 3)
    }

    func testTryingAgainWhileItLoadsDoesNothing() {
        let release = DispatchSemaphore(value: 0)
        let load = BackgroundLoad<Int>(load: { release.wait(); return 7 })
        load.start()
        XCTAssertFalse(load.tryAgain(upTo: 3))
        XCTAssertTrue(load.isLoading)
        release.signal()
        waitUntil { load.value != nil }
        XCTAssertFalse(load.isLoading)
        XCTAssertEqual(load.attempts, 1)
    }

    private func waitUntil(_ condition: @escaping @Sendable () -> Bool) {
        let done = expectation(description: "condition")
        DispatchQueue.global().async {
            while !condition() { usleep(1000) }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    /// Review should-fix 3: a failed load's count can start again, so later moments may try again.
    func testAFailedLoadsCountCanStartAgain() {
        let calls = Counter()
        let settled = Counter()
        let load = BackgroundLoad<Int>(load: { calls.add(); throw Broken() }, onFinish: { _, _ in settled.add() })
        XCTAssertFalse(load.resetAttempts(), "nothing failed yet")
        load.start()
        waitUntil { settled.value == 1 }
        XCTAssertFalse(load.tryAgain(upTo: 1))
        XCTAssertTrue(load.resetAttempts())
        XCTAssertEqual(load.attempts, 0)
        XCTAssertTrue(load.isFailed, "still failed until it loads")
        XCTAssertTrue(load.tryAgain(upTo: 1))
        waitUntil { settled.value == 2 }
        XCTAssertEqual(calls.value, 2)
    }
}
