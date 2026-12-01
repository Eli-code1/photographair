import XCTest
import simd
@testable import IndoorAirMapperCore

/// Review of task 105: a sampler hung on a wall was drawn as if it stood on a tripod. The planner never
/// looked at the surface it hangs on, so the list said "on a tripod", the inspector "Stands on: Tripod",
/// and the 3D export drew a pole from the floor. On a wall a sampler has no stand and no pole, and its
/// back is against the wall. The standard room is 8 m (X) by 6 m (Z) by 3 m, centered on the origin, so
/// the wall at x = 4 faces -X.
final class SamplerOnAWallTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let english = Locale(identifier: "en_US")
    private let provenance = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
    private let intoRoom = SIMD3<Float>(-1, 0, 0)

    private func room() throws -> RoomGeometry { try AirflowTestRooms.standardRoom() }

    /// Placed in Review in 3D by a tap on the wall at x = 4, 1.4 m up, as `RoomModelPlacement` stores it.
    private func hungOnTheWall(_ type: String) throws -> SamplerAnnotation {
        let hit = RoomModelHit(position: SIMD3(4, 1.4, 0), normal: intoRoom, target: .surface(kind: .wall, id: UUID()), distance: 2)
        let placement = RoomModelPlacement(hit: hit, kind: .sampler(type: type), geometry: try room())
        return SamplerAnnotation(samplerID: "W-1", samplerType: type, transform: try placement.transform(), surfaceNormal: CodableVector3(placement.normal),
                                 createdAt: date, updatedAt: date, provenance: provenance)
    }

    private func node(for sampler: SamplerAnnotation) throws -> USDNode {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [sampler]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: try room(), annotations: annotations, appVersion: "test", exportedAt: date)
        return try XCTUnwrap(scene.children.first { $0.name == "Samplers" }?.children.first)
    }

    func testASamplerOnAWallHasNoStandAndNoPoleWithItsBackOnTheWall() throws {
        for type in ["Apollo", "AerosolSense", "OOTA"] {
            let sampler = try hungOnTheWall(type)
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: sampler, geometry: try room()), type)
            XCTAssertEqual(plan.stance, .onWall, type)
            XCTAssertFalse(plan.drawsStand, type)
            XCTAssertEqual(plan.raiseMeters, 0, accuracy: 1e-6, "\(type): drawn where it was stored")
            XCTAssertNil(SamplerDrawingPlanner.note(for: plan), "\(type): no note about floating or being set down")
            let description = try XCTUnwrap(SamplerCatalog.description(for: plan, samplerType: type))
            XCTAssertFalse(description.isOnTripod, type)

            // The file: no pole, the stance says so, and the back of the model is on the wall (an AerosolSense's back
            // block, behind its body, task 148).
            let drawn = try node(for: sampler)
            XCTAssertFalse(drawn.children.contains { $0.name == "Pole" }, type)
            XCTAssertEqual(drawn.attributes.first { $0.name == "stance" }?.value, "onWall", type)
            let model = try XCTUnwrap(drawn.children.first { $0.name == "Model" })
            let body = try XCTUnwrap(description.parts.first { $0.name == "body" })
            let back = SIMD3<Float>(0, body.position.y, SamplerCatalog.boundingBox(of: description.parts).min.z)
            let inRoom = drawn.transform * model.transform * SIMD4<Float>(back, 1)
            XCTAssertEqual(inRoom.x, 4, accuracy: 0.002, "\(type): the back of the model is on the wall")

            // The screens say it is on the wall, never on a tripod.
            let line = ReviewListText.samplerLine(type: type, plan: plan, heightAboveFloorMeters: nil, locale: english)
            XCTAssertTrue(line.hasPrefix("\(type), on the wall, "), line)
            let metrics = SamplerMetrics(heightAboveFloorMeters: nil, nearestVentMeters: nil, nearestSupplyMeters: nil, nearestReturnMeters: nil, nearestWallMeters: nil, nearestDoorMeters: nil)
            let rows = ReviewInspectorFormatter.samplerRows(sampler, metrics: metrics, plan: plan, locale: english)
            XCTAssertEqual(rows.first { $0.label == ReviewInspectorFormatter.standsOnLabel }?.value, "Wall", type)
        }
    }

    /// A sampler aimed at from the front in the middle of the room has a sideways surface too (the face
    /// that was aimed at), but nothing is behind it: it is still on a tripod, as before.
    func testAnAimAtTheFrontInTheMiddleOfTheRoomStaysOnATripod() throws {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4(0, 1.2, 0, 1)
        let sampler = SamplerAnnotation(samplerID: "T-1", samplerType: "Apollo", transform: try SpatialTransform(validating: pose), surfaceNormal: CodableVector3(SIMD3(0, 0, 1)),
                                        createdAt: date, updatedAt: date, provenance: provenance)
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: sampler, geometry: try room()))
        XCTAssertEqual(plan.stance, .onStand)
        XCTAssertTrue(plan.drawsStand)
    }

    /// An Apollo standing on the floor against the wall, aimed at from the front: its base is on the
    /// floor, so it stands there, wall or no wall.
    func testASamplerStandingAgainstAWallStillStandsOnTheSurface() throws {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4(4 - 0.05875, 0.067, 0, 1)
        let sampler = SamplerAnnotation(samplerID: "F-1", samplerType: "Apollo", transform: try SpatialTransform(validating: pose), surfaceNormal: CodableVector3(intoRoom),
                                        createdAt: date, updatedAt: date, provenance: provenance)
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: sampler, geometry: try room()))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.support?.name, "floor")
    }
}
