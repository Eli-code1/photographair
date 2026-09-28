import XCTest
import simd
@testable import IndoorAirMapperCore

/// A supply set to blow "To two sides" throws its air both ways along its direction: the field, the arrows, and
/// the pathways all read its directions through `VentDischargeDirections.directions(for:)`.
final class BlowsBothWaysTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    /// A linear slot in the middle of the ceiling, blowing along +X (and -X when both ways).
    private func slot(bothWays: Bool) throws -> HVACAnnotation {
        var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .linear, direction: SIMD3(1, -0.2, 0))
        vent.widthMeters = 1.2
        vent.heightMeters = 0.1
        vent.blowsBothWays = bothWays
        return vent
    }

    private func input(_ vent: HVACAnnotation, detail: AirflowDetail) throws -> AirflowInput {
        AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: [vent], settings: AirflowSettings(detail: detail), includeStreamlines: true)
    }

    /// The side of the vent a pathway goes to: where it first gets half a meter away from the vent along X.
    private func sides(of lines: [AirflowStreamline]) -> (positive: Int, negative: Int) {
        var positive = 0
        var negative = 0
        for line in lines {
            guard let away = line.points.first(where: { abs($0.x) > 0.5 }) else { continue }
            if away.x > 0 { positive += 1 } else { negative += 1 }
        }
        return (positive, negative)
    }

    func testBothWaysGivesPathwaysOnBothSidesAboutEqually() throws {
        for detail in AirflowDetail.allCases {
            let lines = try estimator.estimate(try input(try slot(bothWays: true), detail: detail)).streamlines
            let (positive, negative) = sides(of: lines)
            XCTAssertGreaterThan(positive, 0, "\(detail)")
            XCTAssertGreaterThan(negative, 0, "\(detail)")
            XCTAssertLessThanOrEqual(abs(positive - negative), 1, "\(detail): \(positive) and \(negative)")
        }
    }

    func testOneWayGivesPathwaysOnlyOnThePickedSide() throws {
        for detail in AirflowDetail.allCases {
            let lines = try estimator.estimate(try input(try slot(bothWays: false), detail: detail)).streamlines
            let (positive, negative) = sides(of: lines)
            XCTAssertGreaterThan(positive, 0, "\(detail)")
            XCTAssertEqual(negative, 0, "\(detail)")
        }
    }

    func testBothWaysGivesAnArrowAndAThrowEachWay() throws {
        let vent = try slot(bothWays: true)
        let arrows = try estimator.estimate(try input(vent, detail: .less)).arrows.filter { $0.kind == .supplyDischarge }
        XCTAssertEqual(arrows.count, 2)
        XCTAssertEqual(Set(arrows.map { $0.direction.x > 0 }), [true, false])
        let field = try input(vent, detail: .less)
        XCTAssertGreaterThan(try XCTUnwrap(estimator.fieldDirection(at: SIMD3(1.5, 2.6, 0), input: field)).x, 0)
        XCTAssertLessThan(try XCTUnwrap(estimator.fieldDirection(at: SIMD3(-1.5, 2.6, 0), input: field)).x, 0)
    }

    func testEachSideHasItsOwnAirStreamAndDrift() throws {
        var vents = [try slot(bothWays: true)]
        vents.append(try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1, 2), surfaceNormal: SIMD3(-1, 0, 0)))
        let lines = try estimator.estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, settings: AirflowSettings(detail: .less), includeStreamlines: true)).streamlines
        let fromSupply = lines.filter { $0.sourceHVACID == vents[0].id }
        XCTAssertEqual(fromSupply.count, 2, "one per throw at Less")
        XCTAssertEqual(sides(of: fromSupply).positive, 1)
        XCTAssertEqual(sides(of: fromSupply).negative, 1)
        // Each begins as an air stream of its own: its first points run away from the vent on its own side.
        for line in fromSupply {
            XCTAssertNotEqual(line.driftStartIndex, 0)
        }
    }

    func testNoChosenDirectionBehavesAsBefore() throws {
        var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        vent.blowsBothWays = true
        XCTAssertEqual(AirflowVents.dischargeDirections(for: vent), [SIMD3(0, -1, 0)])
        vent.blowsBothWays = nil
        let seeds = AirflowPathwaySeeds.supplySeeds(for: vent)
        vent.blowsBothWays = true
        XCTAssertEqual(AirflowPathwaySeeds.supplySeeds(for: vent), seeds)
    }
}
