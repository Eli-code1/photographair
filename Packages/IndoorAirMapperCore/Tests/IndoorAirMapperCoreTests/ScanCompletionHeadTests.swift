import XCTest
@testable import IndoorAirMapperCore

/// Task 39, point 8: the screen of a serious finding does not say two things.
///
/// The green check mark is for a scan that is fine or has small findings only. Design batch B:
/// every saved scan is titled "Room Scanned", the sign tells them apart, and the line that
/// invited to place now is gone (the button says it).
final class ScanCompletionHeadTests: XCTestCase {
    private func result(
        _ verdict: ScanAlignmentVerdict, reason: ScanAlignmentReason? = nil, agreeing: Int = 600, floorOffset: Double = 0.01
    ) -> ScanAlignmentResult {
        let each = agreeing / 4
        return ScanAlignmentResult(
            sampleCount: 800, agreeingCount: agreeing, ignoredSampleCount: 0, medianDistanceMeters: agreeing >= 400 ? 0.02 : 0.6,
            verdict: verdict, floorSampleCount: 140, floorOffsetMeters: floorOffset, floorWasJudged: true, floorFoundMeters: -floorOffset,
            reason: reason, wallDirectionCount: 2, depthSampleCount: 1200, ruleVersion: ScanAlignmentConstants.ruleVersion,
            directions: [66.0, 156, 246, 336].map { ScanAlignmentDirection(facingDegrees: $0, sampleCount: 200, agreeingCount: each) }
        )
    }

    private func screen(
        _ result: ScanAlignmentResult?, verdict: ScanAlignmentVerdict? = nil, notChecked: ScanAlignmentNotCheckedReason? = nil,
        positionIsConfirmed: Bool = true
    ) -> ScanCompletionScreen {
        ScanCompletionScreen.of(
            choiceError: nil, verdict: verdict ?? result?.verdict, notChecked: notChecked, result: result,
            positionIsConfirmed: positionIsConfirmed, canCheckPosition: true, warnings: []
        )
    }

    private var fine: ScanAlignmentResult { result(.aligned) }
    private var small: ScanAlignmentResult { result(.suspect, reason: .floorHeightDoesNotMatch, floorOffset: 0.357) }
    private var serious: ScanAlignmentResult { result(.suspect, reason: .wallsDoNotMatch, agreeing: 80) }
    private var unchecked: ScanAlignmentResult { result(.insufficientData, reason: .tooFewWallDirections, agreeing: 80) }

    // MARK: - The sign and the headline

    func testAScanThatIsFineHasTheGreenCheckMark() {
        let shown = screen(fine)
        XCTAssertEqual(shown.sign, .done)
        XCTAssertEqual(shown.title, "Room Scanned")
    }

    func testAScanWithSmallFindingsOnlyHasTheGreenCheckMarkToo() {
        let shown = screen(small)
        XCTAssertEqual(shown.findingKind, .small)
        XCTAssertEqual(shown.sign, .done)
        XCTAssertEqual(shown.title, "Room Scanned")
    }

    func testASeriousFindingHasANeutralSign() {
        let shown = screen(serious)
        XCTAssertEqual(shown.findingKind, .serious)
        XCTAssertEqual(shown.sign, .again)
        XCTAssertEqual(shown.title, "Room Scanned")
        // Everything else stays.
        XCTAssertEqual(shown.notices.headline?.text, ScanRules.alignmentSuspectMessage)
        XCTAssertEqual(shown.notices.headline?.messageKind, .shouldKnow)
        XCTAssertEqual(shown.actions, [.scanAgain, .continueAnyway, .done])
    }

    func testAScanThatCouldNotBeCheckedHasANeutralSign() {
        for shown in [screen(unchecked), screen(nil, verdict: .insufficientData, notChecked: .frameNotHeld)] {
            XCTAssertEqual(shown.sign, .information)
            XCTAssertEqual(shown.title, "Room Scanned")
            XCTAssertEqual(shown.actions, [.continueUnchecked, .scanAgain, .done])
        }
    }

    func testAScanWithoutAResultHasNoGreenCheckMark() {
        // Nothing can be placed then.
        let shown = screen(nil, verdict: nil)
        XCTAssertEqual(shown.sign, .again)
        XCTAssertEqual(shown.title, "Room Scanned")
    }

    // MARK: - No sign of alarm

    func testNoSignIsAWarningSign() {
        XCTAssertEqual(ScanCompletionSign.allCases.count, 3)
        for sign in ScanCompletionSign.allCases {
            for word in ["exclamationmark", "triangle", "xmark", "octagon"] {
                XCTAssertFalse(sign.symbolName.contains(word), "\(sign): \(sign.symbolName)")
            }
        }
        XCTAssertEqual(ScanCompletionSign.done.symbolName, "checkmark.circle.fill")
        XCTAssertEqual(ScanCompletionSign.again.symbolName, "arrow.clockwise.circle")
        XCTAssertEqual(ScanCompletionSign.information.symbolName, "info.circle")
        XCTAssertEqual(ScanCompletionSign.allCases.filter(\.isGreen), [.done], "only a scan that can be used as it is has the green of success")
    }

    func testTheHeadlinesNameNoAlarm() {
        for title in [ScanRules.completionTitle] {
            for word in ["warning", "problem", "error", "suspect", "failed", "!", "\u{2014}", "tracking", "frame", "coordinate"] {
                XCTAssertFalse(title.lowercased().contains(word), "\"\(word)\" in: \(title)")
            }
        }
    }
}
