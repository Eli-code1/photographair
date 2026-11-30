import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 147: a sampler marked with the camera is stored at exactly the aimed point, upright, its front the way the
/// aimed intake faces. Before, the raycast's own rotation was stored: its local Y is the surface normal and its
/// other two axes are whatever ARKit chose, and the drawing read its local Z as the front, so an Apollo aimed at on
/// its grille could be drawn turned to the side, and a turn spun it about the grille instead of about up.
final class SamplerAimPoseTests: XCTestCase {
    private let geometry = DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000)).geometry
    private let tableTop: Float = 0.75

    /// The iPad stands at the -Z side of the table, so a grille aimed at from it faces -Z, a little up.
    private let towardTheIPad = simd_normalize(SIMD3<Float>(0.15, 0.12, -1))

    /// A raycast result as ARKit hands it on a side face: local Y the surface normal, local Z across the face (level).
    private func arkitHit(at position: SIMD3<Float>, normal: SIMD3<Float>) throws -> SpatialTransform {
        let y = simd_normalize(normal)
        let across = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), y))
        let z = simd_length(across) > 0.5 ? across : SIMD3<Float>(0, 0, 1)
        let x = simd_cross(y, z)
        var matrix = simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(position, 1))
        if simd_length(simd_cross(SIMD3<Float>(0, 1, 0), y)) < 0.5 {
            // A level surface: ARKit's turn about up is its own, here 70 degrees.
            matrix = simd_float4x4(simd_quatf(angle: 1.22, axis: SIMD3(0, 1, 0)))
            matrix.columns.3 = SIMD4(position, 1)
        }
        return try SpatialTransform(validating: matrix)
    }

    private func sampler(_ type: String?, transform: SpatialTransform, normal: SIMD3<Float>?, facing: SamplerFacingSource? = nil) -> SamplerAnnotation {
        SamplerAnnotation(id: UUID(), samplerID: "S", samplerType: type, transform: transform,
                          surfaceNormal: normal.map(CodableVector3.init), createdAt: Date(), updatedAt: Date(),
                          provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered,
                                                           detectionMethod: .manual, estimated: false, facing: facing))
    }

    private func aimed(_ type: String?, at point: SIMD3<Float>, normal: SIMD3<Float>) throws -> SamplerAnnotation {
        let stored = try SamplerAimPose.transform(at: point, surfaceNormal: normal)
        return sampler(type, transform: stored, normal: normal)
    }

    private func front(_ plan: SamplerDrawingPlan) -> SIMD3<Float> {
        SIMD3(sin(plan.yawRadians), 0, cos(plan.yawRadians))
    }

    private var level: SIMD3<Float> { simd_normalize(SIMD3(towardTheIPad.x, 0, towardTheIPad.z)) }

    // MARK: Per sampler type

    /// The owner's video: an Apollo on a table, aimed at its grille from the iPad.
    func testAnApolloAimedAtItsGrilleIsDrawnWithItsGrilleOnThePointFacingTheIPad() throws {
        let intake = try XCTUnwrap(SamplerCatalog.description(for: .apollo)).intakePoint
        let point = SIMD3<Float>(0.1, tableTop + intake.y, -0.2)
        let apollo = try aimed("Apollo", at: point, normal: towardTheIPad)
        XCTAssertEqual(apollo.transform.position, point, "the stored position is the aimed point, unchanged")
        for room in [nil, geometry] {
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: apollo, geometry: room))
            XCTAssertLessThan(simd_distance(plan.drawnIntake, point), 1e-5, "the grille is drawn on the aimed point")
            XCTAssertTrue(plan.facingIsSet)
            XCTAssertEqual(simd_dot(front(plan), level), 1, accuracy: 1e-4, "its grille faces the iPad")
        }
        XCTAssertEqual(try XCTUnwrap(SamplerDrawingPlanner.plan(for: apollo, geometry: geometry)).stance, .standingOnSurface)
        // The grille is the intake, on the front of the drawing.
        let grille = try XCTUnwrap(SamplerCatalog.description(for: .apollo)?.parts.first(where: \.isIntake))
        XCTAssertEqual(grille.name, "grille")
        XCTAssertGreaterThan(grille.position.z, 0)
    }

    /// What the raycast's own rotation did: the drawing read ARKit's axis across the grille as the front.
    func testTheRaycastsOwnRotationIsNoFacing() throws {
        let intake = try XCTUnwrap(SamplerCatalog.description(for: .apollo)).intakePoint
        let point = SIMD3<Float>(0.1, tableTop + intake.y, -0.2)
        let raw = try arkitHit(at: point, normal: towardTheIPad)
        let stored = try SamplerAimPose.transform(at: raw.position, surfaceNormal: towardTheIPad)
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: sampler("Apollo", transform: stored, normal: towardTheIPad), geometry: nil))
        XCTAssertEqual(simd_dot(front(plan), level), 1, accuracy: 1e-4)
        XCTAssertEqual(stored.position, raw.position)
        // The stored pose is upright: up stays up.
        let up = stored.simdMatrix.columns.1
        XCTAssertEqual(up.y, 1, accuracy: 1e-5)
    }

    /// An AerosolSense aimed at the white stack on its top: drawn with the top of the stack on the point, upright.
    func testAnAerosolSenseAimedAtItsStackIsDrawnWithTheStackOnThePoint() throws {
        let description = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        XCTAssertEqual(description.intakePoint.y, description.boundingSize.y, accuracy: 1e-4, "the intake is the top of the stack")
        let cap = try XCTUnwrap(description.parts.first(where: \.isIntake))
        XCTAssertEqual(cap.name, "headCap")
        let point = SIMD3<Float>(0.3, tableTop + description.intakePoint.y, 0.1)
        let up = SIMD3<Float>(0, 1, 0)
        let sense = try aimed("AerosolSense", at: point, normal: up)
        XCTAssertEqual(sense.transform.position, point)
        for room in [nil, geometry] {
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: sense, geometry: room))
            XCTAssertLessThan(simd_distance(plan.drawnIntake, point), 1e-5, "the stack is drawn on the aimed point")
        }
        XCTAssertEqual(try XCTUnwrap(SamplerDrawingPlanner.plan(for: sense, geometry: geometry)).stance, .standingOnSurface)
        // Aimed at from above, the stack says nothing about which way the box faces: no facing is claimed.
        XCTAssertFalse(try XCTUnwrap(SamplerDrawingPlanner.plan(for: sense, geometry: nil)).facingIsSet)
        XCTAssertEqual(sense.transform.simdMatrix.columns.1.y, 1, accuracy: 1e-6, "upright")
    }

    /// The OOTA's intake is the filter in the round opening on its front, so it faces the iPad like an Apollo's grille.
    func testAnOOTAAimedAtItsFilterIsDrawnWithItsFilterOnThePointFacingTheIPad() throws {
        let description = try XCTUnwrap(SamplerCatalog.description(for: .oota))
        XCTAssertEqual(try XCTUnwrap(description.parts.first(where: \.isIntake)).name, "filter")
        let point = SIMD3<Float>(-0.4, tableTop + description.intakePoint.y, 0.2)
        let oota = try aimed("OOTA", at: point, normal: towardTheIPad)
        XCTAssertEqual(oota.transform.position, point)
        for room in [nil, geometry] {
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: oota, geometry: room))
            XCTAssertLessThan(simd_distance(plan.drawnIntake, point), 1e-5)
            XCTAssertEqual(simd_dot(front(plan), level), 1, accuracy: 1e-4, "its filter faces the iPad")
        }
    }

    /// Other has no drawing: the plain marker stands at the stored position, which is the aimed point.
    func testOtherKeepsTheAimedPointAndTheMarker() throws {
        let point = SIMD3<Float>(1, 0.9, -1)
        let other = try aimed("SKC", at: point, normal: towardTheIPad)
        XCTAssertEqual(other.transform.position, point)
        XCTAssertNil(SamplerDrawingPlanner.plan(for: other, geometry: geometry))
        let none = try aimed(nil, at: point, normal: SIMD3(0, 1, 0))
        XCTAssertEqual(none.transform.position, point)
    }

    func testNoNormalStoresThePointWithNoFacing() throws {
        let point = SIMD3<Float>(0.2, 1, 0.3)
        let stored = try SamplerAimPose.transform(at: point, surfaceNormal: nil)
        XCTAssertEqual(stored.position, point)
        XCTAssertEqual(stored.simdMatrix, simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(point, 1)))
    }

    // MARK: Move and turn

    func testAMoveKeepsAChosenFacing() throws {
        let chosen = try SamplerDrawingPlanner.transform(for: sampler("Apollo", transform: try SpatialTransform(translation: .zero), normal: nil), facingYawRadians: 1.0)
        let apollo = sampler("Apollo", transform: chosen, normal: SIMD3(0, 1, 0), facing: .setByUser)
        let point = SIMD3<Float>(0.5, 0.82, 0.1)
        let moved = try SamplerAimPose.transform(at: point, surfaceNormal: towardTheIPad, movingFrom: apollo)
        XCTAssertEqual(moved.position, point)
        var after = apollo
        after.transform = moved
        XCTAssertEqual(try XCTUnwrap(SamplerDrawingPlanner.plan(for: after, geometry: nil)).yawRadians, 1.0, accuracy: 1e-5)
    }

    func testAMoveOntoALevelSurfaceKeepsTheWayItIsDrawn() throws {
        let first = try aimed("Apollo", at: SIMD3(0, 0.817, 0), normal: towardTheIPad)
        let point = SIMD3<Float>(0.4, 0.75, 0.2)
        let moved = try SamplerAimPose.transform(at: point, surfaceNormal: SIMD3(0, 1, 0), movingFrom: first)
        var after = first
        after.transform = moved
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: after, geometry: nil))
        XCTAssertEqual(simd_dot(front(plan), level), 1, accuracy: 1e-4)
        // Aimed at another grille, the new grille says which way it faces.
        let regrilled = try SamplerAimPose.transform(at: point, surfaceNormal: SIMD3(1, 0, 0), movingFrom: first)
        after.transform = regrilled
        XCTAssertEqual(try XCTUnwrap(SamplerDrawingPlanner.plan(for: after, geometry: nil)).yawRadians, .pi / 2, accuracy: 1e-4)
    }

    /// A turn of an Apollo aimed at on its grille turns it about up, from the way it faces.
    func testATurnTurnsAboutUpFromTheWayItFaces() throws {
        let apollo = try aimed("Apollo", at: SIMD3(0, 0.817, 0), normal: towardTheIPad)
        let before = try XCTUnwrap(SamplerDrawingPlanner.plan(for: apollo, geometry: nil)).yawRadians
        var turned = apollo
        turned.transform = try SamplerDrawingPlanner.turned(apollo, geometry: nil, radians: .pi / 12)
        XCTAssertEqual(turned.transform.position, apollo.transform.position)
        let after = try XCTUnwrap(SamplerDrawingPlanner.plan(for: turned, geometry: nil)).yawRadians
        XCTAssertEqual(cos(after - before - .pi / 12), 1, accuracy: 1e-5, "15 degrees about up")
        XCTAssertEqual(turned.transform.simdMatrix.columns.1.y, 1, accuracy: 1e-5, "still upright")
        // A sampler saved by an older build with the raycast's own rotation turns from the way it is drawn too.
        let old = sampler("Apollo", transform: try arkitHit(at: SIMD3(0, 0.817, 0), normal: SIMD3(0, 0, -1)), normal: SIMD3(0, 0, -1))
        let oldYaw = try XCTUnwrap(SamplerDrawingPlanner.plan(for: old, geometry: nil)).yawRadians
        var oldTurned = old
        oldTurned.transform = try SamplerDrawingPlanner.turned(old, geometry: nil, radians: .pi / 12)
        let oldAfter = try XCTUnwrap(SamplerDrawingPlanner.plan(for: oldTurned, geometry: nil)).yawRadians
        XCTAssertEqual(cos(oldAfter - oldYaw - .pi / 12), 1, accuracy: 1e-5)
    }
}
