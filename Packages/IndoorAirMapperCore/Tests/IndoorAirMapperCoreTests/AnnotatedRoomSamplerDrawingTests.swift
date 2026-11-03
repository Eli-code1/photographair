import XCTest
import simd
@testable import IndoorAirMapperCore

/// The exported 3D model and the 3D review of the app must show a sampler in the same place.
/// Both ask `SamplerDrawingPlanner`. These tests pin where the sampler is drawn in the file and
/// that it is where the planner, and so the review, puts it.
final class AnnotatedRoomSamplerDrawingTests: XCTestCase {
    private typealias Drawing = AnnotatedRoomSceneBuilder.Drawing
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)

    /// The 8 x 6 x 3 m room with the floor at y = 0 and a table 0.75 m high around (1, 1).
    private func room() throws -> RoomGeometry {
        try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))])
    }

    private func sampler(_ type: String?, at position: SIMD3<Float>, yaw: Float? = nil) throws -> SamplerAnnotation {
        var pose = yaw.map { simd_float4x4(simd_quatf(angle: $0, axis: SIMD3(0, 1, 0))) } ?? matrix_identity_float4x4
        pose.columns.3 = SIMD4(position, 1)
        return SamplerAnnotation(samplerID: "AE-104", samplerType: type, transform: try SpatialTransform(validating: pose), createdAt: date, updatedAt: date, provenance: provenance)
    }

    private func node(for sampler: SamplerAnnotation, geometry: RoomGeometry?) throws -> USDNode {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [sampler]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: annotations, appVersion: "test", exportedAt: date)
        return try XCTUnwrap(scene.children.first { $0.name == "Samplers" }?.children.first)
    }

    private func attribute(_ name: String, of node: USDNode) -> String? {
        node.attributes.first { $0.name == name }?.value
    }

    /// A point of the model (given relative to the center of its base) in the frame of the room.
    private func inRoom(_ point: SIMD3<Float>, of samplerNode: USDNode) throws -> SIMD3<Float> {
        let model = try XCTUnwrap(samplerNode.children.first { $0.name == "Model" })
        let world = samplerNode.transform * model.transform * SIMD4<Float>(point, 1)
        return SIMD3(world.x, world.y, world.z)
    }

    private func description(_ type: String) throws -> SamplerModelDescription {
        try XCTUnwrap(SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: type)))
    }

    // MARK: The file and the review agree

    func testFileDrawsTheSamplerWhereThePlannerPutsItOnATableOnTheFloorAndOnAStand() throws {
        let geometry = try room()
        let cases: [(String, SIMD3<Float>, SamplerDrawingPlan.Stance)] = [
            // Field: marked 3 cm under the table top.
            ("AerosolSense", SIMD3(1, 0.72, 1), .standingOnSurface),
            ("Apollo", SIMD3(1, 0.77, 1), .standingOnSurface),
            // Field: marked 3 cm over the floor.
            ("AerosolSense", SIMD3(-2, 0.03, -1), .standingOnSurface),
            ("Apollo", SIMD3(-2, 1.5, -1), .onStand),
            ("Apollo", SIMD3(1, 1.6, 1), .onStand),
        ]
        for (type, position, stance) in cases {
            let annotation = try sampler(type, at: position)
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: annotation, geometry: geometry))
            XCTAssertEqual(plan.stance, stance, "\(type) at \(position)")
            let drawn = try node(for: annotation, geometry: geometry)
            // On a stand the file draws the device on its tripod, as the review does.
            let model = try XCTUnwrap(SamplerCatalog.description(for: plan, samplerType: type))
            XCTAssertEqual(model.isOnTripod, stance == .onStand && type == "Apollo")

            let base = try inRoom(.zero, of: drawn)
            XCTAssertEqual(base.y, plan.drawnBaseY, accuracy: 1e-5, "\(type) at \(position): base")
            let intake = try inRoom(model.intakePoint, of: drawn)
            XCTAssertEqual(simd_distance(intake, plan.drawnIntake), 0, accuracy: 1e-5, "\(type) at \(position): intake")
            XCTAssertEqual(drawn.transform.columns.3, SIMD4(position, 1), "the recorded position is kept")
            XCTAssertEqual(try XCTUnwrap(drawn.children.first { $0.name == "Position" }).transform, matrix_identity_float4x4)
        }
    }

    func testSamplerMarkedOnATableStandsOnTheTable() throws {
        let drawn = try node(for: try sampler("Apollo", at: SIMD3(1, 0.72, 1)), geometry: try room())
        XCTAssertEqual(try inRoom(.zero, of: drawn).y, 0.75, accuracy: 1e-5)
        XCTAssertEqual(attribute("stance", of: drawn), "standingOnSurface")
        XCTAssertEqual(attribute("standsOn", of: drawn), "Table")
        XCTAssertNil(drawn.children.first { $0.name == "Pole" })
    }

    func testSamplerMarkedOnTheFloorStandsOnTheFloor() throws {
        let drawn = try node(for: try sampler("AerosolSense", at: SIMD3(-2, 0.03, -1)), geometry: try room())
        XCTAssertEqual(try inRoom(.zero, of: drawn).y, 0, accuracy: 1e-5)
        XCTAssertEqual(attribute("standsOn", of: drawn), "floor")
    }

    func testFileTurnsTheSamplerTheWayThePlannerSays() throws {
        let geometry = try room()
        for yaw: Float in [0.5, -2.0, .pi / 2] {
            let annotation = try sampler("Apollo", at: SIMD3(-2, 1.2, -1), yaw: yaw)
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: annotation, geometry: geometry))
            XCTAssertTrue(plan.facingIsSet)
            let drawn = try node(for: annotation, geometry: geometry)
            // The front of the model is its +Z.
            let front = try inRoom(SIMD3(0, 0, 1), of: drawn) - inRoom(.zero, of: drawn)
            XCTAssertEqual(simd_distance(front, SIMD3(sin(plan.yawRadians), 0, cos(plan.yawRadians))), 0, accuracy: 1e-5, "yaw \(yaw)")
            XCTAssertEqual(attribute("facingIs", of: drawn), "recorded")
        }
        let untouched = try node(for: try sampler("Apollo", at: SIMD3(-2, 1.2, -1)), geometry: geometry)
        XCTAssertEqual(attribute("facingIs", of: untouched), "not set, drawn facing the room")
    }

    // MARK: The model

    func testModelIsBuiltFromThePartsOfTheCatalogAtTrueScale() throws {
        let drawn = try node(for: try sampler("Apollo", at: SIMD3(-2, 1.2, -1)), geometry: try room())
        let model = try XCTUnwrap(drawn.children.first { $0.name == "Model" })
        let catalog = try description("Apollo")

        XCTAssertFalse(model.children.isEmpty)
        XCTAssertLessThanOrEqual(model.children.count, catalog.parts.count)
        for part in model.children {
            XCTAssertEqual(part.name, USDAWriter.identifier(part.name))
            XCTAssertNotNil(part.shape, part.name)
            XCTAssertNotNil(part.material, part.name)
        }
        // Every drawn part lies inside the outer size of the device, with a little room for rounding.
        let half = catalog.boundingSize.max() / 2 + 0.02
        for part in model.children {
            let center = SIMD3(part.transform.columns.3.x, part.transform.columns.3.y, part.transform.columns.3.z)
            XCTAssertLessThanOrEqual(abs(center.x), half, part.name)
            XCTAssertLessThanOrEqual(abs(center.z), half, part.name)
            XCTAssertGreaterThanOrEqual(center.y, -0.02, part.name)
            XCTAssertLessThanOrEqual(center.y, catalog.boundingSize.y + 0.02, part.name)
        }
        XCTAssertEqual(attribute("modelIs", of: drawn), "illustration, true to scale, shapes simplified")
    }

    func testSamplerOfATypeWithoutAModelGetsAPlainMarkerAtItsPosition() throws {
        for type in ["Other", "Something new", nil] as [String?] {
            let drawn = try node(for: try sampler(type, at: SIMD3(1, 0.72, 1)), geometry: try room())
            XCTAssertNil(drawn.children.first { $0.name == "Model" })
            let marker = try XCTUnwrap(drawn.children.first { $0.name == "Marker" })
            XCTAssertEqual(marker.shape, .sphere(radius: Drawing.samplerMarkerRadius))
            XCTAssertEqual(marker.transform, matrix_identity_float4x4)
            XCTAssertEqual(attribute("modelIs", of: drawn), "none for this type, a plain marker at the recorded position")
        }
    }

    // MARK: The pole

    func testRaisedSamplerGetsAPoleFromItsBaseDownToWhatIsUnderIt() throws {
        let geometry = try room()
        for (position, surface) in [(SIMD3<Float>(-2, 1.5, -1), Float(0)), (SIMD3<Float>(1.5, 1.6, 1.2), Float(0.75))] {
            let annotation = try sampler("Apollo", at: position)
            let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: annotation, geometry: geometry))
            let drawn = try node(for: annotation, geometry: geometry)
            let pole = try XCTUnwrap(drawn.children.first { $0.name == "Pole" })
            guard case .cylinder(let radius, let height) = pole.shape else { return XCTFail("the pole is a cylinder") }

            XCTAssertEqual(radius, Drawing.samplerPoleRadius)
            XCTAssertEqual(height, plan.drawnBaseY - surface, accuracy: 1e-5)
            let top = drawn.transform * pole.transform * SIMD4<Float>(0, height / 2, 0, 1)
            let bottom = drawn.transform * pole.transform * SIMD4<Float>(0, -height / 2, 0, 1)
            let base = try inRoom(.zero, of: drawn)
            XCTAssertEqual(simd_distance(SIMD3(top.x, top.y, top.z), base), 0, accuracy: 1e-5, "the pole starts under the base")
            XCTAssertEqual(bottom.y, surface, accuracy: 1e-5)
            XCTAssertTrue(pole.attributes.contains(USDAttribute(name: "poleIs", value: "illustration, not recorded")))
        }
    }

    func testWithoutARoomThereIsNoPoleAndTheIntakeIsAtThePosition() throws {
        let annotation = try sampler("Apollo", at: SIMD3(1, 0.72, 1))
        let drawn = try node(for: annotation, geometry: nil)
        XCTAssertNil(drawn.children.first { $0.name == "Pole" })
        XCTAssertEqual(try inRoom(try description("Apollo").intakePoint, of: drawn).y, 0.72, accuracy: 1e-5)
        XCTAssertEqual(attribute("stance", of: drawn), "free")
    }

    // MARK: The file as a whole

    func testFileSaysWhatIsRecordedAndWhatIsDrawn() throws {
        let drawn = try node(for: try sampler("Apollo", at: SIMD3(1, 0.72, 1)), geometry: try room())
        XCTAssertEqual(attribute("positionIs", of: drawn), "recorded")
        XCTAssertEqual(attribute("samplerID", of: drawn), "AE-104")
        XCTAssertTrue(AnnotatedRoomSceneBuilder.documentation.contains("Positions and vent sizes are measured"))
        XCTAssertTrue(AnnotatedRoomSceneBuilder.documentation.contains("the shapes of samplers and furniture are illustrations"))
        XCTAssertTrue(AnnotatedRoomSceneBuilder.documentation.contains("standing on the table or floor"))
    }

    func testApplesToolsAcceptAFileWithModelsAPoleAndAMarker() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [
            try sampler("Apollo", at: SIMD3(1, 0.72, 1), yaw: 0.7),
            // On a tripod: an Apollo (an AerosolSense cannot go on one, guidance version 5).
            try sampler("Apollo", at: SIMD3(-2, 1.5, -1)),
            try sampler("Other", at: SIMD3(2, 1, 2)),
        ]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: try room(), annotations: annotations, appVersion: "test", exportedAt: date)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SamplerDrawingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("room.usdz")
        try USDZArchiveWriter.archive(entries: [.init(path: "room.usda", contents: Data(USDAWriter.text(for: scene).utf8))]).write(to: file)

        let check = try USDToolRunner.run("usdchecker", ["--arkit", file.path])
        XCTAssertEqual(check.status, 0, check.text)
        XCTAssertTrue(check.text.contains("Success"), check.text)
        let tree = try USDToolRunner.run("usdtree", [file.path])
        for prim in ["Model [def Xform]", "Pole [def Cylinder]", "Marker [def Sphere]"] {
            XCTAssertTrue(tree.text.contains(prim), "\(prim) is missing from:\n\(tree.text)")
        }
    }
}
