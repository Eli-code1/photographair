import XCTest
import simd
@testable import IndoorAirMapperCore

/// After anything that can change the coordinate frame, the frame is unverified until live
/// samples of the real room agree with the saved room model.
///
/// The case from the field: the annotation screen was closed (the session was paused) and opened
/// again. ARKit resumed in a frame that was 0.46 m lower and 1.16 m to the side. The anchors kept
/// their numbers in the new frame, so the marker read "on the origin", and a sampler was stored
/// 1.247 m from where it really was.
final class WorldFrameVerificationTests: XCTestCase {
    private let onOrigin = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0)
    private let offset = WorldFrameDeviation(positionMeters: 0.008, yawDegrees: 0)

    private func reading(_ deviation: WorldFrameDeviation, cameraJumped: Bool = false) -> WorldFrameEvent {
        .markerRead(deviation: deviation, cameraJumped: cameraJumped)
    }

    /// A room whose scan is finished: the configuration was changed and the marker confirmed the frame.
    private func heldAfterScan() -> WorldFrameStateMachine {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        _ = machine.handle(reading(offset), at: 20.1)
        feedStableReadings(&machine, from: 20.5)
        XCTAssertEqual(machine.state, .held)
        return machine
    }

    private func feedStableReadings(_ machine: inout WorldFrameStateMachine, from time: TimeInterval) {
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(reading(onOrigin), at: time + Double(index) * 0.02)
        }
    }

    // MARK: - What makes the frame unverified

    func testTheMarkerAloneIsNotEnoughAfterThePauseAndRun() {
        var machine = heldAfterScan()
        _ = machine.handle(.interrupted, at: 30)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 90)
        // The marker moved with the frame, so it reads "on the origin".
        feedStableReadings(&machine, from: 90.1)

        XCTAssertEqual(machine.state, .unverified)
    }

    func testTheMarkerAloneIsNotEnoughAfterTheAppWasInTheBackground() {
        var machine = heldAfterScan()
        _ = machine.handle(.interrupted, at: 30)
        _ = machine.handle(.resumed, at: 90)
        feedStableReadings(&machine, from: 90.1)

        XCTAssertEqual(machine.state, .unverified)
    }

    func testRelocalizingMakesTheFrameUnverifiedAtOnce() {
        var machine = heldAfterScan()
        _ = machine.handle(.trackingObserved(.relocalizing), at: 30)
        XCTAssertEqual(machine.state, .unverified)
    }

    func testTrackingNotAvailableMakesTheFrameUnverifiedAtOnce() {
        var machine = heldAfterScan()
        _ = machine.handle(.trackingObserved(.notAvailable), at: 30)
        XCTAssertEqual(machine.state, .unverified)
    }

    func testShortLimitedTrackingKeepsTheFrame() {
        var machine = heldAfterScan()
        _ = machine.handle(.trackingObserved(.insufficientFeatures), at: 30)
        _ = machine.handle(.trackingObserved(.insufficientFeatures), at: 30 + WorldFrameConstants.trackingLossLimitSeconds - 0.1)
        _ = machine.handle(.trackingObserved(.normal), at: 30 + WorldFrameConstants.trackingLossLimitSeconds)
        XCTAssertEqual(machine.state, .held)
    }

    func testLimitedTrackingForLongerThanTheLimitMakesTheFrameUnverified() {
        // Without visual tracking the pose drifts, and the marker drifts with it.
        for condition in [TrackingCondition.insufficientFeatures, .excessiveMotion, .initializing, .limitedForUnknownReason] {
            var machine = heldAfterScan()
            _ = machine.handle(.trackingObserved(condition), at: 30)
            _ = machine.handle(.trackingObserved(condition), at: 30 + WorldFrameConstants.trackingLossLimitSeconds + 0.1)
            XCTAssertEqual(machine.state, .unverified, "\(condition)")
        }
    }

    func testTwoShortLimitedPeriodsDoNotAddUp() {
        var machine = heldAfterScan()
        let almost = WorldFrameConstants.trackingLossLimitSeconds * 0.8
        _ = machine.handle(.trackingObserved(.excessiveMotion), at: 30)
        _ = machine.handle(.trackingObserved(.excessiveMotion), at: 30 + almost)
        _ = machine.handle(.trackingObserved(.normal), at: 31 + almost)
        _ = machine.handle(.trackingObserved(.excessiveMotion), at: 40)
        _ = machine.handle(.trackingObserved(.excessiveMotion), at: 40 + almost)
        XCTAssertEqual(machine.state, .held)
    }

    func testTrackingDuringACaptureDoesNotCount() {
        // While RoomPlan captures, the frame is the one of the capture, whatever tracking does.
        // The alignment check at the end of the scan is what verifies it.
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.trackingObserved(.initializing), at: 0.1)
        _ = machine.handle(.trackingObserved(.relocalizing), at: 5)
        XCTAssertEqual(machine.state, .held)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        _ = machine.handle(reading(offset), at: 20.1)
        feedStableReadings(&machine, from: 20.5)
        XCTAssertEqual(machine.state, .held)
    }

    func testTheNormalSwitchAfterAScanNeedsNoPhysicalVerification() {
        XCTAssertEqual(heldAfterScan().state, .held)
    }

    // MARK: - Leaving the unverified state

    private func unverifiedMachine() -> WorldFrameStateMachine {
        var machine = heldAfterScan()
        _ = machine.handle(.trackingObserved(.relocalizing), at: 30)
        _ = machine.handle(.trackingObserved(.normal), at: 31)
        return machine
    }

    func testNormalTrackingAndAMarkerInPlaceDoNotVerifyTheFrame() {
        var machine = unverifiedMachine()
        feedStableReadings(&machine, from: 32)
        for second in 33..<60 {
            _ = machine.handle(.trackingObserved(.normal), at: Double(second))
            _ = machine.handle(.timePassed, at: Double(second))
        }
        XCTAssertEqual(machine.state, .unverified)
    }

    func testAPhysicalVerificationThatPassedHoldsTheFrame() {
        var machine = unverifiedMachine()
        _ = machine.handle(.physicalVerification(passed: true), at: 35)
        XCTAssertEqual(machine.state, .held)
        XCTAssertEqual(machine.failedVerifications, 0)
    }

    func testAPhysicalVerificationThatFailedKeepsTheFrameUnverified() {
        var machine = unverifiedMachine()
        _ = machine.handle(.physicalVerification(passed: false), at: 35)
        XCTAssertEqual(machine.state, .unverified)
        XCTAssertEqual(machine.failedVerifications, 1)
    }

    func testRepeatedFailureEndsPlacingForTheRoom() {
        var machine = unverifiedMachine()
        for attempt in 1...WorldFrameConstants.maximumVerificationAttempts {
            _ = machine.handle(.physicalVerification(passed: false), at: 35 + Double(attempt))
        }
        XCTAssertEqual(machine.state, .lost)
        XCTAssertTrue(machine.hasGivenUp)
        // Nothing brings it back, not even running the configuration again.
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 60)
        _ = machine.handle(.physicalVerification(passed: true), at: 61)
        XCTAssertEqual(machine.state, .lost)
    }

    func testANewScanStartsAfresh() {
        var machine = unverifiedMachine()
        for attempt in 1...WorldFrameConstants.maximumVerificationAttempts {
            _ = machine.handle(.physicalVerification(passed: false), at: 35 + Double(attempt))
        }
        _ = machine.handle(.roomBegan, at: 100)
        XCTAssertEqual(machine.state, .held)
        XCTAssertFalse(machine.hasGivenUp)
    }

    func testAVerificationCountsOnlyWhileUnverified() {
        var machine = heldAfterScan()
        _ = machine.handle(.physicalVerification(passed: false), at: 30)
        XCTAssertEqual(machine.state, .held)
        XCTAssertEqual(machine.failedVerifications, 0)
    }

    func testAVerificationThatPassedDoesNotCoverALaterInterruption() {
        var machine = unverifiedMachine()
        _ = machine.handle(.physicalVerification(passed: true), at: 35)
        _ = machine.handle(.interrupted, at: 40)
        _ = machine.handle(.resumed, at: 50)
        feedStableReadings(&machine, from: 50.1)
        XCTAssertEqual(machine.state, .unverified)
    }

    func testAnOriginThatMovedIsStillPutBackWhileUnverified() {
        var machine = unverifiedMachine()
        let moved = WorldFrameDeviation(positionMeters: 0.5, yawDegrees: 0)
        XCTAssertEqual(machine.handle(reading(moved), at: 32), .correctOrigin)
        XCTAssertEqual(machine.state, .unverified)
    }

    func testConstants() {
        XCTAssertEqual(WorldFrameConstants.trackingLossLimitSeconds, 2)
        XCTAssertEqual(WorldFrameConstants.maximumVerificationAttempts, 3)
    }

    // MARK: - What is allowed while unverified

    func testNothingMayBePlacedWhileUnverified() {
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: .unverified, isSessionRunning: true, isBlocked: false))
    }

    func testCandidatesAreNotGatheredWhileUnverified() {
        XCTAssertFalse(PlacementPolicy.isSamplingAllowed(tracking: .normal, frameState: .unverified, isSessionRunning: true))
    }

    func testSamplesForTheVerificationItselfAreAllowedWhileUnverified() {
        XCTAssertTrue(PlacementPolicy.isVerificationSamplingAllowed(tracking: .normal, frameState: .unverified, isSessionRunning: true))
        XCTAssertTrue(PlacementPolicy.isVerificationSamplingAllowed(tracking: .normal, frameState: .held, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isVerificationSamplingAllowed(tracking: .relocalizing, frameState: .unverified, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isVerificationSamplingAllowed(tracking: .normal, frameState: .restoring, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isVerificationSamplingAllowed(tracking: .normal, frameState: .lost, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isVerificationSamplingAllowed(tracking: .normal, frameState: .unverified, isSessionRunning: false))
    }

    func testMarkersAndCameraPosesNeedAVerifiedFrame() {
        XCTAssertTrue(PlacementPolicy.isFrameVerified(frameState: .held, isSessionRunning: true, sessionHoldsThisRoom: true))
        for state in [WorldFrameState.unverified, .restoring, .lost, .notEstablished] {
            XCTAssertFalse(PlacementPolicy.isFrameVerified(frameState: state, isSessionRunning: true, sessionHoldsThisRoom: true), "\(state)")
        }
        XCTAssertFalse(PlacementPolicy.isFrameVerified(frameState: .held, isSessionRunning: false, sessionHoldsThisRoom: true))
        XCTAssertFalse(PlacementPolicy.isFrameVerified(frameState: .held, isSessionRunning: true, sessionHoldsThisRoom: false))
    }

    // MARK: - Texts

    func testTexts() {
        XCTAssertEqual(
            WorldFrameTexts.message(for: .unverified, hasGivenUp: false),
            "The iPad's position in the room could not be confirmed. Look around slowly at the walls and the floor."
        )
        XCTAssertEqual(
            WorldFrameTexts.message(for: .lost, hasGivenUp: true),
            "Placing in AR is not available for this room anymore. You can still edit annotations and type positions in Review in 3D."
        )
        XCTAssertNil(WorldFrameTexts.message(for: .held, hasGivenUp: false))
        XCTAssertNotNil(WorldFrameTexts.message(for: .lost, hasGivenUp: false))
        XCTAssertTrue(WorldFrameTexts.offersTryAgain(for: .unverified, hasGivenUp: false))
        XCTAssertTrue(WorldFrameTexts.offersTryAgain(for: .lost, hasGivenUp: false))
        XCTAssertFalse(WorldFrameTexts.offersTryAgain(for: .lost, hasGivenUp: true))
        XCTAssertFalse(WorldFrameTexts.offersTryAgain(for: .held, hasGivenUp: false))
    }
}

extension WorldFrameVerificationTests {
    /// "Try Again" after a lost frame runs the configuration again. A marker that was missing
    /// or jumping cannot vouch for the frame afterwards.
    func testAFrameThatComesBackAfterItWasLostIsUnverified() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        _ = machine.handle(.timePassed, at: 20 + WorldFrameConstants.restoreTimeLimitSeconds + 1)
        XCTAssertEqual(machine.state, .lost)
        XCTAssertFalse(machine.hasGivenUp)

        _ = machine.handle(.configurationChanged(hasMarker: true), at: 60)
        for index in 0..<(WorldFrameConstants.requiredStableReadings + 1) {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 60.1 + Double(index) * 0.02)
        }

        XCTAssertEqual(machine.state, .unverified)
    }

    func testACameraThatDeliversNoFramesCountsAsTrackingNotAvailable() {
        XCTAssertEqual(TrackingCondition.observed(.normal, secondsSinceNewestFrame: 0.1), .normal)
        XCTAssertEqual(TrackingCondition.observed(.normal, secondsSinceNewestFrame: 0.6), .notAvailable)
        XCTAssertEqual(TrackingCondition.observed(.insufficientFeatures, secondsSinceNewestFrame: 0.6), .notAvailable)
        XCTAssertEqual(TrackingCondition.observed(.relocalizing, secondsSinceNewestFrame: 0), .relocalizing)
    }
}
