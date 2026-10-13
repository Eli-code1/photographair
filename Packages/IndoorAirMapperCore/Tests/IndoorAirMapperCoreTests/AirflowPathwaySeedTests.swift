import XCTest
import simd
@testable import IndoorAirMapperCore

/// Air leaves a vent across its whole face and spreads, so each supply gets a bundle of pathways
/// seeded over its face and opened by its discharge pattern.
final class AirflowPathwaySeedTests: XCTestCase {
    private func sized(_ vent: HVACAnnotation, width: Double?, height: Double?) -> HVACAnnotation {
        var copy = vent
        copy.widthMeters = width
        copy.heightMeters = height
        return copy
    }

    private func angleDegrees(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(min(1, max(-1, simd_dot(simd_normalize(a), simd_normalize(b))))) * 180 / .pi
    }

    private func assertPointSymmetric(_ directions: [SIMD3<Float>], around axis: SIMD3<Float>, file: StaticString = #filePath, line: UInt = #line) {
        for direction in directions {
            let mirrored = 2 * simd_dot(direction, axis) * axis - direction
            XCTAssertTrue(directions.contains { simd_distance($0, mirrored) < 1e-4 }, "\(direction) has no mirror around \(axis)", file: file, line: line)
        }
    }

    // MARK: Count rule

    func testCountGrowsWithFaceAreaWithinItsBounds() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        let area = 0.6 * 0.6
        let expected = Int((area / AirflowConstants.ventFaceAreaPerPathwaySquareMeters).rounded())
        XCTAssertEqual(AirflowPathwaySeeds.pathwayCount(for: vent), expected)
        XCTAssertEqual(AirflowPathwaySeeds.pathwayCount(for: sized(vent, width: 0.1, height: 0.1)), AirflowConstants.pathwaysPerVentMinimum)
        XCTAssertEqual(AirflowPathwaySeeds.pathwayCount(for: sized(vent, width: 3, height: 3)), AirflowConstants.pathwaysPerVentMaximum)
        XCTAssertLessThan(AirflowPathwaySeeds.pathwayCount(for: sized(vent, width: 0.3, height: 0.3)), AirflowPathwaySeeds.pathwayCount(for: vent))
    }

    func testUnknownOrBadSizeGetsTheMinimumCount() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        for (width, height) in [(nil, nil), (0.6, nil), (Double.nan, 0.6), (-1, 0.6), (0, 0.6)] as [(Double?, Double?)] {
            XCTAssertEqual(AirflowPathwaySeeds.pathwayCount(for: sized(vent, width: width, height: height)), AirflowConstants.pathwaysPerVentMinimum)
        }
    }

    func testLargeDiffuserShowsMoreThanSmallGrille() throws {
        let diffuser = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay), width: 0.61, height: 0.61)
        let grille = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0)), width: 0.3, height: 0.15)
        XCTAssertGreaterThan(AirflowPathwaySeeds.supplySeeds(for: diffuser).count, AirflowPathwaySeeds.supplySeeds(for: grille).count)
    }

    // MARK: One direction: a fan

    func testFanSeedsLieOnTheVentFace() throws {
        let grille = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: .linear, direction: SIMD3(1, -0.3, 0), surfaceNormal: SIMD3(1, 0, 0))
        let seeds = AirflowPathwaySeeds.supplySeeds(for: grille)
        XCTAssertEqual(seeds.count, AirflowPathwaySeeds.pathwayCount(for: grille))
        for seed in seeds {
            let offset = seed.facePoint - grille.transform.position
            // The face is the wall plane x = -4, 0.6 m by 0.6 m around the vent.
            XCTAssertEqual(offset.x, 0, accuracy: 1e-5)
            XCTAssertLessThanOrEqual(abs(offset.y), 0.3 + 1e-5)
            XCTAssertLessThanOrEqual(abs(offset.z), 0.3 + 1e-5)
            XCTAssertEqual(seed.hvacID, grille.id)
        }
        // Spread over the face, not stacked on its center.
        XCTAssertGreaterThan(Set(seeds.map { "\($0.facePoint)" }).count, 1)
    }

    func testFanOpensSymmetricallyAroundTheMeasuredDirection() throws {
        let measured = simd_normalize(SIMD3<Float>(1, -0.3, 0))
        let grille = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: .linear, direction: measured, surfaceNormal: SIMD3(1, 0, 0))
        let directions = AirflowPathwaySeeds.supplySeeds(for: grille).map(\.direction)

        let mean = directions.reduce(SIMD3<Float>(repeating: 0), +) / Float(directions.count)
        // acos near 1 resolves only a few hundredths of a degree in Float.
        XCTAssertLessThan(angleDegrees(mean, measured), 0.05)
        let angles = directions.map { angleDegrees($0, measured) }
        XCTAssertEqual(try XCTUnwrap(angles.max()), AirflowConstants.fanHalfAngleDegrees, accuracy: 0.01)
        XCTAssertTrue(angles.contains { $0 > 1 }, "the fan must open")
        for direction in directions {
            XCTAssertEqual(simd_length(direction), 1, accuracy: 1e-5)
        }
        assertPointSymmetric(directions, around: measured)
    }

    func testDownwardVentFansAroundStraightDown() throws {
        // On a wall, not in a ceiling: in a ceiling a downward diffuser spreads to all sides since task 50.
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward, surfaceNormal: SIMD3(1, 0, 0))
        let directions = AirflowPathwaySeeds.supplySeeds(for: vent).map(\.direction)
        let down = SIMD3<Float>(0, -1, 0)
        XCTAssertTrue(directions.allSatisfy { angleDegrees($0, down) <= AirflowConstants.fanHalfAngleDegrees + 0.01 })
        assertPointSymmetric(directions, around: down)
    }

    // MARK: Four way diffuser

    func testFourWayDiffuserSeedsLeaveAlongTheCeilingOnAllFourSides() throws {
        let diffuser = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        let seeds = AirflowPathwaySeeds.supplySeeds(for: diffuser)
        let perThrow = Int((Double(AirflowPathwaySeeds.pathwayCount(for: diffuser)) / 4).rounded(.up))
        XCTAssertEqual(seeds.count, 4 * perThrow)

        for side in [SIMD3<Float>(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)] {
            let onSide = seeds.filter { simd_dot(simd_normalize(SIMD3($0.direction.x, 0, $0.direction.z)), side) > 0.9 }
            XCTAssertEqual(onSide.count, perThrow, "side \(side)")
            for seed in onSide {
                // Task 74: pressed to the ceiling, the jet's lines run level along it.
                XCTAssertEqual(seed.direction.y, 0, accuracy: 1e-5)
                XCTAssertTrue(seed.ridesCeiling)
                XCTAssertGreaterThan(simd_dot(seed.direction, side), 0.9)
                // Seeded on the face, on the edge the throw leaves from.
                let offset = seed.facePoint - diffuser.transform.position
                XCTAssertEqual(offset.y, 0, accuracy: 1e-5)
                XCTAssertLessThanOrEqual(abs(offset.x), 0.3 + 1e-5)
                XCTAssertLessThanOrEqual(abs(offset.z), 0.3 + 1e-5)
                XCTAssertGreaterThan(simd_dot(offset, side), 0)
            }
        }
    }

    // MARK: No known pattern

    func testNoKnownPatternGivesASmallSymmetricBundleAlongTheSurfaceNormal() throws {
        let normal = SIMD3<Float>(1, 0, 0)
        for pattern in [DischargePattern.unknown, .custom] {
            let vent = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: pattern, surfaceNormal: normal), width: 2, height: 2)
            let directions = AirflowPathwaySeeds.supplySeeds(for: vent).map(\.direction)
            XCTAssertEqual(directions.count, AirflowConstants.pathwaysPerVentMinimum, "\(pattern)")
            XCTAssertTrue(directions.allSatisfy { angleDegrees($0, normal) <= AirflowConstants.unknownPatternHalfAngleDegrees + 0.01 }, "\(pattern)")
            assertPointSymmetric(directions, around: normal)
        }
    }

    func testUnknownSizeSeedsAtTheCenterAndStillSpreads() throws {
        let vent = sized(try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward), width: nil, height: nil)
        let seeds = AirflowPathwaySeeds.supplySeeds(for: vent)
        XCTAssertTrue(seeds.allSatisfy { simd_distance($0.facePoint, vent.transform.position) < 1e-6 }, "no face size is invented")
        XCTAssertGreaterThan(Set(seeds.map { "\($0.direction)" }).count, 1)
    }

    func testOnlySuppliesGetSupplySeeds() throws {
        for type in [HVACType.returnAir, .exhaust, .unknown] {
            XCTAssertTrue(AirflowPathwaySeeds.supplySeeds(for: try AirflowTestRooms.vent(type, at: SIMD3(0, 3, 0), pattern: .fourWay)).isEmpty)
        }
    }

    func testSeedsAreTheSameForTheSameVent() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        XCTAssertEqual(AirflowPathwaySeeds.supplySeeds(for: vent), AirflowPathwaySeeds.supplySeeds(for: vent))
    }

    // MARK: Thinning

    func testThinningKeepsAtMostTheLimitSpreadEvenly() {
        let items = Array(0..<100)
        let kept = AirflowPathwaySeeds.thinnedEvenly(items, toAtMost: 60)
        XCTAssertEqual(kept.count, 60)
        XCTAssertEqual(kept.first, 0)
        for (a, b) in zip(kept, kept.dropFirst()) {
            XCTAssertTrue((1...2).contains(b - a), "\(a) -> \(b) is not an even gap")
        }
        // Each block of ten (one vent's bundle) keeps its share, six.
        for block in 0..<10 {
            XCTAssertEqual(kept.filter { $0 / 10 == block }.count, 6)
        }
        XCTAssertEqual(AirflowPathwaySeeds.thinnedEvenly(Array(0..<5), toAtMost: 60), Array(0..<5))
        XCTAssertTrue(AirflowPathwaySeeds.thinnedEvenly(items, toAtMost: 0).isEmpty)
    }
}
