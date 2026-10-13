import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 74: a supply's air is a long jet again. It keeps the fan's shape (the spread of a jet is physics, its
/// length is not), runs along the surfaces it meets, and fades with distance instead of stopping at a claimed
/// length. No line is led to a return: a return draws only from about one grille width (the literature check).
final class AirflowLongJetTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func sized(_ vent: HVACAnnotation, _ width: Double?, _ height: Double?) -> HVACAnnotation {
        var copy = vent
        copy.widthMeters = width
        copy.heightMeters = height
        return copy
    }

    private func lines(_ hvac: [HVACAnnotation], detail: AirflowDetail = .less, geometry: RoomGeometry? = nil) throws -> [AirflowStreamline] {
        StreamlineGenerator.streamlines(
            input: AirflowInput(geometry: try geometry ?? AirflowTestRooms.standardRoom(), hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true),
            estimator: estimator
        )
    }

    private func length(_ line: AirflowStreamline) -> Float {
        AirflowPathwaySelection.length(line)
    }

    /// A wall register in the middle of the west wall, facing into the room.
    private func wallRegister(width: Double = 0.6, height: Double = 0.6, at z: Float = 0) throws -> HVACAnnotation {
        sized(try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, z), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0)), width, height)
    }

    // MARK: How long a jet is drawn

    func testTheUpperThrowIsFifteenTimesTheLongerSideWithinThreeToTwelveMeters() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: .zero)
        XCTAssertEqual(AirflowConstants.throwLengthPerLongerSide, 15)
        XCTAssertEqual(AirflowConstants.throwLengthRangeMeters, 3.0...12.0)
        XCTAssertEqual(StreamlineGenerator.throwLengthMeters(of: sized(vent, 0.6, 0.6)), 9.0, accuracy: 1e-5)
        XCTAssertEqual(StreamlineGenerator.throwLengthMeters(of: sized(vent, 0.3, 0.1)), 4.5, accuracy: 1e-5)
        XCTAssertEqual(StreamlineGenerator.throwLengthMeters(of: sized(vent, 0.1, 0.05)), 3.0, accuracy: 1e-5, "never shorter than the minimum")
        XCTAssertEqual(StreamlineGenerator.throwLengthMeters(of: sized(vent, 1.26, 0.14)), 12.0, accuracy: 1e-5, "never longer than the maximum")
        XCTAssertEqual(StreamlineGenerator.throwLengthMeters(of: sized(vent, nil, nil)), 3.0, accuracy: 1e-5, "not measured: the shortest")
        XCTAssertEqual(StreamlineGenerator.maximumPointCount, 151, "15 m in 0.1 m steps")
    }

    func testAWallRegistersJetCrossesTheRoomToTheFarWall() throws {
        // 9 m by its size; the east wall is 8 m away. Level and head on, nothing says which way it spreads there.
        let line = try XCTUnwrap(try lines([try wallRegister()]).first)
        XCTAssertEqual(line.termination, .hitWall)
        XCTAssertEqual(try XCTUnwrap(line.points.last).x, 4, accuracy: 0.01)
        XCTAssertGreaterThan(length(line), 7.9)
        XCTAssertTrue(line.points.allSatisfy { abs($0.y - 1.5) < 0.01 }, "level all the way")
        XCTAssertEqual(line.throwLengthMeters, 9.0)
        XCTAssertNil(line.driftStartIndex, "no drift toward a return is drawn any more")
    }

    func testAJetSpentInFreeAirEndsThereAndCarriesItsLength() throws {
        // 0.2 by 0.2 m: 3 m long, well short of the far wall.
        let line = try XCTUnwrap(try lines([try wallRegister(width: 0.2, height: 0.2)]).first)
        XCTAssertEqual(line.termination, .throwSpent)
        XCTAssertEqual(length(line) + simd_distance(line.points[0].simd, SIMD3(-3.99, 1.5, 0)), 3.0, accuracy: 0.02)
        XCTAssertEqual(line.throwLengthMeters, 3.0)
    }

    // MARK: Surfaces

    func testACeilingDiffuserClingsToTheCeilingThenTurnsDownTheWall() throws {
        // 9 m by its size at the middle of the 8 by 6 m room: 4 m along the ceiling to the east and west walls,
        // 3 m along the north and south ones, then down the wall to the floor.
        let diffuser = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.99, 0), pattern: .fourWay)
        let fan = try lines([diffuser])
        XCTAssertEqual(fan.count, 4)
        for line in fan {
            let points = line.points.map(\.simd)
            let first = simd_normalize(points[1] - points[0])
            XCTAssertLessThan(abs(first.y), 0.01, "it leaves level, pressed to the ceiling")
            XCTAssertTrue(points.prefix(25).allSatisfy { $0.y > 2.9 }, "along the ceiling for the first meters")
            let last = try XCTUnwrap(points.last)
            XCTAssertEqual(last.y, 0, accuracy: 0.02, "down the wall to the floor: \(last)")
            XCTAssertTrue(abs(abs(last.x) - 4) < 0.02 || abs(abs(last.z) - 3) < 0.02, "on a wall: \(last)")
            XCTAssertEqual(line.termination, .hitWall)
            XCTAssertEqual(line.throwLengthMeters, 9.0)
        }
    }

    func testASmallCeilingDiffuserStillReachesTheWallAlongTheCeiling() throws {
        // 3 m by its size, but the Coanda effect extends a ceiling jet's throw: it reaches the wall 4 m away and is spent there.
        let diffuser = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.99, 0), pattern: .fourWay), 0.2, 0.2)
        let east = try XCTUnwrap(try lines([diffuser]).first { ($0.points.last?.x ?? 0) > 3 })
        XCTAssertEqual(try XCTUnwrap(east.points.last).x, 4, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(east.points.last).y, 2.98, accuracy: 0.02, "still at the ceiling")
        XCTAssertEqual(east.termination, .throwSpent)
        XCTAssertEqual(try XCTUnwrap(east.throwLengthMeters), length(east), accuracy: 0.02, "it fades over the way it went")
    }

    func testAJetThatMeetsAWallAtAnAngleRunsAlongIt() throws {
        // Toward +x and +z at 45 degrees from the west wall: it meets the north wall (z = 3) and runs on along it.
        let vent = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, 0), pattern: .linear, direction: simd_normalize(SIMD3(1, 0, 1)), surfaceNormal: SIMD3(1, 0, 0)), 0.6, 0.6)
        let line = try XCTUnwrap(try lines([vent]).first)
        let onTheWall = line.points.filter { $0.z > 2.9 }
        XCTAssertGreaterThan(onTheWall.count, 10, "a stretch along the north wall")
        XCTAssertGreaterThan(try XCTUnwrap(onTheWall.last).x, try XCTUnwrap(onTheWall.first).x + 0.5, "moving along it toward +x")
    }

    func testARisingJetThatMeetsTheCeilingFollowsItAndTurnsDownTheFarWall() throws {
        // A floor register at the foot of the west wall (task 68): up, bent into the room, along the ceiling, down the east wall.
        // A long baseboard register, 1.0 by 0.3 m: 12 m, enough to come down the far wall.
        let register = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 0.05, 0), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0)), 1.0, 0.3)
        let line = try XCTUnwrap(try lines([register]).first)
        let points = line.points.map(\.simd)
        XCTAssertGreaterThan(simd_normalize(points[1] - points[0]).y, 0.9, "it starts upward")
        XCTAssertTrue(points.contains { $0.y > 2.9 && $0.x > -2 }, "it reaches the ceiling out in the room")
        XCTAssertTrue(points.contains { $0.x > 3.9 && $0.y < 2.5 }, "and comes down the east wall")
    }

    func testTwoJetsFacingEachOtherEndWhereTheyMeet() throws {
        let west = try wallRegister()
        let east = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(3.99, 1.5, 0), pattern: .linear, surfaceNormal: SIMD3(-1, 0, 0)), 0.6, 0.6)
        let fan = try lines([west, east])
        XCTAssertEqual(fan.count, 2)
        for line in fan {
            XCTAssertEqual(line.termination, .metAnotherJet)
            XCTAssertLessThan(abs(try XCTUnwrap(line.points.last).x), 0.6, "about the middle: \(line.points.last!)")
        }
    }

    func testFurnitureStillEndsTheJetAndNoLineGoesToAReturn() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 1, 0), size: SIMD3(0.6, 2.0, 1.2))
        let vents = [try wallRegister(), try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.99, 1.5, 0), surfaceNormal: SIMD3(-1, 0, 0))]
        let line = try XCTUnwrap(try lines(vents, geometry: try AirflowTestRooms.standardRoom(objects: [cabinet])).first)
        XCTAssertEqual(line.termination, .hitWall)
        XCTAssertEqual(try XCTUnwrap(line.points.last).x, -0.3, accuracy: 0.01, "at the cabinet's face")
        XCTAssertNotEqual(line.termination, .reachedSink)
    }

    func testEveryLineStaysBoundedInTheClassroom() throws {
        for detail in AirflowDetail.allCases {
            var input = try AirflowTestRooms.classroomInput()
            input.settings.detail = detail
            for line in StreamlineGenerator.streamlines(input: input, estimator: estimator) {
                XCTAssertLessThanOrEqual(line.points.count, StreamlineGenerator.maximumPointCount)
                XCTAssertNotNil(line.throwLengthMeters)
                XCTAssertNotEqual(line.termination, .reachedSink)
                XCTAssertNil(line.driftStartIndex)
            }
        }
    }

    // MARK: The file and the words

    func testTheNewPictureHasItsOwnMethodNameAndVersion() throws {
        XCTAssertEqual(AirflowProvenance.jetAndDrawMethod, "qualitativeJetAndDraw")
        XCTAssertEqual(AirflowProvenance().method, "qualitativeJetAndDraw")
        XCTAssertEqual(AirflowDocument.currentSchemaVersion, 4)
        let estimate = try estimator.estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
        XCTAssertTrue(estimate.isJetAndDraw)
        XCTAssertFalse(estimate.isFanAndDraw)
        XCTAssertTrue(estimate.fadesWithDistance)
        var document = AirflowDocument(schemaVersion: 3, roomID: UUID())
        document.estimate = estimate
        XCTAssertEqual(document.schemaVersion, 4, "a new estimate raises an older file")
    }

    func testOlderPicturesAreWorkedOutAgainWhenTheRoomOpens() {
        for version in 1...3 {
            XCTAssertTrue(ReviewAirflowPolicy.recomputesWhenOpened(AirflowDocument(schemaVersion: version, roomID: UUID())), "version \(version)")
        }
    }

    func testANewTerminationAndTheLengthDecodeAndOldLinesWithoutThemStillDo() throws {
        let new = #"{"sourceHVACID": "7F9619FF-8B86-D011-B42D-00C04FC964FF", "points": [], "termination": "metAnotherJet", "kind": "supplyDischarge", "throwLengthMeters": 9}"#
        let line = try JSONCoding.decoder().decode(AirflowStreamline.self, from: Data(new.utf8))
        XCTAssertEqual(line.termination, .metAnotherJet)
        XCTAssertEqual(line.throwLengthMeters, 9)
        let old = #"{"sourceHVACID": "7F9619FF-8B86-D011-B42D-00C04FC964FF", "points": [], "termination": "throwSpent"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowStreamline.self, from: Data(old.utf8)).throwLengthMeters)
    }

    func testTheLegendDescribesAFadingJetTheRingAndTheMixedRoom() {
        XCTAssertEqual(ReviewAirflowText.airStreamLegend, "Air from a supply: strong near the vent, fading as it goes. The app does not know how far it carries.")
        XCTAssertEqual(ReviewAirflowText.returnDrawLegend, "Dotted ring: a return or exhaust draws air only from about this close.")
        XCTAssertEqual(ReviewAirflowText.roomAirMixedLegend, "Room air: mixed. Where no line passes, the app does not know which way the air goes.")
        for text in [ReviewAirflowText.airStreamLegend, ReviewAirflowText.returnDrawLegend, ReviewAirflowText.roomAirMixedLegend] {
            XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), text)
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }

    // MARK: How a line is drawn

    func testTheLineFadesAndThinsOverItsUpperThrow() {
        XCTAssertEqual(AirflowFanDrawing.widthShare(atShare: 0), 1, accuracy: 1e-6)
        XCTAssertEqual(AirflowFanDrawing.widthShare(atShare: 1), AirflowFanDrawing.endWidthShare, accuracy: 1e-6)
        XCTAssertLessThan(AirflowFanDrawing.endWidthShare, 0.7)
        XCTAssertGreaterThanOrEqual(AirflowFanDrawing.fadeSteps, 5, "a long line fades in enough steps to read as a fade")
        // A line stopped early by a wall is drawn as far along its fade as it got, not faded to its end.
        XCTAssertEqual(AirflowFanDrawing.share(atMeters: 3, throwLength: 9), 1.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(AirflowFanDrawing.share(atMeters: 12, throwLength: 9), 1, accuracy: 1e-6)
    }

    func testArrowHeadsSitAlongTheWholeLineButNeverAtItsEnd() {
        for length: Float in [0.3, 1.0, 4.0, 9.0] {
            let heads = AirflowFanDrawing.arrowHeadDistances(lineLength: length)
            XCTAssertFalse(heads.isEmpty, "\(length)")
            XCTAssertTrue(heads.allSatisfy { $0 > 0 && $0 <= length * 0.9 + 1e-5 }, "\(length): \(heads)")
        }
        XCTAssertEqual(AirflowFanDrawing.arrowHeadDistances(lineLength: 9.0).count, 8, "every meter from 0.25 m, within the first nine tenths")
    }
}
