import XCTest
@testable import IndoorAirMapperCore

/// Task 109 (the owner: "please remove the keep scanning timer"): the scan no longer counts down "Keep scanning: 11 s",
/// and Finish Room is not locked for a minimum time. What protects a scan that is too short stays: the hint of what
/// is still missing, and the question when Finish Room is tapped before the walls and the floor were seen.
final class ScanWithoutTimerTests: XCTestCase {
    private let nothing = ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0)
    private let complete = ScanCoverage(wallSampleCount: 200, wallDirectionCount: 2, floorSampleCount: 100)

    private func problems(coverage: ScanCoverage, elapsed: TimeInterval) -> [ScanCaptureProblem] {
        ScanCaptureAdvice.problems(tracking: .normal, secondsTrackingNotNormal: 0, coverage: coverage, elapsedSeconds: elapsed)
    }

    func testFinishRoomIsAllowedFromTheFirstSecond() {
        for elapsed in [0, 0.5, 3, 7.9, 11.9] as [TimeInterval] {
            let found = problems(coverage: complete, elapsed: elapsed)
            XCTAssertEqual(found, [], "nothing to say at \(elapsed) s")
            XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: found), "allowed at \(elapsed) s")
            XCTAssertNil(ScanCaptureAdvice.finishHint(for: found), "no hint at \(elapsed) s")
        }
    }

    func testNoTextCountsSeconds() {
        for elapsed in stride(from: 0.0, through: 14, by: 0.5) {
            for coverage in [nothing, complete] {
                let found = problems(coverage: coverage, elapsed: elapsed)
                let texts = [ScanCaptureAdvice.finishHint(for: found), ScanCaptureAdvice.warning(for: found)].compactMap { $0 }
                for text in texts {
                    XCTAssertFalse(text.contains("Keep scanning"), text)
                    XCTAssertNil(text.range(of: #"\d+ s\b"#, options: .regularExpression), "a count of seconds: \(text)")
                }
            }
        }
    }

    func testNoTableTextCountsDown() {
        let texts = AppMessage.allCases.flatMap(\.texts)
        XCTAssertEqual(texts.filter { $0.hasPrefix("Keep scanning:") }, [])
    }

    func testTheHintOfWhatIsStillMissingStaysAsItWas() {
        let found = problems(coverage: nothing, elapsed: 30)
        XCTAssertEqual(found, [.wallsMissing, .floorMissing])
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: found),
            "Still missing: the walls, the floor. Without them the scan can't be checked."
        )
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: found), "what is missing never locks the button")
    }

    /// Without the timer Finish Room can be tapped in the first seconds, before the hints of what is missing start
    /// (`coverageGraceSeconds`). That tap still asks about the walls and the floor.
    func testAnEarlyTapOnFinishRoomStillAsksAboutTheWallsAndTheFloor() {
        let early = ScanCaptureAdvice.problems(
            tracking: .normal, secondsTrackingNotNormal: 0, coverage: nothing, elapsedSeconds: 2, whenFinishing: true
        )
        XCTAssertEqual(early, [.wallsMissing, .floorMissing])
        XCTAssertEqual(ScanCaptureAdvice.finishQuestion(for: early)?.title, "The iPad barely saw the walls and the floor.")
        // The screen itself stays quiet in those first seconds: at the start everything is missing.
        XCTAssertEqual(problems(coverage: nothing, elapsed: 2), [])
        // A scan that saw the room has nothing to ask, however short.
        let seen = ScanCaptureAdvice.problems(
            tracking: .normal, secondsTrackingNotNormal: 0, coverage: complete, elapsedSeconds: 2, whenFinishing: true
        )
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: seen))
    }

    func testTheRecordingOfAnEarlyEndSaysWhatWasMissing() {
        let early = ScanCaptureAdvice.problems(
            tracking: .normal, secondsTrackingNotNormal: 0, coverage: nothing, elapsedSeconds: 3, whenFinishing: true
        )
        XCTAssertEqual(
            ScanCaptureRecord.endLine(after: 3, coverage: nothing, problems: early),
            "capture ended after 3 s [walls=0 directions=0 floor=0] missing: walls, floor"
        )
    }

    /// The reminders that waited for Finish Room to unlock keep their time into the scan.
    func testTheRemindersKeepTheirTimeIntoTheScan() {
        XCTAssertEqual(ScanLookUpReminder.earliestSeconds, 12)
        XCTAssertEqual(WorldMapCaptureHint.earliestSeconds, 12)
        var mapHint = WorldMapCaptureHint()
        mapHint.observe(status: .limited, elapsedSeconds: 11.9)
        XCTAssertFalse(mapHint.isShown(elapsedSeconds: 11.9))
        mapHint.observe(status: .limited, elapsedSeconds: 12)
        XCTAssertTrue(mapHint.isShown(elapsedSeconds: 12))
        var lookUp = ScanLookUpReminder(searchesForVents: true)
        lookUp.observe(pitchDegrees: 0, elapsedSeconds: 11.9)
        XCTAssertFalse(lookUp.isShown(elapsedSeconds: 11.9))
        lookUp.observe(pitchDegrees: 0, elapsedSeconds: 12)
        XCTAssertTrue(lookUp.isShown(elapsedSeconds: 12))
    }
}
