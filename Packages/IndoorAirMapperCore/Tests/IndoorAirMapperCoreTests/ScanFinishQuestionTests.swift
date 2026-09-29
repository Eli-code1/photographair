import XCTest
@testable import IndoorAirMapperCore

/// The scan says during the scan what it needs, and the user decides.
///
/// From the owner's scan of the room "Guest": the floor was seen too little, the capture
/// screen said nothing, "Finish Room" went through, and the completion screen called the scan
/// suspect. And the recording had no line about the warnings of that capture at all.
final class ScanFinishQuestionTests: XCTestCase {
    private let seen = ScanCoverage(wallSampleCount: 2327, wallDirectionCount: 2, floorSampleCount: 7)

    // MARK: - "Finish Room" asks

    func testFinishAsksWhenTheFloorWasSeenTooLittle() {
        let question = ScanCaptureAdvice.finishQuestion(for: [.floorMissing])
        XCTAssertEqual(
            question?.message,
            "The floor was hardly seen. Point the iPad at the floor for a moment, or finish anyway."
        )
        XCTAssertEqual(question?.title, "The floor was hardly seen.")
        XCTAssertEqual(question?.advice, "Point the iPad at the floor for a moment, or finish anyway.")
        XCTAssertEqual(question?.keepScanningTitle, "Keep Scanning")
        XCTAssertEqual(question?.finishAnywayTitle, "Finish Anyway")
    }

    func testFinishAsksForTheWallsToo() {
        XCTAssertEqual(
            ScanCaptureAdvice.finishQuestion(for: [.wallsMissing])?.message,
            "The walls were hardly seen. Point the iPad at the walls for a moment, or finish anyway."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishQuestion(for: [.secondWallDirectionMissing])?.message,
            "Walls on one side only were seen. Point the iPad at the walls on another side for a moment, or finish anyway."
        )
    }

    func testOneQuestionNamesAllThatIsMissing() {
        XCTAssertEqual(
            ScanCaptureAdvice.finishQuestion(for: [.wallsMissing, .floorMissing])?.message,
            "The walls and the floor were hardly seen. Point the iPad at them for a moment, or finish anyway."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishQuestion(for: [.secondWallDirectionMissing, .floorMissing])?.message,
            "Walls on one side only were seen, and the floor was hardly seen. "
                + "Point the iPad at them for a moment, or finish anyway."
        )
    }

    func testFinishDoesNotAskWhenNothingIsMissing() {
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: []))
        // These do not go away by pointing the iPad somewhere, and the check of the scan decides.
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: [.movingTooFast]))
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: [.tooLittleDetail]))
    }

    func testFinishDoesNotAskWhileTheButtonIsOff() {
        // The button is off for these, so there is no tap to answer.
        let tooShort: [ScanCaptureProblem] = [.tooShort(secondsLeft: 3), .floorMissing]
        XCTAssertFalse(ScanCaptureAdvice.isFinishAllowed(with: tooShort))
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: tooShort))
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: [.positionLost, .floorMissing]))
        // After the longest lock the button is on again, and what is missing is asked for.
        XCTAssertNotNil(ScanCaptureAdvice.finishQuestion(for: [.positionLost, .floorMissing], troubleSeconds: 11))
    }

    func testWhatIsMissingNeverTurnsTheButtonOff() {
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: [.floorMissing]))
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: [.wallsMissing, .floorMissing]))
    }

    func testTheQuestionComesFromTheNumbersOfTheOwnersScan() {
        // 89 seconds, the place known, walls of two sides, 7 samples of the floor.
        let problems = ScanCaptureAdvice.problems(
            tracking: .normal, secondsTrackingNotNormal: 0, coverage: seen, elapsedSeconds: 89
        )
        XCTAssertEqual(problems, [.floorMissing])
        XCTAssertEqual(ScanCaptureAdvice.warning(for: problems), "Point the iPad at the floor too.")
        XCTAssertNotNil(ScanCaptureAdvice.finishQuestion(for: problems))
    }

    // MARK: - The hint next to the button

    func testTheHintDoesNotSayThatTheScanCannotBeCheckedWithoutTheFloor() {
        // It can: the check goes by the walls when the floor was not seen.
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.floorMissing]),
            "Still missing: the floor. Without it the app cannot check the height of the floor."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.wallsMissing]),
            "Still missing: the walls. Without them the app cannot check the scan."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.secondWallDirectionMissing]),
            "Still missing: walls on a second side. Without them the app cannot check the scan."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.secondWallDirectionMissing, .floorMissing]),
            "Still missing: walls on a second side, the floor. Without them the app cannot check the scan."
        )
    }

    // MARK: - The recording

    func testTheFirstStateIsWrittenAlsoWhenThereIsNoWarning() {
        var record = ScanCaptureRecord()
        XCTAssertEqual(
            record.line(warning: nil, tracking: .normal, coverage: seen),
            "capture warning: none [tracking=normal walls=2327 directions=2 floor=7]"
        )
    }

    func testEveryChangeOfTheWarningIsWrittenOnce() {
        var record = ScanCaptureRecord()
        let nothing = ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0)
        XCTAssertNotNil(record.line(warning: nil, tracking: .initializing, coverage: nothing))
        XCTAssertNil(record.line(warning: nil, tracking: .normal, coverage: nothing))
        XCTAssertNil(record.line(warning: nil, tracking: .normal, coverage: seen))
        XCTAssertEqual(
            record.line(warning: "Point the iPad at the floor too.", tracking: .normal, coverage: seen),
            "capture warning: Point the iPad at the floor too. [tracking=normal walls=2327 directions=2 floor=7]"
        )
        XCTAssertNil(record.line(warning: "Point the iPad at the floor too.", tracking: .normal, coverage: seen))
        let more = ScanCoverage(wallSampleCount: 2400, wallDirectionCount: 2, floorSampleCount: 20)
        XCTAssertEqual(
            record.line(warning: nil, tracking: .normal, coverage: more),
            "capture warning: none [tracking=normal walls=2400 directions=2 floor=20]"
        )
    }

    func testANewCaptureWritesItsFirstStateAgain() {
        var record = ScanCaptureRecord()
        XCTAssertNotNil(record.line(warning: nil, tracking: .normal, coverage: seen))
        record = ScanCaptureRecord()
        XCTAssertNotNil(record.line(warning: nil, tracking: .normal, coverage: seen))
    }

    func testTheEndOfACaptureIsWrittenWithWhatWasSeen() {
        XCTAssertEqual(
            ScanCaptureRecord.endLine(after: 89.4, coverage: seen, problems: [.floorMissing]),
            "capture ended after 89 s [walls=2327 directions=2 floor=7] missing: floor"
        )
        let all = ScanCoverage(wallSampleCount: 984, wallDirectionCount: 2, floorSampleCount: 140)
        XCTAssertEqual(
            ScanCaptureRecord.endLine(after: 40, coverage: all, problems: []),
            "capture ended after 40 s [walls=984 directions=2 floor=140] missing: nothing"
        )
        XCTAssertEqual(
            ScanCaptureRecord.endLine(after: 40, coverage: all, problems: [.wallsMissing, .secondWallDirectionMissing, .positionLost]),
            "capture ended after 40 s [walls=984 directions=2 floor=140] missing: walls, second side of walls"
        )
    }

    func testWhatTheUserAnsweredIsWritten() {
        XCTAssertEqual(
            ScanCaptureRecord.questionLine(for: [.floorMissing], coverage: seen),
            "finish asked, missing: floor [walls=2327 directions=2 floor=7]"
        )
        XCTAssertEqual(ScanCaptureRecord.answerLine(finishesAnyway: true), "finish asked, answer: finish anyway")
        XCTAssertEqual(ScanCaptureRecord.answerLine(finishesAnyway: false), "finish asked, answer: keep scanning")
    }
}
