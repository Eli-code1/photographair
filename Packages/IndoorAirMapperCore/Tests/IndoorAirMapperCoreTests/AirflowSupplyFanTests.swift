import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 50, point 2, kept by task 74: every supply's air is a fan of lines that opens by about 22 degrees and
/// leaves by its pattern (level along the ceiling for a ceiling diffuser, rising from a floor register, level from a
/// wall register). Since task 74 the lines are long and follow surfaces (AirflowLongJetTests).
final class AirflowSupplyFanTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func sized(_ vent: HVACAnnotation, _ width: Double?, _ height: Double?) -> HVACAnnotation {
        var copy = vent
        copy.widthMeters = width
        copy.heightMeters = height
        return copy
    }

    private func lines(_ hvac: [HVACAnnotation], detail: AirflowDetail = .normal, objects: [RoomObject] = []) throws -> [AirflowStreamline] {
        StreamlineGenerator.streamlines(
            input: AirflowInput(geometry: try AirflowTestRooms.standardRoom(objects: objects), hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true),
            estimator: estimator
        )
    }

    private func leaving(_ line: AirflowStreamline) -> SIMD3<Float> {
        simd_normalize(line.points[1].simd - line.points[0].simd)
    }

    private func degrees(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(min(1, max(-1, simd_dot(simd_normalize(a), simd_normalize(b))))) * 180 / .pi
    }

    private func dipDegrees(_ direction: SIMD3<Float>) -> Float {
        asin(min(1, max(-1, -simd_normalize(direction).y))) * 180 / .pi
    }

    private func length(_ line: AirflowStreamline) -> Float {
        let points = line.points.map(\.simd)
        return zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }

    /// A wall register in the middle of the west wall, facing into the room.
    private func wallRegister(width: Double = 0.6, height: Double = 0.6) throws -> HVACAnnotation {
        sized(try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, 0), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0)), width, height)
    }

    // MARK: Spread

    func testTheFanOpensByTwentyToTwentyFourDegreesInAll() throws {
        let register = try wallRegister()
        let fan = try lines([register])
        XCTAssertEqual(fan.count, AirflowPathwaySeeds.pathwayCount(for: register))
        let directions = fan.map(leaving)
        for direction in directions {
            XCTAssertLessThanOrEqual(degrees(direction, SIMD3(1, 0, 0)), AirflowConstants.fanHalfAngleDegrees + 0.5)
        }
        var widest: Float = 0
        for a in directions { for b in directions { widest = max(widest, degrees(a, b)) } }
        XCTAssertGreaterThanOrEqual(widest, 20)
        XCTAssertLessThanOrEqual(widest, 24)
    }

    func testLessDrawsOneLinePerThrow() throws {
        let diffuser = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        XCTAssertEqual(try lines([diffuser], detail: .less).count, 4)
        XCTAssertEqual(try lines([try wallRegister()], detail: .less).count, 1)
    }

    // MARK: Which way it leaves, by pattern

    func testCeilingDiffusersClingToTheCeilingAndDownwardDipsSteeper() throws {
        // Task 74: a four-way or slot jet is pressed to the ceiling, so its lines run level; the downward one drops.
        let cases: [(DischargePattern, Float, Int)] = [(.fourWay, 0, 4), (.linear, 0, 2), (.downward, 30, 4)]
        for (pattern, dip, throwCount) in cases {
            let vent = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.99, 0), pattern: pattern), 0.6, 0.2)
            let fan = try lines([vent], detail: .less)
            XCTAssertEqual(fan.count, throwCount, "\(pattern)")
            for line in fan {
                XCTAssertEqual(dipDegrees(leaving(line)), dip, accuracy: 0.5, "\(pattern)")
            }
        }
    }

    func testASlotInTheCeilingThrowsAcrossItsLength() throws {
        // 1.2 m long along x, so its air goes to +z and -z.
        let slot = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.99, 0), pattern: .linear), 1.2, 0.1)
        for line in try lines([slot], detail: .less) {
            let direction = leaving(line)
            XCTAssertLessThan(abs(direction.x), 0.05)
            XCTAssertGreaterThan(abs(direction.z), 0.9)
        }
    }

    func testAFloorRegisterRisesAndAWallRegisterGoesOutLevel() throws {
        let floor = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.01, 0), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0)), 0.3, 0.1)
        for line in try lines([floor]) {
            XCTAssertGreaterThan(leaving(line).y, cos(AirflowConstants.fanHalfAngleDegrees * .pi / 180) - 0.01)
        }
        for line in try lines([try wallRegister()]) {
            XCTAssertLessThan(abs(leaving(line).y), 0.01, "the fan of a wall register stays level")
        }
    }

    func testAnUnknownPatternGetsASmallFanAlongItsSurface() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, 0), pattern: .unknown, surfaceNormal: SIMD3(1, 0, 0))
        let fan = try lines([vent])
        XCTAssertEqual(fan.count, AirflowConstants.pathwaysPerVentMinimum)
        for line in fan {
            XCTAssertLessThanOrEqual(degrees(leaving(line), SIMD3(1, 0, 0)), AirflowConstants.unknownPatternHalfAngleDegrees + 0.5)
        }
    }

    // MARK: Length

    // The length rule itself is in AirflowLongJetTests (task 74).

    func testALineInFreeAirIsExactlyItsThrowLong() throws {
        // 0.3 m: 4.5 m by its size, well short of the far wall 8 m away.
        let register = try wallRegister(width: 0.3, height: 0.3)
        for line in try lines([register], detail: .less) {
            XCTAssertEqual(line.termination, .throwSpent)
            let fromFace = simd_distance(register.transform.position, line.points[0].simd) + length(line)
            XCTAssertEqual(fromFace, 4.5, accuracy: 0.02)
        }
    }

    func testAWallInTheWayMakesTheLineShorter() throws {
        // 12 m long by its size, but the east wall is 1.5 m away, met head on.
        let register = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(2.5, 1.5, 0), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0)), 1.0, 0.2)
        let line = try XCTUnwrap(try lines([register], detail: .less).first)
        XCTAssertEqual(line.termination, .hitWall)
        XCTAssertEqual(try XCTUnwrap(line.points.last).x, 4, accuracy: 0.01)
        XCTAssertLessThan(length(line), 1.5)
    }

    func testLargeFurnitureInTheWayEndsTheLine() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(-2, 1, 0), size: SIMD3(0.6, 2.0, 1.2))
        let obstacle = try XCTUnwrap(AirflowObstacle(cabinet))
        let line = try XCTUnwrap(try lines([try wallRegister(width: 1.0, height: 0.2)], detail: .less, objects: [cabinet]).first)
        XCTAssertEqual(line.termination, .hitWall)
        XCTAssertFalse(line.points.contains { obstacle.contains($0.simd) })
        XCTAssertEqual(try XCTUnwrap(line.points.last).x, -2.3, accuracy: 0.01)
    }

    func testAlongTheCeilingTheLineFollowsItToTheWallAndDownIt() throws {
        // Chosen direction up and toward +x: it meets the 3 m ceiling, runs along it to the east wall, and turns
        // down the wall (task 74). 0.2 m tall and 1.0 m wide, so 12 m long by its size: enough to reach the floor.
        let vent = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(3, 2.5, 0), pattern: .linear, direction: simd_normalize(SIMD3(1, 1, 0)), surfaceNormal: SIMD3(1, 0, 0)), 0.2, 1.0)
        let line = try XCTUnwrap(try lines([vent], detail: .less).first)
        XCTAssertEqual(line.termination, .hitWall)
        XCTAssertTrue(line.points.contains { $0.y > 2.95 && $0.x > 3.7 }, "along the ceiling to the wall")
        let last = try XCTUnwrap(line.points.last)
        XCTAssertEqual(last.x, 4, accuracy: 0.01)
        XCTAssertEqual(last.y, 0, accuracy: 0.01, "down the wall to the floor")
        XCTAssertTrue(line.points.allSatisfy { $0.y <= 3.0001 })
    }

    func testTheSameVentGivesTheSameFan() throws {
        let hvac = [try wallRegister(), try AirflowTestRooms.vent(.supply, at: SIMD3(1, 3, 1), pattern: .fourWay)]
        XCTAssertEqual(try lines(hvac), try lines(hvac))
    }
}

/// Task 50, point 2, kept by task 74: a jet line fades and claims no end. Where its arrow heads sit is in
/// AirflowLongJetTests.
final class AirflowFanFadeTests: XCTestCase {
    func testTheOpacityFallsAlongTheLine() {
        XCTAssertEqual(AirflowFanDrawing.opacity(atShare: 0), 1, accuracy: 1e-6)
        XCTAssertEqual(AirflowFanDrawing.opacity(atShare: 1), AirflowFanDrawing.endOpacity, accuracy: 1e-6)
        XCTAssertLessThan(AirflowFanDrawing.endOpacity, 0.2)
        var previous: Float = 2
        for step in 0...10 {
            let opacity = AirflowFanDrawing.opacity(atShare: Float(step) / 10)
            XCTAssertLessThan(opacity, previous)
            previous = opacity
        }
    }

    func testTheFadeIsDrawnInSteps() {
        let steps = AirflowFanDrawing.fadeSteps
        XCTAssertGreaterThanOrEqual(steps, 3)
        XCTAssertEqual(AirflowFanDrawing.step(atShare: 0), 0)
        XCTAssertEqual(AirflowFanDrawing.step(atShare: 1), steps - 1)
        XCTAssertEqual(AirflowFanDrawing.stepOpacities.count, steps)
    }

}
