import XCTest
import simd
@testable import IndoorAirMapperCore

final class StreamlineGeneratorTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func streamlines(geometry: RoomGeometry?, hvac: [HVACAnnotation]) -> [AirflowStreamline] {
        // One pathway per supply throw, the Less detail level, so each case reads on its own.
        StreamlineGenerator.streamlines(input: AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: .less), includeStreamlines: true), estimator: estimator)
    }

    private func assertWellFormed(_ lines: [AirflowStreamline], file: StaticString = #filePath, line: UInt = #line) {
        for streamline in lines {
            XCTAssertLessThanOrEqual(streamline.points.count, 151, file: file, line: line)
            XCTAssertFalse(streamline.points.isEmpty, file: file, line: line)
            for (a, b) in zip(streamline.points, streamline.points.dropFirst()) {
                XCTAssertLessThanOrEqual(simd_distance(a.simd, b.simd), 0.11, file: file, line: line)
            }
        }
    }

    // MARK: Walls (spec §64, §105)

    func testStreamlinesDoNotCrossAFullHeightWall() throws {
        let room = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero()])
        var vents = try AirflowTestRooms.leftSupplyRightReturn()
        vents.append(try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 1.5), pattern: .fourWay))
        let result = streamlines(geometry: room, hvac: vents)

        XCTAssertFalse(result.isEmpty)
        for streamline in result {
            for (a, b) in zip(streamline.points, streamline.points.dropFirst()) {
                XCTAssertFalse((a.x < 0 && b.x > 0) || (a.x > 0 && b.x < 0), "segment \(a) -> \(b) crosses the wall")
            }
            XCTAssertTrue(streamline.points.allSatisfy { $0.x <= 0 })
        }
        // The partition stops them: a pathway either ends there, or, past its supply's throw, drifts along it.
        XCTAssertTrue(result.contains { $0.termination == .hitWall || ($0.points.last.map { abs($0.x) < 0.05 } ?? false) })
        assertWellFormed(result)
    }

    func testStreamlineThroughAnOpeningLeavesTheRoom() throws {
        let opening = try AirflowTestRooms.verticalSurface(.opening, center: SIMD3(0, 2.5, 0), width: 1, height: 1, yaw: .pi / 2)
        let room = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero(), opening])
        let result = streamlines(geometry: room, hvac: try AirflowTestRooms.leftSupplyRightReturn())

        let streamline = try XCTUnwrap(result.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(streamline.termination, .leftRoom)
        XCTAssertNotEqual(streamline.termination, .hitWall)
        assertWellFormed(result)
    }

    func testOpenDoorLetsAirOutAndClosedDoorDoesNot() throws {
        for (isOpen, expected) in [(true, StreamlineTermination.leftRoom), (false, .hitWall)] {
            let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(0, 2.5, 0), width: 1, height: 1, yaw: .pi / 2, doorIsOpen: isOpen)
            let room = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero(), door])
            let result = streamlines(geometry: room, hvac: try AirflowTestRooms.leftSupplyRightReturn())
            XCTAssertEqual(result.map(\.termination), [expected], "door open: \(isOpen)")
        }
    }

    func testStreamlineStopsAtALargeObstacle() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 2, 0), size: SIMD3(0.6, 2.0, 1.2))
        let room = try AirflowTestRooms.standardRoom(objects: [cabinet])
        let result = streamlines(geometry: room, hvac: try AirflowTestRooms.leftSupplyRightReturn())

        // The air stream meets the cabinet and spreads around it; since task 34b the drift carries the air on to
        // the return. It never passes through the cabinet.
        let streamline = try XCTUnwrap(result.first)
        let obstacle = try XCTUnwrap(AirflowObstacle(cabinet))
        XCTAssertFalse(streamline.points.contains { obstacle.contains($0.simd) })
        XCTAssertTrue(streamline.points.contains { abs($0.x + 0.3) < 0.01 }, "the pathway meets the cabinet's face")
        XCTAssertEqual(streamline.termination, .reachedSink)
    }

    // MARK: Sinks (spec §63)

    func testStreamlineFromSupplyTwoMetersFromReturnReachesIt() throws {
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-1, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(1, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        let result = streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: vents)

        XCTAssertEqual(result.count, 1)
        let streamline = try XCTUnwrap(result.first)
        XCTAssertEqual(streamline.termination, .reachedSink)
        XCTAssertEqual(streamline.sourceHVACID, vents[0].id)
        let last = try XCTUnwrap(streamline.points.last)
        XCTAssertLessThanOrEqual(simd_distance(last.simd, vents[1].transform.position), AirflowConstants.sinkClampDistanceMeters)
        assertWellFormed(result)
    }

    // MARK: Supplies only and bounds

    func testSuppliesOnlyStayInsideTheRoomAndEndWithoutASink() throws {
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-2, 3, 1), pattern: .downward),
            try AirflowTestRooms.vent(.supply, at: SIMD3(2, 3, -1), pattern: .fourWay),
            try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0)),
        ]
        let result = streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: vents)

        XCTAssertEqual(result.count, 6)
        let allowed: Set<StreamlineTermination> = [.maximumLength, .hitWall, .stagnated]
        for streamline in result {
            XCTAssertTrue(allowed.contains(streamline.termination), "\(streamline.termination)")
            for point in streamline.points {
                XCTAssertTrue(point.x >= -4.001 && point.x <= 4.001 && point.y >= -0.001 && point.y <= 3.001 && point.z >= -3.001 && point.z <= 3.001, "\(point) is outside the room")
            }
        }
        assertWellFormed(result)
    }

    func testSeedStartsOffsetAlongTheSupplyArrow() throws {
        // At Less the one pathway is the best of the vent's bundle, so it starts at one of the bundle's seeds.
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-2, 3, 1), pattern: .downward)
        let first = try XCTUnwrap(streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: [supply]).first?.points.first).simd
        let starts = AirflowPathwaySeeds.supplySeeds(for: supply).map { $0.facePoint + $0.direction * AirflowConstants.streamlineSeedOffsetMeters }
        XCTAssertTrue(starts.contains { simd_distance($0, first) < 1e-5 })
    }

    func testSupplyAimedOutOfTheRoomGivesNoStreamline() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: .linear, direction: SIMD3(-1, 0, 0))
        XCTAssertTrue(streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: [supply]).isEmpty)
    }

    func testNoGeometryOrNoSurfacesGivesNoStreamlines() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        XCTAssertTrue(streamlines(geometry: nil, hvac: vents).isEmpty)
        XCTAssertTrue(streamlines(geometry: RoomGeometry(source: .fixture, capturedAt: AirflowTestRooms.date), hvac: vents).isEmpty)
    }

    func testClassroomStreamlinesAreWellFormed() throws {
        var input = try AirflowTestRooms.classroomInput()
        input.settings.detail = .less
        let result = StreamlineGenerator.streamlines(input: input, estimator: estimator)
        XCTAssertEqual(result.count, 5)
        assertWellFormed(result)
    }
}
