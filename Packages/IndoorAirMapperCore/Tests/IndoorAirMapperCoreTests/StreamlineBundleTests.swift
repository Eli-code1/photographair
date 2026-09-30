import XCTest
import simd
@testable import IndoorAirMapperCore

/// Bundles of traced pathways per supply at the Normal and More detail levels.
final class StreamlineBundleTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func input(_ geometry: RoomGeometry?, _ hvac: [HVACAnnotation], detail: AirflowDetail) -> AirflowInput {
        AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true)
    }

    private func assertInsideStandardRoom(_ lines: [AirflowStreamline], file: StaticString = #filePath, line: UInt = #line) {
        for streamline in lines {
            XCTAssertLessThanOrEqual(streamline.points.count, 151, file: file, line: line)
            for point in streamline.points {
                XCTAssertTrue(point.x >= -4.001 && point.x <= 4.001 && point.y >= -0.001 && point.y <= 3.001 && point.z >= -3.001 && point.z <= 3.001, "\(point) is outside the room", file: file, line: line)
            }
            for (a, b) in zip(streamline.points, streamline.points.dropFirst()) {
                XCTAssertLessThanOrEqual(simd_distance(a.simd, b.simd), 0.11, file: file, line: line)
            }
        }
    }

    func testDefaultDetailIsNormal() {
        XCTAssertEqual(AirflowSettings().detail, .normal)
    }

    func testNormalDrawsABundlePerSupplyAndLessDrawsOne() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-2, 3, 1), pattern: .downward)
        let room = try AirflowTestRooms.standardRoom()
        let less = StreamlineGenerator.streamlines(input: input(room, [supply], detail: .less), estimator: estimator)
        let normal = StreamlineGenerator.streamlines(input: input(room, [supply], detail: .normal), estimator: estimator)

        // Task 50: a downward diffuser in a ceiling throws to four sides; Less draws one line per throw.
        XCTAssertEqual(less.count, AirflowVents.dischargeDirections(for: supply).count)
        XCTAssertEqual(normal.count, AirflowPathwaySeeds.supplySeeds(for: supply).count)
        XCTAssertTrue(normal.allSatisfy { $0.sourceHVACID == supply.id })
        assertInsideStandardRoom(normal)
    }

    func testBundleStartsInsideTheRoomNearItsFaceSeeds() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-2, 3, 1), pattern: .downward)
        let lines = StreamlineGenerator.streamlines(input: input(try AirflowTestRooms.standardRoom(), [supply], detail: .normal), estimator: estimator)
        let seeds = AirflowPathwaySeeds.supplySeeds(for: supply)
        XCTAssertEqual(lines.count, seeds.count)
        // Task 50: a fan line starts on the face, a hair into the room.
        let starts = seeds.map { $0.facePoint + AirflowVentFace(supply).normal * AirflowConstants.fanStartStandoffMeters }
        for line in lines {
            let first = try XCTUnwrap(line.points.first).simd
            XCTAssertTrue(starts.contains { simd_distance($0, first) < 1e-5 })
            XCTAssertLessThan(first.y, 3)
        }
    }

    func testFanPathwaysReallySpreadApart() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let lines = StreamlineGenerator.streamlines(input: input(try AirflowTestRooms.standardRoom(), [supply], detail: .normal), estimator: estimator)
        // One meter into the room the fan is wider than the vent face it left from.
        let spreads = lines.compactMap { line in line.points.first { $0.x >= -2.9 }.map { SIMD2($0.y, $0.z) } }
        XCTAssertEqual(spreads.count, lines.count)
        let widest = spreads.flatMap { a in spreads.map { simd_distance(a, $0) } }.max() ?? 0
        XCTAssertGreaterThan(widest, 0.6)
    }

    func testFourWayDiffuserPathwaysGoToAllFourSides() throws {
        let diffuser = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        let lines = StreamlineGenerator.streamlines(input: input(try AirflowTestRooms.standardRoom(), [diffuser], detail: .normal), estimator: estimator)
        for side in [SIMD3<Float>(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)] {
            XCTAssertTrue(lines.contains { line in
                guard let last = line.points.last?.simd else { return false }
                return simd_dot(last - diffuser.transform.position, side) > 1
            }, "no pathway reaches a meter out on side \(side)")
        }
        assertInsideStandardRoom(lines)
    }

    func testBundlesNeverCrossAWall() throws {
        let room = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero()])
        var vents = try AirflowTestRooms.leftSupplyRightReturn()
        vents.append(try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 1.5), pattern: .fourWay))
        let lines = StreamlineGenerator.streamlines(input: input(room, vents, detail: .normal), estimator: estimator)
        XCTAssertGreaterThan(lines.count, 3)
        for line in lines {
            XCTAssertTrue(line.points.allSatisfy { $0.x <= 0 }, "a pathway crossed the partition")
        }
    }

    func testSameInputGivesTheSameBundles() throws {
        for detail in AirflowDetail.allCases {
            let classroom = try AirflowTestRooms.classroomInput()
            var detailed = classroom
            detailed.settings.detail = detail
            XCTAssertEqual(
                StreamlineGenerator.streamlines(input: detailed, estimator: estimator),
                StreamlineGenerator.streamlines(input: detailed, estimator: estimator),
                "\(detail)"
            )
        }
    }

    func testTotalPathwaysStayUnderTheRoomLimit() throws {
        var vents: [HVACAnnotation] = []
        for x in stride(from: Float(-3.5), through: 3.5, by: 1) {
            for z in [Float(-2), 2] {
                var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(x, 3, z), pattern: .fourWay)
                vent.widthMeters = 1.2
                vent.heightMeters = 1.2
                vents.append(vent)
            }
        }
        XCTAssertGreaterThan(vents.map { AirflowPathwaySeeds.supplySeeds(for: $0).count }.reduce(0, +), AirflowConstants.maximumPathwaysPerRoom)
        let lines = StreamlineGenerator.streamlines(input: input(try AirflowTestRooms.standardRoom(), vents, detail: .normal), estimator: estimator)
        XCTAssertLessThanOrEqual(lines.count, AirflowConstants.maximumPathwaysPerRoom)
        // Thinned evenly: every vent keeps some of its bundle.
        XCTAssertEqual(Set(lines.map(\.sourceHVACID)), Set(vents.map(\.id)))
    }
}
