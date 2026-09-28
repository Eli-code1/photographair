import XCTest
import simd
@testable import IndoorAirMapperCore

/// The demo room is the first thing a new user sees: its samplers follow the app's own rules.
/// AE-104, an AerosolSense, stands on the table top, inside its outline with the guidance's margin;
/// AE-105, an Apollo, stands on a tripod on the floor. Both are inside the walls.
final class DemoSamplersFollowTheRulesTests: XCTestCase {
    private let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000))

    private func sampler(_ id: String) throws -> SamplerAnnotation {
        try XCTUnwrap(bundle.annotations.samplers.first { $0.samplerID == id })
    }

    func testAE104StandsOnTheTableTop() throws {
        let ae104 = try sampler("AE-104")
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: ae104, geometry: bundle.geometry))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.support?.name, "Table")
        XCTAssertEqual(plan.raiseMeters, 0, accuracy: 1e-4, "Stored exactly where it stands: the top plus its intake height")
        XCTAssertNil(SamplerDrawingPlanner.note(for: plan))
        let metrics = DerivedMetrics.samplerMetrics(for: ae104, annotations: bundle.annotations, geometry: bundle.geometry)
        XCTAssertEqual(ReviewInspectorFormatter.samplerFirstRows(ae104, metrics: metrics, plan: plan).last?.value, "On the Table")

        // Inside the top's outline with the margin, at any turn of the device.
        let table = try XCTUnwrap(bundle.geometry.objects.first { $0.category == "table" })
        let footprint = PlacementSamplerFootprint.forKind("AerosolSense")
        let center = table.transform.position
        let half = table.dimensions.simd / 2
        let position = ae104.transform.position
        XCTAssertLessThanOrEqual(abs(position.x - center.x) + footprint.clearanceRadiusMeters, half.x + 1e-4)
        XCTAssertLessThanOrEqual(abs(position.z - center.z) + footprint.clearanceRadiusMeters, half.z + 1e-4)
    }

    func testAE105IsAnApolloOnATripodInsideTheWalls() throws {
        let ae105 = try sampler("AE-105")
        XCTAssertEqual(ae105.samplerType, "Apollo")
        XCTAssertEqual(try XCTUnwrap(SamplerDrawingPlanner.plan(for: ae105, geometry: bundle.geometry)).stance, .onStand)
    }

    func testEverySamplerIsInsideTheWallsAndNoAerosolSenseIsRaised() throws {
        let room = try XCTUnwrap(PlacementGeometry(geometry: bundle.geometry, annotations: bundle.annotations))
        for sampler in bundle.annotations.samplers {
            XCTAssertTrue(room.isInsideWalls(sampler.transform.position), sampler.samplerID)
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: sampler, geometry: bundle.geometry))
            XCTAssertNotEqual(plan.stance, .aboveSurface, sampler.samplerID)
            if !PlacementGuidance.generalGuidance.canStandOnAStand(sampler.samplerType) {
                XCTAssertEqual(plan.stance, .standingOnSurface, sampler.samplerID)
            }
        }
    }
}
