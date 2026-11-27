import XCTest
@testable import IndoorAirMapperCore

/// What the scan completion screen says.
///
/// The owner: "I keep getting weird messages after my scans so see what I'm doing wrong and
/// make it harder to do that". So every message says first what to do, a scan that is fine
/// has no warning at all, and what is only good to know waits under "More".
final class ScanCompletionNoticesTests: XCTestCase {
    private func result(
        _ verdict: ScanAlignmentVerdict,
        reason: ScanAlignmentReason? = nil,
        floorWasJudged: Bool = true,
        floorOffset: Double? = 0.01,
        cluttered: [Double] = []
    ) -> ScanAlignmentResult {
        let directions = [66.0, 156, 246, 336].map {
            ScanAlignmentDirection(facingDegrees: $0, sampleCount: 200, agreeingCount: cluttered.contains($0) ? 58 : 180, isCluttered: cluttered.contains($0))
        }
        return ScanAlignmentResult(
            sampleCount: 800, agreeingCount: 600, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: verdict,
            floorSampleCount: floorWasJudged ? 140 : 7, floorOffsetMeters: floorWasJudged ? floorOffset : nil,
            floorWasJudged: floorWasJudged, reason: reason, wallDirectionCount: 2, depthSampleCount: 1200,
            ruleVersion: ScanAlignmentConstants.ruleVersion, directions: directions
        )
    }

    private func notices(
        _ result: ScanAlignmentResult?,
        verdict: ScanAlignmentVerdict? = nil,
        notChecked: ScanAlignmentNotCheckedReason? = nil,
        choiceError: String? = nil,
        positionIsConfirmed: Bool = true,
        warnings: [String] = []
    ) -> ScanCompletionNotices {
        ScanCompletionNotices.of(
            choiceError: choiceError, verdict: verdict ?? result?.verdict, notChecked: notChecked, result: result,
            positionIsConfirmed: positionIsConfirmed, warnings: warnings
        )
    }

    // MARK: - What is shown

    func testAScanThatIsFineHasNoWarningAtAll() {
        let shown = notices(result(.aligned))
        XCTAssertNil(shown.headline)
        XCTAssertEqual(shown.more, [])
        XCTAssertTrue(shown.isEmpty)
    }

    func testOneClutteredWallIsOneLineUnderMore() {
        let shown = notices(result(.aligned, cluttered: [246]))
        XCTAssertNil(shown.headline, "nothing on the first view")
        XCTAssertEqual(shown.more, [ScanCompletionNotice(text: ScanRules.clutteredWallNote, kind: .note)])
        // Changed with task 39: the line says what it means for the user, and does not name
        // scanning again, which nothing asks for. Changed with task 43: the check does not
        // know that things stand in front of the wall, so the line names what it may be.
        XCTAssertEqual(
            ScanRules.clutteredWallNote,
            "One wall couldn't be read well (glass, slats, or things in front of it, probably). It doesn't change the result."
        )
    }

    func testTwoClutteredWallsAreStillOneLine() {
        XCTAssertEqual(notices(result(.aligned, cluttered: [246, 156])).more.count, 1)
    }

    func testAFloorThatWasNotJudgedIsOneLineUnderMore() {
        let shown = notices(result(.aligned, floorWasJudged: false))
        XCTAssertNil(shown.headline)
        XCTAssertEqual(shown.more, [ScanCompletionNotice(text: ScanRules.floorNotJudgedNote, kind: .note)])
        XCTAssertEqual(
            ScanRules.floorNotJudgedNote,
            "The floor was barely seen, so heights above the floor come from the room model."
        )
    }

    func testTheCheckOfTheScanIsTheHeadlineAndTheWarningsWaitUnderMore() {
        let shown = notices(result(.suspect, reason: .wallsDoNotMatch), warnings: ["first", "second"])
        XCTAssertEqual(shown.headline, ScanCompletionNotice(text: ScanRules.alignmentSuspectMessage, kind: .alignment))
        XCTAssertEqual(shown.more.map(\.text), ["first", "second"])
        XCTAssertEqual(shown.more.map(\.kind), [.warning, .warning])
    }

    func testAChoiceThatWasNotSavedComesFirst() {
        let shown = notices(result(.suspect, reason: .wallsDoNotMatch), choiceError: ScanRules.choiceNotSavedMessage)
        XCTAssertEqual(shown.headline?.kind, .choiceError)
        XCTAssertEqual(shown.more.map(\.kind), [.alignment])
    }

    func testAWarningIsTheHeadlineOfAScanThatIsFine() {
        let shown = notices(result(.aligned, cluttered: [246]), warnings: ["the model file"])
        XCTAssertEqual(shown.headline, ScanCompletionNotice(text: "the model file", kind: .warning))
        XCTAssertEqual(shown.more.map(\.kind), [.note])
    }

    func testWhileThePositionIsNotConfirmedTheCheckOfTheScanWaits() {
        let shown = notices(result(.suspect, reason: .wallsDoNotMatch), positionIsConfirmed: false, warnings: ["first"])
        XCTAssertEqual(shown.headline?.kind, .warning)
        XCTAssertEqual(shown.more, [])
        XCTAssertTrue(notices(result(.aligned, cluttered: [246]), positionIsConfirmed: false).isEmpty)
    }

    func testAScanWithoutAResultSaysSo() {
        XCTAssertEqual(notices(nil).headline?.text, ScanRules.alignmentMissingMessage)
        XCTAssertEqual(
            notices(nil, verdict: .insufficientData, notChecked: .frameNotHeld).headline?.text,
            ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld)
        )
        XCTAssertEqual(
            notices(result(.insufficientData, reason: .tooFewWallDirections)).headline?.text,
            ScanRules.alignmentMessage(for: result(.insufficientData, reason: .tooFewWallDirections))
        )
    }

    /// Changed with task 39. Before, a scan that was called suspect had no notes whatever
    /// its numbers were. Now the numbers decide: walls that do not pass have no notes, and a
    /// scan that was called suspect for one wall with walls that pass today has small
    /// findings only (`ScanFindingsTests`).
    func testNotesAreOnlyForAScanWhoseWallsPass() {
        var failed = result(.suspect, reason: .wallsDoNotMatch, floorWasJudged: false, cluttered: [246])
        failed.agreeingCount = 100
        let shown = notices(failed)
        XCTAssertEqual(shown.headline?.kind, .alignment)
        XCTAssertEqual(shown.more, [])
    }

    // MARK: - The texts

    func testTheTextsOfTheCheck() {
        XCTAssertEqual(
            ScanRules.alignmentSuspectMessage,
            "Scan the room again, slowly, for at least 15 seconds. "
                + "The room model may not line up with what the camera sees, so anything placed now could land in the wrong spot. "
                + "The new scan takes this one's place once it's saved. If a new scan is cancelled or fails, this one comes back. "
                + "A room with things already placed offers Scan as New Room, so what you placed before stays in the old room."
        )
        XCTAssertEqual(
            ScanRules.alignmentMessage(for: result(.suspect, reason: .floorHeightDoesNotMatch, floorOffset: 0.46)),
            "Scan the room again and point the iPad at the floor for a moment. "
                + "The room model's floor isn't where the camera finds the floor (0.46 m apart), "
                + "so anything placed now could end up at the wrong height."
        )
        XCTAssertEqual(
            ScanRules.alignmentMessage(for: result(.insufficientData, reason: .tooFewFloorSamples)),
            "Continue, then check the positions in Review in 3D. "
                + "The floor height couldn't be checked: the iPad saw too little of the floor. "
                + "For a check, scan again and point it at the floor too."
        )
        XCTAssertEqual(
            ScanRules.alignmentMessage(for: result(.insufficientData, reason: .tooFewWallDirections)),
            "Continue, then check the positions in Review in 3D. "
                + "The scan couldn't be checked: the iPad only saw walls on one side. "
                + "For a check, scan again and point it at walls on different sides of the room."
        )
        XCTAssertEqual(
            ScanRules.alignmentMessage(for: result(.insufficientData, reason: .noDepthData)),
            "Scan again, or continue and check the positions in Review in 3D. "
                + "The scan couldn't be checked: the iPad's depth sensor gave no data."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage(reason: nil),
            "Continue, then check the positions in Review in 3D. "
                + "The scan couldn't be checked: the iPad saw too few walls. "
                + "For a check, scan again and point it at the walls."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld),
            "Scan again, or continue and check the positions in Review in 3D. "
                + "The scan couldn't be checked: the iPad lost its place in the room at the end."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage(reason: .simulatedCapture),
            "Nothing to do here: this capture was simulated, so there was nothing to check."
        )
        XCTAssertEqual(
            ScanRules.alignmentMissingMessage,
            "Scan the room again: the result of this scan's check is missing, so nothing can be placed in the room yet."
        )
        XCTAssertEqual(
            ScanRules.choiceNotSavedMessage,
            "Free up some storage on the iPad and try again. Your choice couldn't be saved, so nothing can be placed yet."
        )
    }

    func testTheTextsAboutThePosition() {
        XCTAssertEqual(
            ScanRules.completionMessageWhilePositionIsNotConfirmed,
            "Tap Check Position and look around slowly at the walls and the floor, so the iPad can find its place in the room. "
                + "Your scan is saved, and placing opens once the iPad has its place."
        )
        XCTAssertEqual(
            ScanRules.completionMessageWhileCheckingPosition,
            "Look around slowly at the walls and the floor while the iPad finds its place in the room."
        )
        XCTAssertEqual(
            ScanRules.completionMessageWhenPlacingIsOver,
            "Use Review in 3D to add or move things: "
                + "placing with the camera is over for this room, but the scan is saved."
        )
        XCTAssertEqual(
            ScanRules.scanAgainNote(canCheckPosition: true),
            "Scan Again replaces this scan, so try Check Position first."
        )
        XCTAssertEqual(ScanRules.scanAgainNote(canCheckPosition: false), "Scan Again makes a new scan in place of this one.")
    }

    func testTheWarningsAboutWhatWasSaved() {
        XCTAssertEqual(
            ScanRules.emptyScanWarning,
            "Scan the room again and walk the whole way around it this time.\n\nThis scan found no walls or floor."
        )
        XCTAssertEqual(
            ScanRules.modelFileWarning,
            "You can go on: the scan is saved, and you can review it and place things in it.\n\n"
                + "The 3D model file (room.usdz) couldn't be made this time. Scanning the room again later will create it."
        )
    }

    /// Every text of the completion screen.
    private var everyText: [String] {
        let checks: [ScanAlignmentResult] = [
            result(.suspect, reason: .wallsDoNotMatch),
            result(.suspect, reason: .floorHeightDoesNotMatch, floorOffset: 0.46),
            result(.insufficientData, reason: .tooFewFloorSamples),
            result(.insufficientData, reason: .noFloorInModel),
            result(.insufficientData, reason: .tooFewWallDirections),
            result(.insufficientData, reason: .tooFewWallSamples),
            result(.insufficientData, reason: .noDepthData),
        ]
        return checks.compactMap(ScanRules.alignmentMessage(for:)) + [
            ScanRules.alignmentSuspectMessage,
            ScanRules.alignmentUncheckedMessage(reason: nil),
            ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld),
            ScanRules.alignmentUncheckedMessage(reason: .simulatedCapture),
            ScanRules.alignmentMissingMessage,
            ScanRules.choiceNotSavedMessage,
            ScanRules.completionMessageWhilePositionIsNotConfirmed,
            ScanRules.completionMessageWhileCheckingPosition,
            ScanRules.completionMessageWhenPlacingIsOver,
            ScanRules.scanAgainNote(canCheckPosition: true),
            ScanRules.scanAgainNote(canCheckPosition: false),
            ScanRules.emptyScanWarning,
            ScanRules.modelFileWarning,
        ]
    }

    /// The lines for small findings. Nothing is to be done about them, so they say what the
    /// finding means for the user (task 39).
    private var notes: [String] {
        ScanFinding.allCases.compactMap(ScanRules.note(for:))
    }

    func testEveryTextSaysFirstWhatToDo() {
        // The first sentence begins with what the user does, or says that there is nothing to do.
        let beginnings = [
            "Scan ", "Continue, ", "Tap ", "Free up ", "Use ", "Look ", "No need to ", "Nothing to do", "You can go on",
        ]
        for text in everyText {
            XCTAssertTrue(beginnings.contains { text.hasPrefix($0) }, text)
        }
    }

    func testNoTextUsesAWordThatOnlyTheAppUnderstands() {
        let banned = ["tracking", "frame", "coordinate", "relocaliz", "session", "align", "verdict", "sample", "\u{2014}", "\u{2013}"]
        XCTAssertEqual(notes.count, 5)
        for text in everyText + notes {
            for word in banned {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
    }
}
