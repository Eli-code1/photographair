import XCTest
import simd
@testable import IndoorAirMapperCore

/// In rooms from the field every sampler that was placed by aiming lies on the surface it stands
/// on: 3 cm under a table top, 2 cm over it, 2 cm over the floor. Drawn with its top at that
/// position, the body is inside the table or under the floor and cannot be seen. So a body that
/// would reach into what is under it is drawn standing on it. The recorded position is kept.
final class AnnotatedRoomSamplerStandingTests: XCTestCase {
    private typealias Drawing = AnnotatedRoomSceneBuilder.Drawing
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
    private let apollo = AnnotatedRoomSceneBuilder.SamplerBody.apollo
    private let aerosolSense = AnnotatedRoomSceneBuilder.SamplerBody.aerosolSense

    /// The 8 x 6 x 3 m room with the floor at y = 0 and a table 0.75 m high around (1, 1).
    private func room() throws -> RoomGeometry {
        try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))])
    }

    private func samplerNode(_ type: String, at position: SIMD3<Float>, geometry: RoomGeometry?) throws -> USDNode {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [SamplerAnnotation(samplerID: "AE-104", samplerType: type, transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date, provenance: provenance)]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: annotations, appVersion: "test", exportedAt: date)
        return try XCTUnwrap(scene.children.first { $0.name == "Samplers" }?.children.first)
    }

    /// Lowest and highest point of the body in the frame of the room.
    private func bodySpan(of sampler: USDNode) throws -> (bottom: Float, top: Float) {
        let body = try XCTUnwrap(sampler.children.first { $0.name == "Body" })
        guard case .box(let size, let center) = body.shape else { throw XCTSkip("the body is not a box") }
        let y = sampler.transform.columns.3.y + body.transform.columns.3.y + center.y
        return (y - size.y / 2, y + size.y / 2)
    }

    private func attribute(_ name: String, of node: USDNode) -> String? {
        node.attributes.first { $0.name == name }?.value
    }

    func testSamplerRecordedJustUnderATableTopStandsOnTheTable() throws {
        // Field: AerosolSense 3 cm under the table top, Apollo 4 cm under it.
        let sampler = try samplerNode("Apollo", at: SIMD3(1, 0.72, 1), geometry: try room())

        let span = try bodySpan(of: sampler)
        XCTAssertEqual(span.bottom, 0.75, accuracy: 1e-5)
        XCTAssertEqual(span.top, 0.75 + apollo.y, accuracy: 1e-5)
        XCTAssertEqual(sampler.transform.columns.3, SIMD4(1, 0.72, 1, 1), "the recorded position is kept")
        XCTAssertEqual(try XCTUnwrap(sampler.children.first { $0.name == "Position" }).transform, matrix_identity_float4x4)
        XCTAssertNil(sampler.children.first { $0.name == "Pole" })
    }

    func testSamplerRecordedJustOverATableTopStandsOnTheTable() throws {
        let sampler = try samplerNode("Apollo", at: SIMD3(1, 0.77, 1), geometry: try room())
        XCTAssertEqual(try bodySpan(of: sampler).bottom, 0.75, accuracy: 1e-5)
    }

    func testSamplerRecordedOnTheFloorStandsOnTheFloor() throws {
        // Field: AerosolSense 3 cm over the floor. With its top there, it would be under the floor.
        let sampler = try samplerNode("AerosolSense", at: SIMD3(-2, 0.03, -1), geometry: try room())

        let span = try bodySpan(of: sampler)
        XCTAssertEqual(span.bottom, 0, accuracy: 1e-5)
        XCTAssertEqual(span.top, aerosolSense.y, accuracy: 1e-5)
    }

    func testSamplerRecordedAtItsTopOnATableStaysAsRecorded() throws {
        // Marked at the top of a device that stands on the table: the body fits between.
        let sampler = try samplerNode("Apollo", at: SIMD3(1, 0.75 + apollo.y, 1), geometry: try room())

        let span = try bodySpan(of: sampler)
        XCTAssertEqual(span.top, 0.75 + apollo.y, accuracy: 1e-5)
        XCTAssertEqual(span.bottom, 0.75, accuracy: 1e-5)
        XCTAssertEqual(attribute("bodyIs", of: sampler), "illustration")
    }

    func testRaisedSamplerStillHangsUnderItsPositionWithAPole() throws {
        let sampler = try samplerNode("Apollo", at: SIMD3(-2, 1.5, -1), geometry: try room())

        let span = try bodySpan(of: sampler)
        XCTAssertEqual(span.top, 1.5, accuracy: 1e-5)
        XCTAssertEqual(span.bottom, 1.5 - apollo.y, accuracy: 1e-5)
        XCTAssertNotNil(sampler.children.first { $0.name == "Pole" })
        XCTAssertEqual(attribute("bodyIs", of: sampler), "illustration")
    }

    func testSamplerFarUnderATableTopIsNotLiftedOntoIt() throws {
        // Under the table, 40 cm below its top: it stands on the floor, not on the table.
        let sampler = try samplerNode("Apollo", at: SIMD3(1, 0.35, 1), geometry: try room())
        XCTAssertLessThan(try bodySpan(of: sampler).top, 0.75)
    }

    func testWithoutARoomTheBodyHangsUnderThePosition() throws {
        let sampler = try samplerNode("Apollo", at: SIMD3(1, 0.72, 1), geometry: nil)
        XCTAssertEqual(try bodySpan(of: sampler).top, 0.72, accuracy: 1e-5)
    }

    func testFileSaysWhenABodyWasDrawnStandingOnTheSurface() throws {
        let sampler = try samplerNode("Apollo", at: SIMD3(1, 0.72, 1), geometry: try room())
        XCTAssertEqual(attribute("bodyIs", of: sampler), "illustration, drawn standing on the surface under the recorded position")
        XCTAssertEqual(attribute("positionIs", of: sampler), "recorded")
    }

    func testPositionCanBeSeenThroughTheBody() {
        // A body that stands on the surface has the recorded position inside it.
        XCTAssertLessThan(AnnotatedRoomSceneBuilder.Materials.samplerBody.opacity, 1)
    }
}
