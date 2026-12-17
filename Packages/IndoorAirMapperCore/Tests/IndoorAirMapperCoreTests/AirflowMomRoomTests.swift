import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 68 (review C, finding 7 and Q6): the airflow picture of room F makes sense. A chair between a floor
/// register and half the room no longer marks that half "Not estimated here", and the register at the foot of a
/// wall throws its air up and then into the room instead of as a flat sheet up the wall.
final class AirflowMomRoomTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func mom(objects: Bool = true) throws -> AirflowInput {
        var input = try AirflowMomRoom.input()
        if !objects { input.geometry?.objects = [] }
        return input
    }

    // MARK: Furniture does not block air

    func testTheChairNoLongerMarksTheHalfOfTheRoomWhereTheReturnIs() throws {
        let marks = try XCTUnwrap(try estimator.estimate(try mom()).notEstimatedMarks)
        // Review C: 18 marks over x -3.45...0.30, z -1.02...0.48, behind the chair seen from the register.
        XCTAssertFalse(marks.contains { $0.x < 0.5 && $0.z > -1.1 }, "\(marks.map(\.simd))")
    }

    func testFurnitureNeverAddsAMarkInMom() throws {
        let withFurniture = try XCTUnwrap(try estimator.estimate(try mom()).notEstimatedMarks)
        let without = try XCTUnwrap(try estimator.estimate(try mom(objects: false)).notEstimatedMarks)
        for mark in withFurniture {
            XCTAssertTrue(without.contains(mark), "\(mark.simd) is marked only because of furniture")
        }
    }

    func testAPlaceBehindTheChairSeenFromTheGrilleIsLessSureNotUnestimated() throws {
        let space = try XCTUnwrap(AirflowSpace(geometry: try AirflowMomRoom.geometry()))
        let grille = try AirflowMomRoom.supply().transform.position
        // At mid height across the chair from the register, where review C put a mark and "Room air: mixed".
        let behind = SIMD3<Float>(-0.45, AirflowMomRoom.floorY + 1.2, -1.05)
        XCTAssertTrue(space.isHiddenByClosedBody(behind, from: grille), "the chair is on the line")
        XCTAssertFalse(space.isBehindAWall(behind, from: grille))
        XCTAssertEqual(AirflowNotEstimated.confidence(at: behind, sources: [.init(grille: grille)], space: space), .lessSure)
    }

    func testFurnitureOnTheLineMakesAPlaceLessSureAndAWallStillHidesIt() throws {
        // A tall storage wall across most of the standard room, the only supply on one side of it.
        let storage = try AirflowTestRooms.object("storage", center: SIMD3(0, 1.2, 0), size: SIMD3(0.5, 2.4, 5.0))
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 1.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let furnished = try estimator.estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(objects: [storage]), hvac: [supply], settings: AirflowSettings(detail: .more), includeStreamlines: true))
        XCTAssertEqual(furnished.notEstimatedMarks, [], "furniture alone marks nothing")
        let lessSure = try XCTUnwrap(furnished.lessSurePoints)
        XCTAssertTrue(lessSure.contains { $0.x > 1 && abs($0.z) < 1.5 }, "right behind the storage the estimate is a step less sure")
        XCTAssertFalse(lessSure.contains { $0.x < -1 }, "in front of it nothing is in the way")

        // A full wall across the room hides the far side from the supply.
        let walled = try estimator.estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero()]), hvac: [supply], settings: AirflowSettings(detail: .more), includeStreamlines: true))
        let marks = try XCTUnwrap(walled.notEstimatedMarks)
        XCTAssertTrue(marks.contains { $0.x > 1 }, "behind the wall nothing is estimated")
        XCTAssertFalse(marks.contains { $0.x < -0.5 }, "in front of it the supply's air is estimated")
    }

    // MARK: A floor register at the foot of a wall

    func testTheRegisterOfMomIsAtTheFootOfAWallAndBlowsIntoTheRoom() throws {
        let space = try XCTUnwrap(AirflowSpace(geometry: try AirflowMomRoom.geometry()))
        let into = try XCTUnwrap(AirflowWallFootRegister.intoRoom(for: try AirflowMomRoom.supply(), space: space))
        XCTAssertEqual(into.y, 0, accuracy: 1e-6, "level")
        XCTAssertEqual(simd_length(into), 1, accuracy: 1e-5)
        XCTAssertLessThan(into.z, -0.5, "away from the wall z = -1.01, into the room")
        XCTAssertLessThan(into.x, -0.3, "and toward the room's middle, at lower x")
    }

    func testOnlyARisingRegisterNearAWallAndTheFloorCounts() throws {
        let space = try XCTUnwrap(AirflowSpace(geometry: try AirflowTestRooms.standardRoom()))
        let middle = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.05, 0), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0))
        XCTAssertNil(AirflowWallFootRegister.intoRoom(for: middle, space: space), "in the middle of the floor")
        let footOfWall = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.05, -2.9), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0))
        let into = try XCTUnwrap(AirflowWallFootRegister.intoRoom(for: footOfWall, space: space))
        XCTAssertGreaterThan(into.z, 0.99, "straight away from the wall z = -3, toward the middle")
        let high = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.4, -2.9), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0))
        XCTAssertNil(AirflowWallFootRegister.intoRoom(for: high, space: space), "0.4 m above the floor")
        let wallRegister = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.1, -2.99), pattern: .linear, surfaceNormal: SIMD3(0, 0, 1))
        XCTAssertNil(AirflowWallFootRegister.intoRoom(for: wallRegister, space: space), "a wall register already blows into the room")
        let returnGrille = try AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 0.05, -2.9), surfaceNormal: SIMD3(0, 1, 0))
        XCTAssertNil(AirflowWallFootRegister.intoRoom(for: returnGrille, space: space))
    }

    func testTheFanOfMomStartsUpwardAndBendsIntoTheRoom() throws {
        // Task 74: the lines are long now and go on along the ceiling; the bend over the first half meter is what
        // task 68 made, and it stays.
        let lines = StreamlineGenerator.streamlines(input: try mom(), estimator: estimator).filter { $0.sourceHVACID == AirflowMomRoom.supplyID }
        XCTAssertFalse(lines.isEmpty)
        for line in lines {
            let points = line.points.map(\.simd)
            let first = simd_normalize(points[1] - points[0])
            XCTAssertGreaterThan(first.y, 0.9, "it starts upward")
            // After the bend (0.5 m, six steps) it leans into the room and still rises.
            let bent = simd_normalize(points[7] - points[6])
            XCTAssertLessThan(bent.z, -0.4, "it leans into the room: \(bent)")
            XCTAssertGreaterThan(bent.y, 0.3, "still rising: \(bent)")
            XCTAssertTrue(points.contains { $0.z < -1.45 }, "it gets out into the room, off the wall at z = -1.01")
            XCTAssertFalse(points.prefix(15).contains { $0.y > AirflowMomRoom.floorY + 2.0 }, "it does not climb the wall straight to the ceiling")
        }
    }

    func testTheDirectionArrowsOfMomDoNotAllPointStraightUp() throws {
        let arrows = try XCTUnwrap(try estimator.estimate(try mom()).gridArrows)
        XCTAssertFalse(arrows.isEmpty)
        XCTAssertTrue(arrows.allSatisfy { $0.direction.y < 0.95 }, "\(arrows.map(\.direction.simd))")
    }
}
