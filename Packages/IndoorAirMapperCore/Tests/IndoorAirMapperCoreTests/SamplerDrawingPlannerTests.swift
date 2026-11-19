import XCTest
import simd
@testable import IndoorAirMapperCore

/// Where a sampler model is drawn so it never sinks into what it stands on. The demo classroom
/// has its floor at y = 0 and a table 1.6 x 0.75 x 0.8 m centered on the origin (top at 0.75 m).
final class SamplerDrawingPlannerTests: XCTestCase {
    private let geometry = DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000)).geometry
    private let tableTop: Float = 0.75
    private var senseIntake: Float { SamplerCatalog.description(for: .aerosolSense)?.intakePoint.y ?? .nan }
    private var apolloIntake: Float { SamplerCatalog.description(for: .apollo)?.intakePoint.y ?? .nan }

    private func sampler(_ type: String, at position: SIMD3<Float>, rotation: simd_quatf? = nil, normal: SIMD3<Float>? = nil) throws -> SamplerAnnotation {
        var matrix = rotation.map { simd_float4x4($0) } ?? matrix_identity_float4x4
        matrix.columns.3 = SIMD4(position, 1)
        return SamplerAnnotation(id: UUID(), samplerID: "S", samplerType: type, transform: try SpatialTransform(validating: matrix),
                                 surfaceNormal: normal.map(CodableVector3.init), createdAt: Date(), updatedAt: Date(),
                                 provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .notApplicable, estimated: false))
    }

    func testAerosolSenseMarkedOnATableTopStandsOnTheTable() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("AerosolSense", at: SIMD3(0.2, tableTop, 0)), geometry: geometry))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.support?.name, "Table")
        XCTAssertEqual(plan.drawnBaseY, tableTop, accuracy: 1e-5)
        XCTAssertEqual(plan.drawnIntake.y, tableTop + senseIntake, accuracy: 1e-5)
        XCTAssertFalse(plan.drawsStand)
        XCTAssertEqual(plan.drawnIntake.x, 0.2, accuracy: 1e-6, "only the height is adjusted")
    }

    func testAerosolSenseMarkedAtTheMiddleOfItsBodyStandsOnTheTable() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("AerosolSense", at: SIMD3(0, tableTop + 0.15, 0)), geometry: geometry))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.drawnBaseY, tableTop, accuracy: 1e-5)
    }

    func testAerosolSenseMarkedAtItsTopIsDrawnWhereMarked() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("AerosolSense", at: SIMD3(0, tableTop + senseIntake, 0)), geometry: geometry))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.drawnIntake.y, tableTop + senseIntake, accuracy: 1e-5)
        XCTAssertEqual(plan.raiseMeters, 0, accuracy: 1e-5)
    }

    func testApolloMarkedAtItsGrilleOnATableStandsOnTheTable() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(-0.3, tableTop + apolloIntake, 0.1)), geometry: geometry))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.drawnBaseY, tableTop, accuracy: 1e-5)
        XCTAssertEqual(plan.raiseMeters, 0, accuracy: 1e-5)
    }

    func testSamplerHighAboveTheFloorIsOnAStand() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(2.5, 1.2, 1.5)), geometry: geometry))
        XCTAssertEqual(plan.stance, .onStand)
        XCTAssertTrue(plan.drawsStand)
        XCTAssertEqual(plan.support?.name, "floor")
        XCTAssertEqual(plan.drawnIntake.y, 1.2, accuracy: 1e-6)
        // On a stand it is drawn on its tripod mount, so its base is the bottom of the mount.
        let onTripod = try XCTUnwrap(SamplerCatalog.description(for: .apollo, onTripod: true))
        XCTAssertEqual(plan.drawnBaseY, 1.2 - onTripod.intakePoint.y, accuracy: 1e-5)
        XCTAssertEqual(SamplerCatalog.description(for: plan, samplerType: "Apollo"), onTripod)
    }

    /// On a table the Apollo is drawn on its rubber feet.
    func testOnASurfaceTheApolloIsDrawnOnItsFeet() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(-0.3, tableTop + apolloIntake, 0.1)), geometry: geometry))
        XCTAssertEqual(SamplerCatalog.description(for: plan, samplerType: "Apollo"), SamplerCatalog.description(for: .apollo))
        XCTAssertEqual(apolloIntake, 0.067, accuracy: 1e-5)
        XCTAssertNil(SamplerCatalog.description(for: plan, samplerType: "SKC"))
    }

    func testMarkedJustUnderATableTopStillStandsOnTheTable() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(0, tableTop - 0.02, 0)), geometry: geometry))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.support?.name, "Table")
        XCTAssertEqual(plan.drawnBaseY, tableTop, accuracy: 1e-5)
    }

    /// The owner's own export: live AR places samplers ON the surface they stand on.
    func testFieldPlacementsStandOnTheirSurface() throws {
        let cases: [(type: String, position: SIMD3<Float>, support: String, top: Float)] = [
            ("AerosolSense", SIMD3(0.3, tableTop - 0.03, 0.1), "Table", tableTop),
            ("Apollo", SIMD3(-0.4, tableTop - 0.04, 0), "Table", tableTop),
            ("Apollo", SIMD3(0.5, tableTop + 0.02, -0.2), "Table", tableTop),
            ("AerosolSense", SIMD3(2.5, 0.02, 1.5), "floor", 0),
            ("Apollo", SIMD3(-2.5, 0.03, -1.5), "floor", 0),
        ]
        for field in cases {
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler(field.type, at: field.position), geometry: geometry))
            let intake = field.type == "Apollo" ? apolloIntake : senseIntake
            XCTAssertEqual(plan.stance, .standingOnSurface, "\(field)")
            XCTAssertEqual(plan.support?.name, field.support, "\(field)")
            XCTAssertEqual(plan.drawnBaseY, field.top, accuracy: 1e-5, "\(field)")
            XCTAssertEqual(plan.drawnIntakeHeightMeters ?? .nan, field.top + intake, accuracy: 1e-5, "\(field)")
            XCTAssertEqual(plan.markedHeightMeters ?? .nan, field.position.y, accuracy: 1e-5, "\(field)")
        }
    }

    /// Marked halfway up a tall cabinet's side, the cabinet top 0.9 m above is not what it stands on.
    func testASurfaceFarAboveTheMarkIsNotTheSupport() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(-3.5, 0.9, 2.5)), geometry: geometry))
        XCTAssertEqual(plan.support?.name, "floor")
        XCTAssertEqual(plan.stance, .onStand)
        XCTAssertEqual(plan.drawnIntakeHeightMeters ?? .nan, 0.9, accuracy: 1e-5)
    }

    func testNoSurfaceBelowDrawsTheIntakeWhereMarked() throws {
        let outside = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("AerosolSense", at: SIMD3(20, 0.3, 20)), geometry: geometry))
        XCTAssertEqual(outside.stance, .free)
        XCTAssertNil(outside.support)
        XCTAssertEqual(outside.drawnIntake.y, 0.3, accuracy: 1e-6)
        XCTAssertEqual(outside.markedHeightMeters ?? .nan, 0.3, accuracy: 1e-6, "floor height still known from the room")
        let noGeometry = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(0, 0.3, 0)), geometry: nil))
        XCTAssertEqual(noGeometry.stance, .free)
    }

    func testOtherTypesHaveNoPlan() throws {
        XCTAssertNil(SamplerDrawingPlanner.plan(for: try sampler("Other", at: .zero), geometry: geometry))
    }

    // MARK: Inspector text

    func testNotesSayWhereItIsShownWhenItMovedMoreThanFiveCentimeters() throws {
        let raised = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("AerosolSense", at: SIMD3(0.2, tableTop + senseIntake - 0.21, 0)), geometry: geometry))
        let enUS = Locale(identifier: "en_US")
        XCTAssertEqual(SamplerDrawingPlanner.note(for: raised, locale: enUS), "Shown standing on the Table. Marked 0.21 m lower.")
        let rows = SamplerDrawingPlanner.rows(for: raised, locale: enUS)
        // Task b108: the intake height as drawn is the inspector's one "Intake height" row, not a second one here.
        XCTAssertNil(rows.first { $0.label.localizedCaseInsensitiveContains("height") })
        let exact = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(0, tableTop + apolloIntake + 0.03, 0)), geometry: geometry))
        XCTAssertNil(SamplerDrawingPlanner.note(for: exact, locale: enUS))
    }

    // MARK: Facing

    func testUnsetOrientationFacesTheMiddleOfTheRoom() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(3, 1, 0)), geometry: geometry))
        XCTAssertFalse(plan.facingIsSet)
        XCTAssertEqual(sin(plan.yawRadians), -1, accuracy: 1e-4, "faces toward -X, the room's middle")
        XCTAssertTrue(SamplerDrawingPlanner.rows(for: plan).contains(ReviewInspectorRow(label: "Facing", value: "not set, shown facing the room")))
    }

    func testTurnedSamplerFacesItsStoredOrientationEvenAgainstTheSurfaceNormal() throws {
        let turned = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(0, 1, 0), rotation: turned, normal: SIMD3(0, 0, 1)), geometry: geometry))
        XCTAssertTrue(plan.facingIsSet)
        XCTAssertEqual(plan.yawRadians, .pi / 2, accuracy: 1e-4)
        XCTAssertFalse(SamplerDrawingPlanner.rows(for: plan).contains { $0.label == "Facing" })
    }

    func testTurnControlKeepsThePositionAndSetsTheHeading() throws {
        let original = try sampler("Apollo", at: SIMD3(1, 0.9, -2))
        for yaw in [Float(0.3), -2.0, .pi] {
            let transform = try SamplerDrawingPlanner.transform(for: original, facingYawRadians: yaw)
            XCTAssertEqual(transform.position, original.transform.position)
            var turned = original
            turned.transform = transform
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: turned, geometry: geometry))
            XCTAssertTrue(plan.facingIsSet)
            XCTAssertEqual(cos(plan.yawRadians - yaw), 1, accuracy: 1e-4, "yaw \(yaw)")
        }
        XCTAssertThrowsError(try SamplerDrawingPlanner.transform(for: original, facingYawRadians: .nan))
    }
}
