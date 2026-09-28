import XCTest
import simd
@testable import IndoorAirMapperCore

/// Samplers often stand on tripods. A sampler that is up in the air gets a thin pole down to what
/// is under it, as in the 3D review of the app, so it does not look as if it floated. The pole is
/// an illustration. It is not stored and it says so in the file.
final class AnnotatedRoomSamplerPoleTests: XCTestCase {
    private typealias Drawing = AnnotatedRoomSceneBuilder.Drawing
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
    private let apollo = AnnotatedRoomSceneBuilder.SamplerBody.apollo

    /// The 8 x 6 x 3 m room with the floor at y = 0.
    private func room(objects: [RoomObject] = []) throws -> RoomGeometry {
        try AirflowTestRooms.standardRoom(objects: objects)
    }

    private func samplerNode(at position: SIMD3<Float>, geometry: RoomGeometry?) throws -> USDNode {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [SamplerAnnotation(samplerID: "AE-104", samplerType: "Apollo", transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date, provenance: provenance)]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: annotations, appVersion: "test", exportedAt: date)
        return try XCTUnwrap(scene.children.first { $0.name == "Samplers" }?.children.first)
    }

    /// Top and bottom of the pole in the frame of the room.
    private func ends(of pole: USDNode, in sampler: USDNode) throws -> (top: SIMD3<Float>, bottom: SIMD3<Float>) {
        guard case .cylinder(_, let height) = pole.shape else { throw XCTSkip("the pole is not a cylinder") }
        let pose = sampler.transform * pole.transform
        let top = pose * SIMD4<Float>(0, height / 2, 0, 1)
        let bottom = pose * SIMD4<Float>(0, -height / 2, 0, 1)
        return (SIMD3(top.x, top.y, top.z), SIMD3(bottom.x, bottom.y, bottom.z))
    }

    func testRaisedSamplerGetsAPoleFromItsBodyDownToTheFloor() throws {
        let sampler = try samplerNode(at: SIMD3(1, 1.5, 1), geometry: try room())
        let pole = try XCTUnwrap(sampler.children.first { $0.name == "Pole" })

        let (top, bottom) = try ends(of: pole, in: sampler)
        XCTAssertEqual(simd_distance(top, SIMD3(1, 1.5 - apollo.y, 1)), 0, accuracy: 1e-5, "the pole starts under the body")
        XCTAssertEqual(simd_distance(bottom, SIMD3(1, 0, 1)), 0, accuracy: 1e-5, "the pole ends on the floor")
        guard case .cylinder(let radius, _) = pole.shape else { return XCTFail("the pole is a cylinder") }
        XCTAssertEqual(radius, Drawing.samplerPoleRadius)
    }

    func testPoleEndsOnTheTableUnderTheSampler() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))
        let sampler = try samplerNode(at: SIMD3(1.5, 1.6, 1.2), geometry: try room(objects: [table]))
        let pole = try XCTUnwrap(sampler.children.first { $0.name == "Pole" })

        let (_, bottom) = try ends(of: pole, in: sampler)
        XCTAssertEqual(simd_distance(bottom, SIMD3(1.5, 0.75, 1.2)), 0, accuracy: 1e-5)
    }

    func testPoleSeesATableThatIsTurned() throws {
        // A table 1.6 m long and 0.4 m deep, turned by a quarter turn. Its long side now runs along Z.
        var pose = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)))
        pose.columns.3 = SIMD4(0, 0.375, 0, 1)
        let table = RoomObject(category: "table", transform: try SpatialTransform(validating: pose), dimensions: CodableVector3(x: 1.6, y: 0.75, z: 0.4))
        let geometry = try room(objects: [table])

        let over = try samplerNode(at: SIMD3(0, 1.6, 0.7), geometry: geometry)
        XCTAssertEqual(try ends(of: try XCTUnwrap(over.children.first { $0.name == "Pole" }), in: over).bottom.y, 0.75, accuracy: 1e-5)

        let beside = try samplerNode(at: SIMD3(0.7, 1.6, 0), geometry: geometry)
        XCTAssertEqual(try ends(of: try XCTUnwrap(beside.children.first { $0.name == "Pole" }), in: beside).bottom.y, 0, accuracy: 1e-5)
    }

    func testSamplerThatStandsOnSomethingHasNoPole() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))
        let geometry = try room(objects: [table])
        // The body of the sampler ends on the table top, or within the smallest gap above it.
        for gap: Float in [0, Drawing.smallestSamplerPoleMeters * 0.9] {
            let sampler = try samplerNode(at: SIMD3(1, 0.75 + apollo.y + gap, 1), geometry: geometry)
            XCTAssertNil(sampler.children.first { $0.name == "Pole" }, "gap \(gap)")
        }
        let raised = try samplerNode(at: SIMD3(1, 0.75 + apollo.y + Drawing.smallestSamplerPoleMeters * 1.1, 1), geometry: geometry)
        XCTAssertNotNil(raised.children.first { $0.name == "Pole" })
    }

    func testSamplerWhoseBodyReachesIntoTheTableIsLeftWhereItIs() throws {
        // Marked on the table top itself: the body hangs into the table. The position is what
        // was recorded, so the sampler is not moved. A pole from inside the table down to the
        // floor would show something that is not there, so none is drawn.
        let table = try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))
        let sampler = try samplerNode(at: SIMD3(1, 0.76, 1), geometry: try room(objects: [table]))

        XCTAssertEqual(sampler.transform.columns.3, SIMD4(1, 0.76, 1, 1))
        XCTAssertNil(sampler.children.first { $0.name == "Pole" })
    }

    func testNoPoleWithoutARoomOrBelowTheFloor() throws {
        XCTAssertNil(try samplerNode(at: SIMD3(1, 1.5, 1), geometry: nil).children.first { $0.name == "Pole" })
        XCTAssertNil(try samplerNode(at: SIMD3(1, 1.5, 1), geometry: RoomGeometry(source: .fixture, capturedAt: date)).children.first { $0.name == "Pole" })
        XCTAssertNil(try samplerNode(at: SIMD3(1, -0.5, 1), geometry: try room()).children.first { $0.name == "Pole" })
    }

    func testPoleSaysThatItIsAnIllustrationAndLeavesTheRestAsItWas() throws {
        let sampler = try samplerNode(at: SIMD3(1, 1.5, 1), geometry: try room())
        let pole = try XCTUnwrap(sampler.children.first { $0.name == "Pole" })

        XCTAssertTrue(pole.attributes.contains(USDAttribute(name: "poleIs", value: "illustration, not recorded")))
        XCTAssertTrue(sampler.attributes.contains(USDAttribute(name: "positionIs", value: "recorded")))
        XCTAssertEqual(sampler.children.map(\.name), ["Position", "Body", "Pole"])
        XCTAssertEqual(sampler.children[0].transform, matrix_identity_float4x4, "the marker stays exactly at the recorded position")
        XCTAssertTrue(AnnotatedRoomSceneBuilder.documentation.contains("poles under raised samplers are illustrations"))
    }

    func testApplesToolsAcceptAFileWithAPole() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [SamplerAnnotation(samplerID: "AE-104", samplerType: "Apollo", transform: try SpatialTransform(translation: SIMD3(1, 1.5, 1)), createdAt: date, updatedAt: date, provenance: provenance)]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: try room(), annotations: annotations, appVersion: "test", exportedAt: date)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SamplerPoleTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("room.usdz")
        try USDZArchiveWriter.archive(entries: [.init(path: "room.usda", contents: Data(USDAWriter.text(for: scene).utf8))]).write(to: file)

        let check = try USDToolRunner.run("usdchecker", ["--arkit", file.path])
        XCTAssertEqual(check.status, 0, check.text)
        let tree = try USDToolRunner.run("usdtree", [file.path])
        XCTAssertTrue(tree.text.contains("Pole [def Cylinder]"), tree.text)
    }
}
