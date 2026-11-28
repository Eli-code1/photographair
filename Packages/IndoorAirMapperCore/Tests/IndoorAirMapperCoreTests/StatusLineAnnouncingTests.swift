import IndoorAirMapperCore
import XCTest

/// Task 141: the warnings and status lines of the scan and the camera screens are spoken to VoiceOver as they show,
/// calmly: never again at every redraw, never the same line over and over, and never one on top of the other.
final class StatusLineAnnouncingTests: XCTestCase {
    func testANewLineIsSpokenAtOnce() {
        let pacing = StatusLineAnnouncing()
        XCTAssertEqual(pacing.next(for: "Move the iPad slowly.", at: 100), .speakNow)
    }

    func testNoLineAndAnEmptyLineAreQuiet() {
        let pacing = StatusLineAnnouncing()
        XCTAssertEqual(pacing.next(for: nil, at: 100), .stayQuiet)
        XCTAssertEqual(pacing.next(for: "  ", at: 100), .stayQuiet)
    }

    func testALineShownAtEveryRedrawIsSpokenOnce() {
        var pacing = StatusLineAnnouncing()
        let line = "Still missing: the floor."
        var spoken = 0
        // The scan screen redraws every second; a camera screen many times a second.
        for tick in stride(from: 0.0, to: StatusLineAnnouncing.repeatSeconds - 1, by: 0.25) {
            if pacing.next(for: line, at: 100 + tick) == .speakNow {
                pacing.spoke(line, at: 100 + tick)
                spoken += 1
            }
        }
        XCTAssertEqual(spoken, 1)
    }

    func testALineThatGoesAndComesBackSoonIsNotSpokenAgain() {
        var pacing = StatusLineAnnouncing()
        let line = "Move the iPad slowly."
        pacing.spoke(line, at: 100)
        // It went away (nil) and came back a few seconds later, as a hint does while the person walks.
        XCTAssertEqual(pacing.next(for: nil, at: 104), .stayQuiet)
        XCTAssertEqual(pacing.next(for: line, at: 106), .stayQuiet)
        XCTAssertEqual(pacing.next(for: line, at: 100 + StatusLineAnnouncing.repeatSeconds - 0.5), .stayQuiet)
    }

    func testTheSameLineIsSpokenAgainOnlyAfterTheRepeatTime() {
        var pacing = StatusLineAnnouncing()
        let line = "Move the iPad slowly."
        pacing.spoke(line, at: 100)
        XCTAssertEqual(pacing.next(for: line, at: 100 + StatusLineAnnouncing.repeatSeconds + 0.1), .speakNow)
    }

    func testANewLineRightAfterAnotherWaitsForTheGap() {
        var pacing = StatusLineAnnouncing()
        pacing.spoke("Move the iPad slowly.", at: 100)
        XCTAssertEqual(pacing.next(for: "Still missing: the floor.", at: 101), .wait(seconds: StatusLineAnnouncing.gapSeconds - 1))
        XCTAssertEqual(pacing.next(for: "Still missing: the floor.", at: 100 + StatusLineAnnouncing.gapSeconds), .speakNow)
    }

    func testTheGapIsCalmButShort() {
        XCTAssertGreaterThanOrEqual(StatusLineAnnouncing.gapSeconds, 2)
        XCTAssertLessThanOrEqual(StatusLineAnnouncing.gapSeconds, 5)
        XCTAssertGreaterThanOrEqual(StatusLineAnnouncing.repeatSeconds, 20)
    }

    func testOtherLinesDoNotMakeAnOldLineNewAgain() {
        var pacing = StatusLineAnnouncing()
        pacing.spoke("A", at: 100)
        pacing.spoke("B", at: 104)
        pacing.spoke("C", at: 108)
        XCTAssertEqual(pacing.next(for: "A", at: 112), .stayQuiet, "A was spoken 12 s ago")
        XCTAssertEqual(pacing.next(for: "A", at: 100 + StatusLineAnnouncing.repeatSeconds + 1), .speakNow)
    }

    func testManyLinesAreForgottenOnceTheyAreOld() {
        var pacing = StatusLineAnnouncing()
        for index in 0..<500 {
            pacing.spoke("Line \(index)", at: Double(index) * 4)
        }
        XCTAssertLessThanOrEqual(pacing.rememberedCount, Int(StatusLineAnnouncing.repeatSeconds / 4) + 1)
    }

    // MARK: - Fix round 1 (review 1, I3 and m4)

    func testALineSpokenElsewhereOnTheScreenKeepsTheGap() {
        var pacing = StatusLineAnnouncing()
        // The aim line or a side line was spoken by its own announcer, through the same clock.
        pacing.heard(at: 100)
        XCTAssertEqual(pacing.next(for: "Hold the iPad still.", at: 101), .wait(seconds: StatusLineAnnouncing.gapSeconds - 1))
        XCTAssertEqual(pacing.gapWait(at: 101), StatusLineAnnouncing.gapSeconds - 1)
        XCTAssertEqual(pacing.gapWait(at: 104), 0)
        XCTAssertEqual(pacing.next(for: "Hold the iPad still.", at: 100 + StatusLineAnnouncing.gapSeconds), .speakNow)
    }

    func testAHeardLineIsNotRememberedAsAStatusLine() {
        var pacing = StatusLineAnnouncing()
        pacing.heard(at: 100)
        XCTAssertEqual(pacing.rememberedCount, 0)
    }

    func testALineThatMustBeHeardAgainIsSpokenAgainWhenItComesBack() {
        var pacing = StatusLineAnnouncing()
        let lost = "The iPad lost its place. Point it at what you scanned."
        pacing.spoke(lost, at: 100)
        // It went away: a line that asks the person to act is new again the next time it shows.
        pacing.went(lost)
        XCTAssertEqual(pacing.next(for: lost, at: 110), .speakNow)
        // A line that stays isn't repeated.
        pacing.spoke(lost, at: 110)
        XCTAssertEqual(pacing.next(for: lost, at: 115), .stayQuiet)
    }
}
