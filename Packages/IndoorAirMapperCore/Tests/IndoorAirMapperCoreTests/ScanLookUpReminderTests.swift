import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 47, point 4: during a scan that searches for vents, the capture hint asks once to look up
/// at the ceiling when the camera has not looked up for 3 s by 12 s into the scan (`earliestSeconds`).
final class ScanLookUpReminderTests: XCTestCase {
    private let level: Double = 0
    private let up: Double = 40

    /// Readings every 0.25 s, as the capture loop takes them, from `start` to `end`.
    private func observe(_ reminder: inout ScanLookUpReminder, pitch: Double?, from start: TimeInterval, to end: TimeInterval) {
        var time = start
        while time < end - 1e-9 {
            reminder.observe(pitchDegrees: pitch, elapsedSeconds: time)
            time += 0.25
        }
    }

    func testNeverLookedUpTheHintComesAtItsEarliestTimeAndGoesAfter15Seconds() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        XCTAssertEqual(ScanLookUpReminder.earliestSeconds, 12)
        observe(&reminder, pitch: level, from: 0, to: ScanLookUpReminder.earliestSeconds)
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 11.75), "not before its earliest time")
        observe(&reminder, pitch: level, from: ScanLookUpReminder.earliestSeconds, to: 12.25)
        XCTAssertTrue(reminder.isShown(elapsedSeconds: 12))
        observe(&reminder, pitch: level, from: 12.25, to: 27)
        XCTAssertTrue(reminder.isShown(elapsedSeconds: 26.9))
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 27), "gone after 15 s")
        observe(&reminder, pitch: level, from: 27, to: 60)
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 60), "said once")
    }

    func testLookedUpFor2SecondsTheHintStillComes() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        observe(&reminder, pitch: up, from: 0, to: 2)
        observe(&reminder, pitch: level, from: 2, to: 12.25)
        XCTAssertEqual(reminder.lookedUpSeconds, 2, accuracy: 0.3)
        XCTAssertTrue(reminder.isShown(elapsedSeconds: 12))
    }

    func testLookedUpFor3SecondsInAllTheHintNeverComes() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        // Three looks of a second each: 3 s in all.
        for start in [1.0, 4.0, 7.0] {
            observe(&reminder, pitch: up, from: start, to: start + 1.25)
            observe(&reminder, pitch: level, from: start + 1.25, to: start + 3)
        }
        observe(&reminder, pitch: level, from: 10, to: 30)
        XCTAssertGreaterThanOrEqual(reminder.lookedUpSeconds, 3)
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 12))
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 20))
    }

    func testLookingUpFor3SecondsWhileItIsShownTakesItAwayForGood() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        observe(&reminder, pitch: level, from: 0, to: 14)
        XCTAssertTrue(reminder.isShown(elapsedSeconds: 14))
        observe(&reminder, pitch: up, from: 14, to: 16)
        XCTAssertTrue(reminder.isShown(elapsedSeconds: 16), "2 s up is not yet enough")
        observe(&reminder, pitch: up, from: 16, to: 17.25)
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 17.25))
        observe(&reminder, pitch: level, from: 17.25, to: 25)
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 25))
    }

    func testA34DegreeLookIsNotUpAndNoFrameIsNotUp() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        observe(&reminder, pitch: 34, from: 0, to: 5)
        observe(&reminder, pitch: nil, from: 5, to: 10)
        XCTAssertEqual(reminder.lookedUpSeconds, 0)
        observe(&reminder, pitch: 35, from: 10, to: 11)
        XCTAssertEqual(reminder.lookedUpSeconds, 0.75, accuracy: 0.01, "from the first reading at 35 degrees to the last")
    }

    /// Readings far apart (the camera gave no frame) count at most a second.
    func testAGapBetweenReadingsCountsAtMostASecond() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        reminder.observe(pitchDegrees: up, elapsedSeconds: 1)
        reminder.observe(pitchDegrees: up, elapsedSeconds: 6)
        XCTAssertEqual(reminder.lookedUpSeconds, 1, accuracy: 0.001)
    }

    func testWithoutTheSearchForVentsItNeverComes() {
        var reminder = ScanLookUpReminder(searchesForVents: false)
        observe(&reminder, pitch: level, from: 0, to: 20)
        XCTAssertFalse(reminder.isShown(elapsedSeconds: 14))
    }

    func testItNeverBlocksFinishing() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        observe(&reminder, pitch: level, from: 0, to: 13)
        XCTAssertTrue(reminder.isShown(elapsedSeconds: 13))
        let coverage = ScanCoverage(wallSampleCount: 200, wallDirectionCount: 2, floorSampleCount: 100)
        let problems = ScanCaptureAdvice.problems(tracking: .normal, secondsTrackingNotNormal: 0, coverage: coverage, elapsedSeconds: 13)
        XCTAssertTrue(problems.isEmpty)
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: problems))
        XCTAssertNil(ScanCaptureAdvice.finishQuestion(for: problems))
        XCTAssertNil(ScanCaptureAdvice.finishHint(for: problems))
        XCTAssertEqual(ScanCaptureAdvice.captureHint(for: problems, lookUpReminderIsShown: true), ScanLookUpReminder.text)
        XCTAssertNil(ScanCaptureAdvice.captureHint(for: problems, lookUpReminderIsShown: false))
    }

    /// What the user must know about the capture comes first: the reminder waits behind it.
    func testAProblemOfTheCaptureComesBeforeTheReminder() {
        XCTAssertEqual(ScanCaptureAdvice.captureHint(for: [.floorMissing], lookUpReminderIsShown: true), "Point the iPad at the floor too.")
        XCTAssertEqual(ScanCaptureAdvice.captureHint(for: [], lookUpReminderIsShown: true), ScanLookUpReminder.text)
    }

    func testThePitchOfTheCamera() throws {
        func camera(lookingUp degrees: Float) -> simd_float4x4 {
            let angle = degrees * .pi / 180
            let back = -SIMD3<Float>(0, sin(angle), -cos(angle))
            let right = SIMD3<Float>(1, 0, 0)
            let upVector = simd_cross(back, right)
            return simd_float4x4(SIMD4(right, 0), SIMD4(upVector, 0), SIMD4(back, 0), SIMD4(0, 1.5, 0, 1))
        }
        XCTAssertEqual(try XCTUnwrap(ScanLookUpReminder.pitchDegrees(cameraToWorld: camera(lookingUp: 40))), 40, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(ScanLookUpReminder.pitchDegrees(cameraToWorld: camera(lookingUp: 0))), 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(ScanLookUpReminder.pitchDegrees(cameraToWorld: camera(lookingUp: -30))), -30, accuracy: 0.01)
    }

    func testTheTextAndItsKind() {
        XCTAssertEqual(ScanLookUpReminder.text, "Look up at the ceiling once so the app can find the vents up there.")
        XCTAssertEqual(AppMessage.captureLookUp.kind, .information)
        XCTAssertEqual(AppMessage.captureLookUp.place, .captureScreen)
        XCTAssertEqual(AppMessage.captureLookUp.texts, [ScanLookUpReminder.text])
        XCTAssertEqual(ScanLookUpReminder.pitchDegreesUp, 35)
        XCTAssertEqual(ScanLookUpReminder.lookedUpSecondsNeeded, 3)
        XCTAssertEqual(ScanLookUpReminder.longestShownSeconds, 15)
    }
}
