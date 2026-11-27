import XCTest
@testable import IndoorAirMapperCore

/// Task 53, point 2: coming back to a room. The session starts from the saved map, ARKit finds
/// the room, the marker holds the frame, the position check confirms it, and placing opens.
final class RoomFindingTests: XCTestCase {
    // MARK: - When ARKit has found the room

    func testTheRoomIsFoundWhenTheIPadKnowsItsPlaceAndTheMarkerIsBack() {
        XCTAssertTrue(RoomFinding.isMatched(tracking: .normal, markerSeen: true))
        XCTAssertFalse(RoomFinding.isMatched(tracking: .relocalizing, markerSeen: true), "still matching the map")
        XCTAssertFalse(RoomFinding.isMatched(tracking: .normal, markerSeen: false), "without the marker the frame of the scan is not known")
        for tracking in TrackingCondition.allCases where tracking != .normal {
            XCTAssertFalse(RoomFinding.isMatched(tracking: tracking, markerSeen: true), tracking.rawValue)
        }
    }

    // MARK: - The 60 s and 180 s lines

    func testTheFirstMinuteIsOneCalmLine() {
        var finding = RoomFinding()
        for second in stride(from: 0.0, to: 60, by: 0.25) {
            finding.observe(secondsSinceStart: second, isMatched: false)
            XCTAssertEqual(finding.phase, .lookingAround, "\(second)")
        }
        XCTAssertEqual(finding.line, "Finding the room. Look around slowly, the way you did when you scanned it.")
        XCTAssertEqual(finding.kind, .information)
        XCTAssertEqual(finding.buttons, [])
        XCTAssertTrue(finding.showsProgress)
    }

    func testAfter60SecondsTheUserIsAskedWithTwoPlainButtons() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: RoomFinding.askAfterSeconds, isMatched: false)
        XCTAssertEqual(finding.phase, .notFoundYet)
        XCTAssertEqual(finding.line, "The iPad hasn't found this room yet. Keep looking around, or place in Review in 3D instead.")
        XCTAssertEqual(finding.kind, .shouldKnow)
        XCTAssertEqual(finding.buttons, [.keepLooking, .openReview])
        XCTAssertEqual(finding.buttons.map(\.title), ["Keep Looking", "Open Review in 3D"])
    }

    func testKeepLookingGoesBackToTheCalmLineUntil180Seconds() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 70, isMatched: false)
        finding.keepLooking()
        XCTAssertEqual(finding.phase, .lookingAround)
        finding.observe(secondsSinceStart: 179, isMatched: false)
        XCTAssertEqual(finding.phase, .lookingAround, "the question is not asked twice")
        finding.observe(secondsSinceStart: RoomFinding.giveUpAfterSeconds, isMatched: false)
        XCTAssertEqual(finding.phase, .notFound)
    }

    /// Task 120 (audit M3): after 180 s the ways out stand beside Keep Looking, and the search goes on.
    func testAfter180SecondsTheWaysOutStandBesideKeepLooking() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 100, isMatched: false)
        finding.observe(secondsSinceStart: 180, isMatched: false)
        XCTAssertEqual(finding.phase, .notFound)
        XCTAssertEqual(finding.buttons, [.keepLooking, .openReview, .scanAgain])
        XCTAssertEqual(finding.buttons.map(\.title), ["Keep Looking", "Open Review in 3D", "Scan Again"])
        XCTAssertEqual(finding.kind, .shouldKnow)
        XCTAssertFalse(finding.showsProgress)
        finding.observe(secondsSinceStart: 200, isMatched: true)
        XCTAssertEqual(finding.phase, .found, "a late match still opens placing")
    }

    func testAMatchEndsTheLookingAndKeepsTheTime() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 12.5, isMatched: true)
        XCTAssertEqual(finding.phase, .found)
        XCTAssertEqual(finding.foundAfterSeconds, 12.5)
        XCTAssertNil(finding.line, "the screen of placing takes over")
        XCTAssertEqual(finding.buttons, [])
        finding.observe(secondsSinceStart: 70, isMatched: false)
        XCTAssertEqual(finding.phase, .found, "a found room stays found; the frame checks take it from here")
    }

    func testAMatchDuringTheQuestionIsTaken() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 65, isMatched: false)
        finding.observe(secondsSinceStart: 66, isMatched: true)
        XCTAssertEqual(finding.phase, .found)
    }

    // MARK: - From relocalizing to placing

    /// The steps of a visit, with the real state machine of the frame.
    private func step(_ finding: RoomFinding, _ machine: WorldFrameStateMachine, verifying: Bool = false) -> RoomComeBackStep {
        RoomComeBackStep.of(finding: finding.phase, frameState: machine.state, isVerifyingFrame: verifying, hasGivenUp: machine.hasGivenUp)
    }

    private let onTheOrigin = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0)

    func testRelocalizingThenHeldByTheMarkerThenCheckedThenPlacing() {
        var finding = RoomFinding()
        var machine = WorldFrameStateMachine()
        var time: TimeInterval = 0
        finding.observe(secondsSinceStart: 5, isMatched: RoomFinding.isMatched(tracking: .relocalizing, markerSeen: true))
        machine.handle(.trackingObserved(.relocalizing), at: time)
        XCTAssertEqual(step(finding, machine), .findingTheRoom)
        XCTAssertEqual(machine.state, .notEstablished, "nothing about the frame is known while ARKit looks")

        finding.observe(secondsSinceStart: 9, isMatched: RoomFinding.isMatched(tracking: .normal, markerSeen: true))
        machine.handle(.cameBackFromTheSavedMap, at: time)
        XCTAssertEqual(machine.state, .restoring)
        XCTAssertEqual(step(finding, machine), .holdingTheMarker)

        // The first reading puts the origin onto the marker, the way it does after a scan.
        time += 0.1
        XCTAssertEqual(machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0.012, yawDegrees: 0.3), cameraJumped: false), at: time), .correctOrigin)
        for _ in 0..<WorldFrameConstants.requiredStableReadings {
            time += 0.1
            machine.handle(.markerRead(deviation: onTheOrigin, cameraJumped: false), at: time)
        }
        XCTAssertEqual(machine.state, .unverified, "the marker moves with the map, so the real room must confirm it")
        XCTAssertEqual(step(finding, machine), .checkingThePosition)
        XCTAssertEqual(step(finding, machine, verifying: true), .checkingThePosition)

        machine.handle(.physicalVerification(passed: true), at: time)
        XCTAssertEqual(machine.state, .held)
        XCTAssertEqual(step(finding, machine), .placingOpen)
    }

    func testThreeRejectedChecksCloseThePlacingOfThisVisit() {
        var finding = RoomFinding()
        var machine = WorldFrameStateMachine()
        var time: TimeInterval = 0
        finding.observe(secondsSinceStart: 9, isMatched: true)
        machine.handle(.cameBackFromTheSavedMap, at: time)
        for _ in 0...WorldFrameConstants.requiredStableReadings {
            time += 0.1
            machine.handle(.markerRead(deviation: onTheOrigin, cameraJumped: false), at: time)
        }
        XCTAssertEqual(machine.state, .unverified)
        for attempt in 1...WorldFrameConstants.maximumVerificationAttempts {
            machine.handle(.physicalVerification(passed: false), at: time)
            XCTAssertEqual(machine.hasGivenUp, attempt == WorldFrameConstants.maximumVerificationAttempts)
        }
        XCTAssertEqual(machine.state, .lost)
        XCTAssertEqual(step(finding, machine), .placingClosed)
        XCTAssertEqual(WorldFrameTexts.message(for: machine.state, hasGivenUp: true), WorldFrameTexts.givenUpMessage, "the existing line")
        XCTAssertTrue(AnnotateFramePresentation(AnnotateFrameState(isFrameVerified: false, isVerifyingFrame: false, offersTryAgain: false, hasGivenUp: true)).showsOpenReview)
    }

    func testNothingCanBePlacedBeforeTheFrameIsHeldAndChecked() {
        var machine = WorldFrameStateMachine()
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: machine.state, isSessionRunning: true, isBlocked: false))
        machine.handle(.cameBackFromTheSavedMap, at: 0)
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: machine.state, isSessionRunning: true, isBlocked: false))
        for index in 1...20 {
            machine.handle(.markerRead(deviation: onTheOrigin, cameraJumped: false), at: Double(index) * 0.1)
        }
        XCTAssertEqual(machine.state, .unverified)
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: machine.state, isSessionRunning: true, isBlocked: false))
        XCTAssertFalse(PlacementPolicy.isFrameVerified(frameState: machine.state, isSessionRunning: true, sessionHoldsThisRoom: true))
    }

    func testTheMarkerThatDoesNotSettleLosesTheFrame() {
        var machine = WorldFrameStateMachine()
        machine.handle(.cameBackFromTheSavedMap, at: 0)
        machine.handle(.markerMissing, at: WorldFrameConstants.restoreTimeLimitSeconds + 1)
        XCTAssertEqual(machine.state, .lost)
        XCTAssertFalse(machine.hasGivenUp, "Try Again is offered as after any lost frame")
    }

    func testAComeBackAfterTheMachineGaveUpStartsAfresh() {
        var machine = WorldFrameStateMachine()
        machine.handle(.roomBegan, at: 0)
        machine.handle(.positionCheckRequired, at: 0)
        for _ in 1...3 { machine.handle(.physicalVerification(passed: false), at: 0) }
        XCTAssertTrue(machine.hasGivenUp)
        machine.handle(.roomEnded, at: 1)
        machine.handle(.cameBackFromTheSavedMap, at: 2)
        XCTAssertEqual(machine.state, .restoring)
        XCTAssertFalse(machine.hasGivenUp)
    }

    // MARK: - The texts

    func testTheTextsAreCalmAndHaveTheirKinds() {
        XCTAssertEqual(AppMessage.annotateFindingTheRoom.kind, .information)
        XCTAssertEqual(AppMessage.annotateRoomNotFoundYet.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.annotateRoomNotFound.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.annotateFindingTheRoom.place, .annotationScreen)
        XCTAssertEqual(AppMessage.annotateFindingTheRoom.texts, [RoomFindingTexts.lookAround, RoomFindingTexts.lookAround(roomName: "Bedroom 2")])
        XCTAssertEqual(AppMessage.annotateRoomNotFoundYet.texts, [RoomFindingTexts.notFoundYet, RoomFindingTexts.sensorNotFoundYet])
        XCTAssertEqual(AppMessage.annotateRoomNotFound.texts, [RoomFindingTexts.notFound, RoomFindingTexts.sensorNotFound])
        let words = ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}", "warning", "error", "!"]
        let texts = [RoomFindingTexts.lookAround, RoomFindingTexts.notFoundYet, RoomFindingTexts.notFound]
            + RoomFindingButton.allCases.map(\.title)
        for text in texts {
            for word in words {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
    }
}
