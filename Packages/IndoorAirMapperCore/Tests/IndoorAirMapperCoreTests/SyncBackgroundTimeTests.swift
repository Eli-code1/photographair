import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88: the sync runs on an ordinary session, so when the app goes to the background mid-run
/// it asks the system for a little time, gives it back when the run stops, and when the time runs
/// out the run is stopped cleanly. The system's begin and end calls are a protocol; this is the fake.
@MainActor
final class SyncBackgroundTimeTests: XCTestCase {
    final class FakeSystem: SyncBackgroundTimeAsking {
        var begun: [(id: Int, name: String)] = []
        var ended: [Int] = []
        var expirations: [Int: @MainActor () -> Void] = [:]
        var refuses = false
        private var next = 1

        func beginBackgroundTime(name: String, expiration: @escaping @MainActor () -> Void) -> Int? {
            guard !refuses else { return nil }
            let id = next
            next += 1
            begun.append((id, name))
            expirations[id] = expiration
            return id
        }

        func endBackgroundTime(_ id: Int) {
            ended.append(id)
        }

        func runOut(_ id: Int) {
            expirations[id]?()
        }
    }

    private var system: FakeSystem!
    private var expired = 0
    private var time: SyncBackgroundTime!

    override func setUp() async throws {
        system = FakeSystem()
        expired = 0
        time = SyncBackgroundTime(system: system) { [unowned self] in self.expired += 1 }
    }

    func testNothingIsAskedWhileTheAppIsInFront() {
        time.runStarted()
        time.runStopped()
        XCTAssertTrue(system.begun.isEmpty)
        XCTAssertTrue(system.ended.isEmpty)
    }

    func testGoingToTheBackgroundMidRunAsksOnceAndTheEndOfTheRunGivesItBack() {
        time.runStarted()
        time.appWentToBackground()
        time.appWentToBackground()
        XCTAssertEqual(system.begun.count, 1, "one ask per stay in the background")
        XCTAssertEqual(system.begun.first?.name, SyncBackgroundTime.taskName)
        XCTAssertTrue(time.isHolding)
        time.runStopped()
        XCTAssertEqual(system.ended, [1])
        XCTAssertFalse(time.isHolding)
        XCTAssertEqual(expired, 0)
    }

    func testNothingIsAskedWhenNoRunIsGoing() {
        time.appWentToBackground()
        XCTAssertTrue(system.begun.isEmpty)
    }

    func testARunThatStartsInTheBackgroundAsksAtOnce() {
        time.appWentToBackground()
        time.runStarted()
        XCTAssertEqual(system.begun.count, 1, "a retry or a second run after the app left the front")
        time.runStopped()
        XCTAssertEqual(system.ended, [1])
    }

    func testTwoPiecesOfWorkShareOneAskAndTheLastOneGivesItBack() {
        time.runStarted()
        time.runStarted()
        time.appWentToBackground()
        time.runStopped()
        XCTAssertTrue(system.ended.isEmpty, "one piece still runs")
        time.runStopped()
        XCTAssertEqual(system.ended, [1])
        time.runStopped()
        XCTAssertEqual(system.ended, [1], "an extra stop does nothing")
    }

    func testWhenTheTimeRunsOutTheRunIsStoppedAndTheTaskEndedOnce() {
        time.runStarted()
        time.appWentToBackground()
        system.runOut(1)
        XCTAssertEqual(expired, 1)
        XCTAssertEqual(system.ended, [1])
        XCTAssertFalse(time.isHolding)
        time.runStopped()
        XCTAssertEqual(system.ended, [1], "the stop of the cancelled run ends nothing again")
    }

    func testComingBackToTheFrontKeepsTheTimeUntilTheRunStops() {
        time.runStarted()
        time.appWentToBackground()
        time.appCameToFront()
        XCTAssertTrue(time.isHolding)
        time.runStopped()
        XCTAssertEqual(system.ended, [1])
        time.runStarted()
        XCTAssertEqual(system.begun.count, 1, "in front again: no new ask")
        time.runStopped()
    }

    func testARefusedAskHoldsNothing() {
        system.refuses = true
        time.runStarted()
        time.appWentToBackground()
        XCTAssertFalse(time.isHolding)
        time.runStopped()
        XCTAssertTrue(system.ended.isEmpty)
    }

    /// Task 90: in a processing task iOS gives the time itself (minutes, not seconds), so the run
    /// asks for no time of its own, and time held from before is given back.
    func testASystemTaskHoldsTheAppSoNoTimeIsAsked() {
        time.appWentToBackground()
        time.systemTaskStarted()
        time.runStarted()
        XCTAssertTrue(system.begun.isEmpty, "the processing task holds the app")
        time.runStopped()
        time.systemTaskEnded()
        time.runStarted()
        XCTAssertEqual(system.begun.count, 1, "after the task, a run in the background asks again")
        time.runStopped()
    }

    func testTimeHeldWhenASystemTaskStartsIsGivenBack() {
        time.runStarted()
        time.appWentToBackground()
        XCTAssertTrue(time.isHolding)
        time.systemTaskStarted()
        XCTAssertFalse(time.isHolding)
        XCTAssertEqual(system.ended, [1])
        time.runStopped()
        XCTAssertEqual(system.ended, [1])
    }
}
