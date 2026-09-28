import XCTest
import simd
@testable import IndoorAirMapperCore

/// Spec §64 allows a pathway to be redirected where it meets a surface. Without that, every ceiling supply
/// draws a short line that ends on the floor, which says nothing about where the air goes next.
final class StreamlineSurfaceRedirectTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func streamlines(geometry: RoomGeometry, hvac: [HVACAnnotation]) -> [AirflowStreamline] {
        // One pathway per supply throw, the Less detail level, so each case reads on its own.
        StreamlineGenerator.streamlines(input: AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: .less), includeStreamlines: true), estimator: estimator)
    }

    private func assertWellFormed(_ streamline: AirflowStreamline, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(streamline.points.count, 151, file: file, line: line)
        XCTAssertFalse(streamline.points.isEmpty, file: file, line: line)
        for (a, b) in zip(streamline.points, streamline.points.dropFirst()) {
            let spacing = simd_distance(a.simd, b.simd)
            XCTAssertLessThanOrEqual(spacing, 0.11, file: file, line: line)
            XCTAssertGreaterThan(spacing, 0, file: file, line: line)
        }
    }

    // MARK: What the room reports about a blocked segment

    func testBlockedSegmentReportsTheNormalOfTheFloor() throws {
        let space = try XCTUnwrap(AirflowSpace(geometry: try AirflowTestRooms.standardRoom()))
        guard case .blocked(let stop, let normal) = space.trace(from: SIMD3(0, 0.05, 0), to: SIMD3(0.05, -0.05, 0)) else {
            return XCTFail("a segment through the floor must be blocked")
        }
        XCTAssertEqual(simd_distance(normal, SIMD3(0, 1, 0)), 0, accuracy: 1e-4)
        XCTAssertEqual(stop.y, AirflowConstants.wallStandoffMeters, accuracy: 1e-4)
    }

    func testBlockedSegmentNormalFacesTheSideTheSegmentCameFrom() throws {
        let room = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero()])
        let space = try XCTUnwrap(AirflowSpace(geometry: room))
        for (start, end, expected) in [
            (SIMD3<Float>(-0.05, 1, 0), SIMD3<Float>(0.05, 1, 0), SIMD3<Float>(-1, 0, 0)),
            (SIMD3<Float>(0.05, 1, 0), SIMD3<Float>(-0.05, 1, 0), SIMD3<Float>(1, 0, 0)),
        ] {
            guard case .blocked(_, let normal) = space.trace(from: start, to: end) else {
                return XCTFail("a segment through the partition must be blocked")
            }
            XCTAssertEqual(simd_distance(normal, expected), 0, accuracy: 1e-4)
        }
    }

    func testBlockedSegmentReportsTheFaceOfAnObstacleAndTheTopOfTheRoom() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        let space = try XCTUnwrap(AirflowSpace(geometry: try AirflowTestRooms.standardRoom(objects: [table])))

        guard case .blocked(let onTable, let tableNormal) = space.trace(from: SIMD3(0, 0.80, 0), to: SIMD3(0.02, 0.70, 0)) else {
            return XCTFail("a segment into the table top must be blocked")
        }
        XCTAssertEqual(simd_distance(tableNormal, SIMD3(0, 1, 0)), 0, accuracy: 1e-4)
        XCTAssertEqual(onTable.y, 0.75 + AirflowConstants.wallStandoffMeters, accuracy: 1e-4)

        // RoomPlan reports no ceiling surface, so the top of the room bounds stands in for it.
        guard case .blocked(_, let ceilingNormal) = space.trace(from: SIMD3(2, 2.95, 0), to: SIMD3(2.02, 3.05, 0)) else {
            return XCTFail("a segment through the top of the room must be blocked")
        }
        XCTAssertEqual(simd_distance(ceilingNormal, SIMD3(0, -1, 0)), 0, accuracy: 1e-4)
    }

    // MARK: Pathways

    func testCeilingSupplyTurnsAlongTheFloorAndReachesTheCeilingReturn() throws {
        // 6 m apart: near the supply its throw outweighs the far return, so the air reaches the floor first.
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 0), pattern: .downward),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(3, 3, 0), surfaceNormal: SIMD3(0, -1, 0)),
        ]
        let result = streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: vents)

        XCTAssertEqual(result.count, 1)
        let streamline = try XCTUnwrap(result.first)
        XCTAssertEqual(streamline.termination, .reachedSink)
        XCTAssertTrue(streamline.points.allSatisfy { $0.y >= 0 }, "a pathway must stay above the floor")
        // The pathway really did run along the floor instead of curving to the return in mid air.
        XCTAssertGreaterThanOrEqual(streamline.points.filter { $0.y < 0.01 }.count, 3)
        assertWellFormed(streamline)
    }

    func testPathwayAlongTheFloorStopsInTheCornerItCannotLeave() throws {
        // One supply with one throw: the field points the same way everywhere, down and toward +X.
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .linear, direction: SIMD3(1, -1, 0))
        let result = streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: [supply])

        let streamline = try XCTUnwrap(result.first)
        XCTAssertEqual(streamline.termination, .hitWall)
        let last = try XCTUnwrap(streamline.points.last)
        XCTAssertEqual(last.x, 4, accuracy: 0.01)
        XCTAssertEqual(last.y, 0, accuracy: 0.01)
        XCTAssertTrue(streamline.points.allSatisfy { $0.x <= 4 && $0.y >= 0 })
        assertWellFormed(streamline)
    }

    func testPathwayMeetingASurfaceHeadOnStillEndsThere() throws {
        // Straight down onto the floor with nothing pulling sideways: no direction along the floor is better than
        // another. The bundle's center pathway leaves straight down.
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        let result = StreamlineGenerator.streamlines(input: AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: [supply], settings: AirflowSettings(detail: .normal), includeStreamlines: true), estimator: estimator)

        let streamline = try XCTUnwrap(result.first { abs($0.points[0].x) < 1e-4 && abs($0.points[0].z) < 1e-4 })
        XCTAssertEqual(streamline.termination, .hitWall)
        let last = try XCTUnwrap(streamline.points.last)
        XCTAssertEqual(last.x, 0, accuracy: 1e-3)
        XCTAssertEqual(last.y, 0, accuracy: 0.01)
    }

    func testPathwayRunsOverATableAndNeverEntersIt() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(1.5, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .linear, direction: SIMD3(1, -2, 0))
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(objects: [table]), hvac: [supply], settings: AirflowSettings(detail: .normal), includeStreamlines: true)
        let result = StreamlineGenerator.streamlines(input: input, estimator: estimator)

        // A table is a top on legs: air may pass under it, never through the top.
        let top = try XCTUnwrap(AirflowObstacle(table))
        for streamline in result {
            XCTAssertFalse(streamline.points.contains { top.contains($0.simd) }, "a pathway went through the table top")
            assertWellFormed(streamline)
        }
        // A pathway lands on the table top, runs off its far edge, and carries on to the wall.
        XCTAssertTrue(result.contains { line in
            line.points.contains { abs($0.y - 0.75) < 0.01 && abs($0.x - 1.5) < 0.8 } && (line.points.last?.x ?? 0) > 2.3
        })
    }

    func testRedirectedPathwaysNeverCrossAWall() throws {
        let room = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero()])
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 0), pattern: .linear, direction: SIMD3(1, -1, 0.3)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(3, 3, 0), surfaceNormal: SIMD3(0, -1, 0)),
        ]
        let result = streamlines(geometry: room, hvac: vents)

        let streamline = try XCTUnwrap(result.first)
        XCTAssertTrue(streamline.points.allSatisfy { $0.x <= 0 }, "the return is behind the partition and must stay out of reach")
        XCTAssertNotEqual(streamline.termination, .reachedSink)
        assertWellFormed(streamline)
    }

    func testPathwayThatWouldRunBackAndForthOnASurfaceEnds() throws {
        // Two supplies blowing at each other along the floor meet in the middle, where neither wins.
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-2, 3, 0), pattern: .linear, direction: SIMD3(1, -1, 0)),
            try AirflowTestRooms.vent(.supply, at: SIMD3(2, 3, 0), pattern: .linear, direction: SIMD3(-1, -1, 0)),
        ]
        let result = streamlines(geometry: try AirflowTestRooms.standardRoom(), hvac: vents)

        XCTAssertEqual(result.count, 2)
        for streamline in result {
            XCTAssertNotEqual(streamline.termination, .maximumLength, "a pathway must not shuttle on the floor until it runs out of length")
            assertWellFormed(streamline)
        }
    }
}
