import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b85a, fix round 1: the engine's decisions about the off time, as a pure rule. When a walk is
/// owed and from which "no", when it counts as done, and when the gate may open.
final class SyncOffStateTests: XCTestCase {
    private let firstNo = Date(timeIntervalSince1970: 1_800_000_000)
    private let secondNo = Date(timeIntervalSince1970: 1_800_003_600)
    private let walkTime = Date(timeIntervalSince1970: 1_800_007_200)

    private func record(_ choice: ConsentChoice, _ date: Date) -> ConsentRecord {
        ConsentRecord(policyVersion: ConsentRule.currentPolicyVersion, choice: choice, answeredAt: date)
    }

    private func gateOpens(_ state: SyncOffState, _ consent: ConsentRecord?, walkRunning: Bool = false) -> Bool {
        state.gateMayOpen(consent: consent, policyVersion: ConsentRule.currentPolicyVersion, walkRunning: walkRunning)
    }

    // MARK: Turning sending on again

    func testYesAfterNoOwesAWalkFromTheFirstNo() {
        var state = SyncOffState(migrationDecided: true)
        let yes = record(.agreed, secondNo.addingTimeInterval(60))
        state.answered(previous: record(.declined, firstNo), now: yes, hasKey: true)
        XCTAssertEqual(state.walkOwedSince, firstNo)
        XCTAssertFalse(gateOpens(state, yes), "nothing goes before the walk")
        // A second "no" and "yes" before the walk ran: still from the first "no".
        state.answered(previous: record(.declined, secondNo), now: yes, hasKey: true)
        XCTAssertEqual(state.walkOwedSince, firstNo)
    }

    /// Task 88 (code audit H2, SYNC-2): each new policy asks everyone again, also people who said no. A second "no" used
    /// to replace the date of the first, so a later "yes" walked only from the second and sent what was recorded past the
    /// store (CO2 readings, sensor logs, the flight recorder) between the two.
    func testNoThenNoAgainThenYesWalksFromTheFirstNo() {
        var state = SyncOffState(migrationDecided: true)
        let first = record(.declined, firstNo)
        state.answered(previous: nil, now: first, hasKey: true)
        XCTAssertEqual(state.offSince, firstNo, "sending went off here")
        let second = record(.declined, secondNo)
        state.answered(previous: first, now: second, hasKey: true)
        XCTAssertEqual(state.offSince, firstNo, "a second no keeps the start")
        let yes = record(.agreed, walkTime)
        state.answered(previous: second, now: yes, hasKey: true)
        XCTAssertEqual(state.walkOwedSince, firstNo, "the walk starts at the first no")
        XCTAssertNil(state.offSince, "the walk owed holds it now")
    }

    /// An install whose first "no" came before this build: the "no" it asks again keeps the earlier answer's date.
    func testANoAfterAnOlderNoKeepsTheOlderDate() {
        var state = SyncOffState(migrationDecided: true)
        state.answered(previous: record(.declined, firstNo), now: record(.declined, secondNo), hasKey: true)
        XCTAssertEqual(state.offSince, firstNo)
        state.answered(previous: record(.agreed, secondNo), now: record(.declined, walkTime), hasKey: true)
        XCTAssertEqual(state.offSince, firstNo, "kept until a walk from it is owed")
    }

    func testAYesWithoutANoBeforeOwesNothing() {
        var state = SyncOffState(migrationDecided: true)
        let yes = record(.agreed, firstNo)
        state.answered(previous: nil, now: yes, hasKey: true)
        XCTAssertNil(state.walkOwedSince)
        XCTAssertTrue(gateOpens(state, yes))
        state.answered(previous: yes, now: record(.agreed, secondNo), hasKey: true)
        XCTAssertNil(state.walkOwedSince)
    }

    func testABuildWithoutAKeyOwesNothing() {
        var state = SyncOffState(migrationDecided: true)
        state.answered(previous: record(.declined, firstNo), now: record(.agreed, secondNo), hasKey: false)
        XCTAssertNil(state.walkOwedSince)
    }

    func testTheWalkDoneOpensTheGateAndKeepsTheLogWindow() {
        var state = SyncOffState(migrationDecided: true)
        let yes = record(.agreed, secondNo)
        state.answered(previous: record(.declined, firstNo), now: yes, hasKey: true)
        XCTAssertFalse(gateOpens(state, yes, walkRunning: true))
        state.walkMarked(since: firstNo, at: walkTime, answerChangedDuring: false)
        XCTAssertNil(state.walkOwedSince)
        XCTAssertEqual(state.logWindows, [DateInterval(start: firstNo, end: walkTime)])
        XCTAssertTrue(gateOpens(state, yes))
        XCTAssertFalse(gateOpens(state, yes, walkRunning: true), "never while a walk runs")
    }

    func testANoDuringTheWalkKeepsItOwed() {
        var state = SyncOffState(migrationDecided: true)
        state.answered(previous: record(.declined, firstNo), now: record(.agreed, secondNo), hasKey: true)
        state.walkMarked(since: firstNo, at: walkTime, answerChangedDuring: true)
        XCTAssertEqual(state.walkOwedSince, firstNo, "the walk runs again from the first no")
        XCTAssertFalse(gateOpens(state, record(.agreed, walkTime)))
    }

    func testAFailedWalkKeepsTheGateShut() {
        var state = SyncOffState(migrationDecided: true)
        let yes = record(.agreed, secondNo)
        state.answered(previous: record(.declined, firstNo), now: yes, hasKey: true)
        // A failed walk changes nothing: there is no call that counts it as done.
        XCTAssertFalse(gateOpens(state, yes))
        XCTAssertTrue(state.walkOwed)
    }

    func testTheGateFollowsTheAnswer() {
        let state = SyncOffState(migrationDecided: true)
        XCTAssertFalse(gateOpens(state, nil))
        XCTAssertFalse(gateOpens(state, record(.declined, firstNo)))
        XCTAssertFalse(gateOpens(state, ConsentRecord(policyVersion: ConsentRule.currentPolicyVersion + 1, choice: .agreed, answeredAt: firstNo)))
    }

    // MARK: The first launch of this build

    func testTheFirstLaunchDecidesOnceFromTheAnswerThen() {
        var state = SyncOffState()
        state.launched(consent: record(.declined, firstNo), hasKey: true)
        XCTAssertTrue(state.migrationDecided)
        XCTAssertEqual(state.migrationOwedSince, firstNo)
        // The walk failed; the person says yes; the app is closed and opened again.
        let yes = record(.agreed, secondNo)
        state.answered(previous: record(.declined, firstNo), now: yes, hasKey: true)
        state.launched(consent: yes, hasKey: true)
        XCTAssertEqual(state.migrationOwedSince, firstNo, "still owed: the answer at the first launch was no")
        XCTAssertFalse(gateOpens(state, yes))
        state.migrationMarked()
        XCTAssertNil(state.migrationOwedSince)
        XCTAssertTrue(state.walkOwed, "the walk of the off time is still owed")
        state.walkMarked(since: firstNo, at: walkTime, answerChangedDuring: false)
        XCTAssertTrue(gateOpens(state, yes))
    }

    func testTheFirstLaunchWithYesOrNoAnswerOwesNothing() {
        for answer in [record(.agreed, firstNo), nil] {
            var state = SyncOffState()
            state.launched(consent: answer, hasKey: true)
            XCTAssertTrue(state.migrationDecided)
            XCTAssertNil(state.migrationOwedSince)
            XCTAssertFalse(state.walkOwed)
            // A later "no" changes nothing about the first launch.
            state.launched(consent: record(.declined, secondNo), hasKey: true)
            XCTAssertNil(state.migrationOwedSince)
        }
    }

    func testABuildWithoutAKeyDecidesNothing() {
        var state = SyncOffState()
        state.launched(consent: record(.declined, firstNo), hasKey: false)
        XCTAssertFalse(state.migrationDecided)
        XCTAssertNil(state.migrationOwedSince)
    }

    func testOnlyTheNewestLogWindowsAreKept() {
        var state = SyncOffState(migrationDecided: true)
        for index in 0..<(SyncOffState.logWindowsKept + 5) {
            let start = firstNo.addingTimeInterval(Double(index) * 100)
            state.walkMarked(since: start, at: start.addingTimeInterval(10), answerChangedDuring: false)
        }
        XCTAssertEqual(state.logWindows.count, SyncOffState.logWindowsKept)
        XCTAssertEqual(state.logWindows.last?.start, firstNo.addingTimeInterval(Double(SyncOffState.logWindowsKept + 4) * 100))
    }
}
