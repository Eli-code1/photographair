import XCTest
@testable import IndoorAirMapperCore

final class HVACPipelinePolicyTests: XCTestCase {
    private func decide(
        busy: Bool = false,
        samplingAllowed: Bool = true,
        roomMatches: Bool = true,
        trackingNormal: Bool = true,
        frameIsNew: Bool = true
    ) -> HVACFrameDecision {
        HVACPipelinePolicy.decide(
            isDetectionRunning: busy,
            isSamplingAllowed: samplingAllowed,
            activeRoomMatches: roomMatches,
            trackingIsNormal: trackingNormal,
            frameIsNew: frameIsNew
        )
    }

    func testProcessesWhenEverythingIsReady() {
        XCTAssertEqual(decide(), .process)
    }

    /// Frames are dropped while a detection runs, never queued (spec §45).
    func testBusyDetectorDropsTheFrame() {
        XCTAssertEqual(decide(busy: true), .skipBusy)
    }

    /// Observations from such frames would be in an unknown coordinate frame (AR session rule 7).
    func testSamplingNotAllowedOrOtherRoomSkips() {
        XCTAssertEqual(decide(samplingAllowed: false), .skipSamplingNotAllowed)
        XCTAssertEqual(decide(roomMatches: false), .skipOtherRoom)
    }

    func testLimitedTrackingSkips() {
        XCTAssertEqual(decide(trackingNormal: false), .skipTrackingNotNormal)
    }

    func testSameFrameTwiceSkips() {
        XCTAssertEqual(decide(frameIsNew: false), .skipNoNewFrame)
    }

    /// The room check comes first: a frame of another room is never "busy" or "limited", it is simply not ours.
    func testOtherRoomWinsOverOtherReasons() {
        XCTAssertEqual(decide(busy: true, samplingAllowed: false, roomMatches: false, trackingNormal: false), .skipOtherRoom)
    }

    // MARK: - Save schedule

    func testNothingToSaveUntilSomethingChanged() {
        var schedule = HVACCandidateSaveSchedule()
        XCTAssertFalse(schedule.shouldSave(now: 100))
        XCTAssertFalse(schedule.shouldSaveOnStop())
    }

    func testChangesAreSavedAtMostOnceEveryTwoSeconds() {
        var schedule = HVACCandidateSaveSchedule()
        schedule.markChanged()
        XCTAssertTrue(schedule.shouldSave(now: 10))
        schedule.markChanged()
        XCTAssertFalse(schedule.shouldSave(now: 11))
        XCTAssertFalse(schedule.shouldSave(now: 11.9))
        XCTAssertTrue(schedule.shouldSave(now: 12))
        XCTAssertFalse(schedule.shouldSave(now: 20), "nothing changed since the last save")
        XCTAssertEqual(HVACCandidateSaveSchedule.minimumIntervalSeconds, 2)
    }

    func testStopSavesPendingChangesOnce() {
        var schedule = HVACCandidateSaveSchedule()
        schedule.markChanged()
        XCTAssertTrue(schedule.shouldSave(now: 10))
        schedule.markChanged()
        XCTAssertTrue(schedule.shouldSaveOnStop())
        XCTAssertFalse(schedule.shouldSaveOnStop())
    }

    // MARK: - Watchdog

    func testDetectionIsOverdueOnlyAfterTheTimeout() {
        XCTAssertEqual(HVACDetectionConstants.detectionTimeoutSeconds, 5)
        XCTAssertFalse(HVACPipelinePolicy.isDetectionOverdue(startedAt: nil, now: 100))
        XCTAssertFalse(HVACPipelinePolicy.isDetectionOverdue(startedAt: 100, now: 104.9))
        XCTAssertTrue(HVACPipelinePolicy.isDetectionOverdue(startedAt: 100, now: 105))
    }
}

/// A save of hvac-candidates.json that failed (a full disk for a moment) is tried again: before the fix the schedule
/// took it as saved, so the file stayed behind the list until the next change.
final class HVACCandidateSaveRetryTests: XCTestCase {
    func testAFailedSaveIsTriedAgainAfterTheInterval() {
        var schedule = HVACCandidateSaveSchedule()
        schedule.markChanged()
        XCTAssertTrue(schedule.shouldSave(now: 10))
        schedule.markSaveFailed()
        XCTAssertFalse(schedule.shouldSave(now: 11), "not sooner than the interval")
        XCTAssertTrue(schedule.shouldSave(now: 12), "tried again with no new change")
        XCTAssertFalse(schedule.shouldSave(now: 14), "once it went, nothing is left")
    }

    func testAFailedSaveIsWrittenAtTheStop() {
        var schedule = HVACCandidateSaveSchedule()
        schedule.markChanged()
        XCTAssertTrue(schedule.shouldSave(now: 10))
        schedule.markSaveFailed()
        XCTAssertTrue(schedule.shouldSaveOnStop())
    }
}
