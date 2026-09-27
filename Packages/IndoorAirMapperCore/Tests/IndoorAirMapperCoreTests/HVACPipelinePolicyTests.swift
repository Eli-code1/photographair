import XCTest
@testable import IndoorAirMapperCore

final class HVACPipelinePolicyTests: XCTestCase {
    private func decide(
        busy: Bool = false,
        placementAllowed: Bool = true,
        roomMatches: Bool = true,
        trackingNormal: Bool = true,
        frameIsNew: Bool = true
    ) -> HVACFrameDecision {
        HVACPipelinePolicy.decide(
            isDetectionRunning: busy,
            isPlacementAllowed: placementAllowed,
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

    /// Observations from such frames would be in an unknown coordinate frame (AR session rule 6).
    func testPlacementNotAllowedOrOtherRoomSkips() {
        XCTAssertEqual(decide(placementAllowed: false), .skipPlacementNotAllowed)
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
        XCTAssertEqual(decide(busy: true, placementAllowed: false, roomMatches: false, trackingNormal: false), .skipOtherRoom)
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
}
