import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 110: lining the room up by two corners the person taps, in made-up rooms. The session was
/// started afresh without the map, so its numbers are turned and shifted against the scan's by any
/// amount.
final class CornerLineUpTests: XCTestCase {
    private let turned: Float = 70
    private let shift = SIMD3<Float>(2.0, 0.3, -1.0)

    /// A 5 by 3.5 m room with a cabinet against one wall, so that it doesn't fit itself turned round.
    private func furnishedRoom() -> RoomGeometry {
        MadeUpRooms.rectangle(objects: [MadeUpRooms.cabinet(at: SIMD2(1.2, 0.3))])
    }

    private func session(_ point: SIMD3<Float>) -> SIMD3<Float> {
        MadeUpRooms.inTheSession(point, turnedDegrees: turned, shift: shift)
    }

    private func lineUp(_ room: RoomGeometry, tapping first: SIMD3<Float>, _ second: SIMD3<Float>, floor: Float? = nil,
                        samples: [ScanAlignmentSample]? = nil) -> CornerLineUp.Outcome {
        let live = samples ?? MadeUpRooms.inTheSession(MadeUpRooms.samples(of: room), turnedDegrees: turned, shift: shift)
        return CornerLineUp.lineUp(
            taps: (session(first), session(second)), floorHeight: floor ?? shift.y, geometry: room, scan: nil, liveSamples: live
        )
    }

    private func linedUp(_ outcome: CornerLineUp.Outcome, file: StaticString = #filePath, line: UInt = #line) throws -> FrameCorrection {
        guard case .linedUp(let correction, _, _, _, _) = outcome else {
            XCTFail("expected the room lined up, got \(outcome)", file: file, line: line)
            throw XCTSkip("not lined up")
        }
        return correction
    }

    func testTheCornersOfARoomAreFound() {
        let corners = RoomCorners.floorCorners(of: MadeUpRooms.rectangle())
        XCTAssertEqual(corners.count, 4)
        for expected in [SIMD3<Float>(0, 0, 0), SIMD3(5, 0, 0), SIMD3(5, 0, 3.5), SIMD3(0, 0, 3.5)] {
            XCTAssertTrue(corners.contains { simd_distance($0.position, expected) < 0.01 }, "\(expected)")
        }
    }

    func testTwoCornersLineTheRoomUp() throws {
        let room = furnishedRoom()
        let correction = try linedUp(lineUp(room, tapping: SIMD3(0, 0, 0), SIMD3(5, 0, 0)))
        // Every point of the room seen in the session goes back to where the scan has it.
        for point in [SIMD3<Float>(0, 0, 0), SIMD3(5, 0, 3.5), SIMD3(2.5, 1.2, 1.7)] {
            XCTAssertLessThan(simd_distance(MadeUpRooms.apply(correction, to: session(point)), point), 0.02, "\(point)")
        }
    }

    func testCornersTappedInTheOtherOrderLineItUpTheSameWay() throws {
        let room = furnishedRoom()
        let correction = try linedUp(lineUp(room, tapping: SIMD3(5, 0, 0), SIMD3(0, 0, 0)))
        XCTAssertLessThan(simd_distance(MadeUpRooms.apply(correction, to: session(SIMD3(2.5, 1, 1.7))), SIMD3(2.5, 1, 1.7)), 0.02)
    }

    func testTheOtherPairOfTheSameLengthIsNotTaken() throws {
        // The two long walls are both 5 m; the cabinet stands against one of them.
        let room = furnishedRoom()
        let correction = try linedUp(lineUp(room, tapping: SIMD3(0, 0, 3.5), SIMD3(5, 0, 3.5)))
        XCTAssertLessThan(simd_distance(MadeUpRooms.apply(correction, to: session(SIMD3(1.2, 0.9, 0.3))), SIMD3(1.2, 0.9, 0.3)), 0.02)
    }

    func testAMirroredRoomIsNotLinedUpWrongly() throws {
        // An L-shaped room with arms of 5 and 4 m has no mirror symmetry, so a turn and a shift can't
        // make its mirror image: the taps on its real corners line it up, and the samples of its
        // mirror image never fit it.
        let points: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(0, 5), SIMD2(2, 5), SIMD2(2, 2), SIMD2(4, 2), SIMD2(4, 0)].reversed()
        let room = MadeUpRooms.room(points, floorCenter: SIMD2(2, 2.5), floorSize: SIMD2(4, 5))
        let correction = try linedUp(lineUp(room, tapping: SIMD3(0, 0, 5), SIMD3(4, 0, 0)))
        XCTAssertLessThan(simd_distance(MadeUpRooms.apply(correction, to: session(SIMD3(1, 1, 3))), SIMD3(1, 1, 3)), 0.02)

        let mirrored = MadeUpRooms.room(points.map { SIMD2(4 - $0.x, $0.y) }.reversed(), floorCenter: SIMD2(2, 2.5), floorSize: SIMD2(4, 5))
        let mirrorSamples = MadeUpRooms.inTheSession(MadeUpRooms.samples(of: mirrored), turnedDegrees: turned, shift: shift)
        let outcome = lineUp(room, tapping: SIMD3(4, 0, 5), SIMD3(0, 0, 0), samples: mirrorSamples)
        if case .linedUp(_, _, _, let share, _) = outcome {
            XCTAssertLessThan(share, 0.9, "the mirror image never fits every wall")
        }
    }

    func testTapsWhoseDistanceFitsNoTwoCornersAreRefused() {
        // 2.2 m apart; the room's corners are 3.5, 5 and 6.1 m apart.
        let outcome = lineUp(furnishedRoom(), tapping: SIMD3(0, 0, 0), SIMD3(2.2, 0, 0))
        XCTAssertEqual(outcome, .refused(.noCornersFit))
    }

    func testTheDistanceToleranceIsSensible() {
        // 12 cm off still fits a 5 m wall (10 cm and 2 percent), 25 cm off does not.
        let room = furnishedRoom()
        if case .refused(let refusal) = lineUp(room, tapping: SIMD3(0, 0, 0), SIMD3(4.88, 0, 0)) {
            XCTAssertNotEqual(refusal, .noCornersFit)
        }
        XCTAssertEqual(lineUp(room, tapping: SIMD3(0, 0, 0), SIMD3(4.75, 0, 0)), .refused(.noCornersFit))
    }

    func testTapsTooCloseTogetherAreRefused() {
        XCTAssertEqual(lineUp(furnishedRoom(), tapping: SIMD3(0, 0, 0), SIMD3(0.6, 0, 0)), .refused(.tapsTooClose))
    }

    func testAnEmptyRectangularRoomCannotTellItsHalfTurnApart() {
        // Nothing breaks the symmetry: the app says so instead of picking one.
        XCTAssertEqual(lineUp(MadeUpRooms.rectangle(), tapping: SIMD3(0, 0, 0), SIMD3(5, 0, 0)), .refused(.cannotTell))
    }

    func testWithoutAFloorReadingNothingIsLinedUp() {
        let room = furnishedRoom()
        let live = MadeUpRooms.inTheSession(MadeUpRooms.samples(of: room), turnedDegrees: turned, shift: shift)
        let outcome = CornerLineUp.lineUp(
            taps: (session(SIMD3(0, 0, 0)), session(SIMD3(5, 0, 0))), floorHeight: nil, geometry: room, scan: nil, liveSamples: live
        )
        XCTAssertEqual(outcome, .refused(.noFloorReading))
    }

    func testTooLittleSeenIsRefused() {
        XCTAssertEqual(lineUp(furnishedRoom(), tapping: SIMD3(0, 0, 0), SIMD3(5, 0, 0), samples: []), .refused(.tooLittleSeen))
    }

    func testTheHeightComesFromTheLiveFloorAndTheFloorOfTheScan() throws {
        let room = furnishedRoom()
        let scan = ScanAlignmentResult(
            sampleCount: 300, agreeingCount: 280, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned,
            floorSampleCount: 120, floorOffsetMeters: 0.03, floorWasJudged: true, floorFoundMeters: 0.03
        )
        let live = MadeUpRooms.inTheSession(MadeUpRooms.samples(of: room), turnedDegrees: turned, shift: shift)
        let outcome = CornerLineUp.lineUp(
            taps: (session(SIMD3(0, 0, 0)), session(SIMD3(5, 0, 0))), floorHeight: shift.y + 0.03, geometry: room, scan: scan, liveSamples: live
        )
        let correction = try linedUp(outcome)
        // The live floor reads 3 cm high, where the scan's check found it too: that is where it stays.
        XCTAssertEqual(MadeUpRooms.apply(correction, to: session(SIMD3(2, 0.03, 2))).y, 0.03, accuracy: 0.005)
    }

    func testARoomWithoutCornersCannotBeLinedUp() {
        let room = RoomGeometry(source: .roomPlan, surfaces: [MadeUpRooms.wall(SIMD2(0, 0), SIMD2(4, 0)), MadeUpRooms.floor(center: .zero, width: 4, length: 4)], capturedAt: MadeUpRooms.now)
        XCTAssertEqual(lineUp(room, tapping: SIMD3(0, 0, 0), SIMD3(4, 0, 0)), .refused(.roomHasTooFewCorners))
    }

    // MARK: - The texts

    func testTheTextsAreCalmAndUseNoneOfTheWordsThatNeverAppear() {
        let forbidden = ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}", "!", "please"]
        for text in CornerLineUpTexts.every {
            for word in forbidden {
                XCTAssertFalse(text.lowercased().contains(word), "\(text) has \(word)")
            }
        }
        XCTAssertEqual(AppMessage.annotateCornerOffer.kind, .information)
        XCTAssertEqual(AppMessage.annotateCornersAgain.kind, .shouldKnow)
        XCTAssertEqual(CornerLineUpTexts.kind(of: .cannotTell), .shouldKnow)
        XCTAssertEqual(CornerLineUpTexts.offerButton, "Line Up by Corners")
    }

    func testTheOfferComesAbout15SecondsIntoAComeBack() {
        XCTAssertFalse(CornerLineUpTexts.isOffered(secondsSinceStart: 14.9, roomFound: false, mapIsBeingRead: false))
        XCTAssertTrue(CornerLineUpTexts.isOffered(secondsSinceStart: 15, roomFound: false, mapIsBeingRead: false))
        XCTAssertFalse(CornerLineUpTexts.isOffered(secondsSinceStart: 40, roomFound: true, mapIsBeingRead: false))
    }
}

extension CornerLineUpTests {
    func testLiningUpStartsTheCameraAfreshWithoutTheMap() {
        let plan = SessionConfigurationRules.plan(for: .lineUpByCorners)
        XCTAssertEqual(plan.worldMap, SessionWorldMapUse.none)
        XCTAssertTrue(plan.resetsTracking)
        XCTAssertTrue(plan.removesExistingAnchors)
        XCTAssertFalse(plan.continuesTheRunningConfiguration)
        XCTAssertFalse(SessionConfigurationRules.carriesWorldMap(.lineUpByCorners, runningConfigurationHasMap: true))
    }
}

extension CornerLineUpTests {
    func testWhatTheScreenShowsAtEachStep() {
        XCTAssertFalse(CornerLineUpPhase.gettingReady.takesATap)
        XCTAssertTrue(CornerLineUpPhase.firstCorner.takesATap)
        XCTAssertTrue(CornerLineUpPhase.refused(.noCornersFit).takesATap)
        XCTAssertFalse(CornerLineUpPhase.refused(.roomHasTooFewCorners).takesATap)
        XCTAssertFalse(CornerLineUpPhase.liningUp.takesATap)
        XCTAssertEqual(CornerLineUpPhase.checkFailed.buttons, [.tapCornersAgain, .findTheRoom])
        XCTAssertEqual(CornerLineUpPhase.secondCorner.buttons, [.findTheRoom])
        XCTAssertEqual(CornerLineUpPhase.checkFailed.kind, .shouldKnow)
        XCTAssertEqual(CornerLineUpPhase.firstCorner.kind, .information)
        XCTAssertEqual(CornerLineUpButton.tapCornersAgain.title, "Tap Corners Again")
        XCTAssertEqual(CornerLineUpButton.findTheRoom.title, "Find the Room")
    }
}
