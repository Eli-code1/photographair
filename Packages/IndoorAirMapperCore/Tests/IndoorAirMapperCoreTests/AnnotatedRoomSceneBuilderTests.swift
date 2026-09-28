import XCTest
import simd
@testable import IndoorAirMapperCore

final class AnnotatedRoomSceneBuilderTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)

    private func room(_ name: String = "Room 214") -> RoomRecord {
        RoomRecord(projectID: UUID(), name: name, createdAt: date, updatedAt: date)
    }

    private func sampler(_ id: String, type: String?, at position: SIMD3<Float>) throws -> SamplerAnnotation {
        SamplerAnnotation(samplerID: id, samplerType: type, transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date, provenance: provenance)
    }

    private func vent(_ type: HVACType, at position: SIMD3<Float>, width: Double?, height: Double?) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type,
            transform: try SpatialTransform.planeAligned(center: position, normal: SIMD3(0, -1, 0)),
            widthMeters: width, heightMeters: height,
            detectionMethod: .manual, userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance
        )
    }

    private func scene(geometry: RoomGeometry? = nil, annotations: RoomAnnotations, room: RoomRecord? = nil) -> USDScene {
        AnnotatedRoomSceneBuilder.scene(room: room ?? self.room(), geometry: geometry, annotations: annotations, appVersion: "1.0-test", exportedAt: date)
    }

    private func group(_ name: String, in scene: USDScene) -> [USDNode] {
        scene.children.first { $0.name == name }?.children ?? []
    }

    private func position(of node: USDNode) -> SIMD3<Float> {
        SIMD3(node.transform.columns.3.x, node.transform.columns.3.y, node.transform.columns.3.z)
    }

    private func allNodes(_ scene: USDScene) -> [USDNode] {
        func flatten(_ node: USDNode) -> [USDNode] { [node] + node.children.flatMap(flatten) }
        return scene.children.flatMap(flatten)
    }

    // MARK: The room

    func testRoomIsDrawnFromTheSurfacesAndObjectsOfTheScan() throws {
        let geometry = try XCTUnwrap(try AirflowTestRooms.classroomInput().geometry)
        let built = scene(geometry: geometry, annotations: RoomAnnotations(roomID: UUID()))

        let structure = group("Structure", in: built)
        XCTAssertEqual(structure.map(\.name), ["Wall_1", "Wall_2", "Wall_3", "Wall_4", "Floor_1", "Door_1", "Window_1"])
        XCTAssertEqual(structure.map(\.transform), geometry.surfaces.map(\.transform.simdMatrix), "every surface keeps the pose of the scan")
        XCTAssertEqual(structure[0].shape, .rectangle(width: 9, height: 3))
        XCTAssertEqual(structure[0].material?.opacity, AnnotatedRoomSceneBuilder.Drawing.wallOpacity, "walls are see-through")
        XCTAssertEqual(structure[5].shape, .box(size: SIMD3(0.9, 2.0, AnnotatedRoomSceneBuilder.Drawing.panelThickness), center: .zero))
        XCTAssertTrue(structure[5].attributes.contains(USDAttribute(name: "doorIsOpen", value: "true")))

        let furniture = group("Furniture", in: built)
        XCTAssertEqual(furniture.map(\.name), ["Object_1", "Object_2", "Object_3", "Object_4"])
        XCTAssertEqual(furniture.map(\.displayName), ["table", "table", "storage", "chair"])
        XCTAssertEqual(furniture[2].shape, .box(size: SIMD3(0.6, 2.0, 1.2), center: .zero))
        XCTAssertEqual(position(of: furniture[2]), SIMD3(-4.1, 1.0, -2.5))
    }

    func testSurfacesAndObjectsWithoutASizeAreLeftOut() throws {
        let geometry = RoomGeometry(
            source: .fixture,
            surfaces: [
                RoomSurface(kind: .wall, transform: .identity, dimensions: CodableVector3(x: 0, y: 3, z: 0)),
                RoomSurface(kind: .wall, transform: .identity, dimensions: CodableVector3(x: .nan, y: 3, z: 0)),
                RoomSurface(kind: .wall, transform: .identity, dimensions: CodableVector3(x: 4, y: 3, z: 0)),
            ],
            objects: [RoomObject(category: "table", transform: .identity, dimensions: CodableVector3(x: 1, y: 0, z: 1))],
            capturedAt: date
        )
        let built = scene(geometry: geometry, annotations: RoomAnnotations(roomID: UUID()))
        XCTAssertEqual(group("Structure", in: built).map(\.name), ["Wall_1"])
        XCTAssertTrue(group("Furniture", in: built).isEmpty)
    }

    // MARK: Samplers

    func testSamplerIsAtItsRecordedPositionWithTheBodyBelowIt() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [try sampler("AE-104", type: "Apollo", at: SIMD3(0.5, 1.2, -1))]
        let node = try XCTUnwrap(group("Samplers", in: scene(annotations: annotations)).first)

        XCTAssertEqual(node.name, "Sampler_1")
        XCTAssertEqual(node.displayName, "AE-104")
        XCTAssertEqual(position(of: node), SIMD3(0.5, 1.2, -1))
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "samplerID", value: "AE-104")))
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "samplerType", value: "Apollo")))
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "bodyIs", value: "illustration")))

        let marker = try XCTUnwrap(node.children.first { $0.name == "Position" })
        XCTAssertEqual(marker.shape, .sphere(radius: AnnotatedRoomSceneBuilder.Drawing.samplerPositionRadius))
        XCTAssertEqual(marker.transform, matrix_identity_float4x4, "the marker is exactly at the recorded position")

        let body = try XCTUnwrap(node.children.first { $0.name == "Body" })
        let size = SIMD3<Float>(0.1105, 0.119, 0.0635)
        XCTAssertEqual(body.shape, .box(size: size, center: SIMD3(0, -size.y / 2, 0)), "the top of the body is at the recorded position")
    }

    func testBodySizeFollowsTheTypeOfTheSampler() {
        typealias Body = AnnotatedRoomSceneBuilder.SamplerBody
        XCTAssertEqual(Body.size(forType: "Apollo"), SIMD3(0.1105, 0.119, 0.0635))
        XCTAssertEqual(Body.size(forType: "InBio APOLLO v2"), Body.apollo)
        XCTAssertEqual(Body.size(forType: "AerosolSense"), SIMD3(0.356, 0.368, 0.330))
        XCTAssertEqual(Body.size(forType: "aerosolsense 2900"), Body.aerosolSense)
        XCTAssertEqual(Body.size(forType: "Other"), Body.other)
        XCTAssertEqual(Body.size(forType: nil), Body.other)
    }

    // MARK: Vents

    func testVentKeepsItsRecordedPoseAndSizeAndIsColoredByType() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        let supply = try vent(.supply, at: SIMD3(1, 3, -2), width: 0.61, height: 0.305)
        annotations.hvac = [supply, try vent(.returnAir, at: SIMD3(-1, 3, 1), width: 0.6, height: 0.6), try vent(.exhaust, at: SIMD3(0, 3, 0), width: 0.2, height: 0.2)]
        let vents = group("Vents", in: scene(annotations: annotations))

        XCTAssertEqual(vents.map(\.name), ["Vent_1", "Vent_2", "Vent_3"])
        XCTAssertEqual(vents.map(\.displayName), ["Supply vent 1", "Return vent 2", "Exhaust vent 3"])
        XCTAssertEqual(vents[0].transform, supply.transform.simdMatrix)
        let thickness = AnnotatedRoomSceneBuilder.Drawing.ventThickness
        XCTAssertEqual(vents[0].children.first?.shape, .box(size: SIMD3(0.61, 0.305, thickness), center: SIMD3(0, 0, thickness / 2)))
        XCTAssertEqual(vents.compactMap { $0.children.first?.material?.name }, ["SupplyVent", "ReturnVent", "ExhaustVent"])
        XCTAssertTrue(vents[0].attributes.contains(USDAttribute(name: "sizeIs", value: "recorded")))
        XCTAssertTrue(vents[0].attributes.contains(USDAttribute(name: "type", value: "supply")))
    }

    func testVentWithoutARecordedSizeSaysThatItsSizeIsAStandIn() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.hvac = [try vent(.unknown, at: SIMD3(1, 3, -2), width: nil, height: 0.4), try vent(.supply, at: SIMD3(2, 3, -2), width: .nan, height: -1)]
        let vents = group("Vents", in: scene(annotations: annotations))

        let side = AnnotatedRoomSceneBuilder.Drawing.standInVentSide
        let thickness = AnnotatedRoomSceneBuilder.Drawing.ventThickness
        XCTAssertEqual(vents[0].children.first?.shape, .box(size: SIMD3(side, 0.4, thickness), center: SIMD3(0, 0, thickness / 2)))
        XCTAssertEqual(vents[1].children.first?.shape, .box(size: SIMD3(side, side, thickness), center: SIMD3(0, 0, thickness / 2)))
        for vent in vents {
            XCTAssertTrue(vent.attributes.contains(USDAttribute(name: "sizeIs", value: "stand-in, no size was recorded")))
        }
    }

    // MARK: Reference points and measurements

    func testMeasurementRunsFromOneRecordedEndToTheOther() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        let a = SIMD3<Float>(1, 0.5, -2)
        let b = SIMD3<Float>(1, 2.5, 1)
        annotations.measurements = [MeasurementAnnotation(label: "Door to vent", pointA: CodableVector3(a), pointB: CodableVector3(b), createdAt: date, provenance: provenance)]
        let node = try XCTUnwrap(group("Measurements", in: scene(annotations: annotations)).first)

        XCTAssertEqual(node.displayName, "Door to vent")
        let line = try XCTUnwrap(node.children.first { $0.name == "Line" })
        guard case .cylinder(_, let height) = line.shape else { return XCTFail("the line is a cylinder") }
        XCTAssertEqual(height, simd_distance(a, b), accuracy: 1e-5)
        // The two ends of a cylinder along local Y, put through the pose of the line.
        let top = line.transform * SIMD4<Float>(0, height / 2, 0, 1)
        let bottom = line.transform * SIMD4<Float>(0, -height / 2, 0, 1)
        XCTAssertEqual(simd_distance(SIMD3(top.x, top.y, top.z), b), 0, accuracy: 1e-5)
        XCTAssertEqual(simd_distance(SIMD3(bottom.x, bottom.y, bottom.z), a), 0, accuracy: 1e-5)
        XCTAssertEqual(line.transform.determinant, 1, accuracy: 1e-5, "a turn, not a mirror or a stretch")
        XCTAssertEqual(node.children.filter { $0.name.hasPrefix("End") }.map(position), [a, b])
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "distanceMeters", value: USDAWriter.number(simd_distance(a, b)))))
    }

    func testMeasurementInEveryDirectionHasAProperPose() throws {
        for direction in [SIMD3<Float>(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0.99, 0.1, 0)] {
            var annotations = RoomAnnotations(roomID: UUID())
            annotations.measurements = [MeasurementAnnotation(pointA: CodableVector3(SIMD3<Float>(0, 0, 0)), pointB: CodableVector3(direction), createdAt: date, provenance: provenance)]
            let line = try XCTUnwrap(group("Measurements", in: scene(annotations: annotations)).first?.children.first { $0.name == "Line" })
            XCTAssertEqual(line.transform.determinant, 1, accuracy: 1e-4, "\(direction)")
            let values = (0..<4).flatMap { column in (0..<4).map { row in line.transform[column][row] } }
            XCTAssertTrue(values.allSatisfy(\.isFinite), "\(direction)")
        }
    }

    func testMeasurementWithoutLengthIsLeftOut() {
        var annotations = RoomAnnotations(roomID: UUID())
        let point = CodableVector3(SIMD3<Float>(1, 1, 1))
        annotations.measurements = [MeasurementAnnotation(pointA: point, pointB: point, createdAt: date, provenance: provenance)]
        XCTAssertTrue(group("Measurements", in: scene(annotations: annotations)).isEmpty)
    }

    func testReferencePointIsABallAtItsRecordedPosition() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.referencePoints = [ReferencePointAnnotation(label: "Door corner", transform: try SpatialTransform(translation: SIMD3(1, 0, 1)), createdAt: date, provenance: provenance)]
        let node = try XCTUnwrap(group("ReferencePoints", in: scene(annotations: annotations)).first)
        XCTAssertEqual(node.name, "ReferencePoint_1")
        XCTAssertEqual(node.displayName, "Door corner")
        XCTAssertEqual(position(of: node), SIMD3(1, 0, 1))
    }

    // MARK: The file as a whole

    func testTextTheUserTypedNeverBecomesAName() throws {
        let hostile = "AE \"1\" </Room>\n{ def }"
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [try sampler(hostile, type: hostile, at: SIMD3(0, 1, 0))]
        annotations.referencePoints = [ReferencePointAnnotation(label: hostile, transform: .identity, createdAt: date, provenance: provenance)]
        annotations.measurements = [MeasurementAnnotation(label: hostile, pointA: CodableVector3(SIMD3<Float>(0, 0, 0)), pointB: CodableVector3(SIMD3<Float>(1, 0, 0)), createdAt: date, provenance: provenance)]
        let built = scene(annotations: annotations, room: room(hostile))

        for node in allNodes(built) {
            XCTAssertEqual(node.name, USDAWriter.identifier(node.name), "\(node.name) is not a plain name")
            XCTAssertFalse(node.name.contains("AE"), "\(node.name) carries text the user typed")
        }
        XCTAssertEqual(built.rootName, "Room")
        XCTAssertEqual(built.displayName, hostile)
    }

    func testFileSaysWhatItIsAndHowFarToTrustIt() {
        let built = scene(annotations: RoomAnnotations(roomID: UUID()))
        let facts = Dictionary(uniqueKeysWithValues: built.layerData.map { ($0.name, $0.value) })
        XCTAssertEqual(facts["creator"], AppIdentity.name)
        XCTAssertTrue(built.documentation.hasPrefix("Made by \(AppIdentity.name)."))
        XCTAssertTrue(built.documentation.contains("Positions and vent sizes are measured"))
        XCTAssertTrue(built.documentation.contains("the shapes of samplers and furniture are illustrations"))
        XCTAssertEqual(facts["appVersion"], "1.0-test")
        XCTAssertEqual(facts["coordinateUnits"], "meters")
        XCTAssertEqual(facts["roomName"], "Room 214")
        XCTAssertEqual(facts["roomSource"], "none, the room has no scan")
        XCTAssertEqual(facts["samplerAndFurnitureShapes"], "illustrations")
        for phrase in ["meters", "+Y up", "illustrations", "no airflow information"] {
            XCTAssertTrue(built.documentation.contains(phrase), phrase)
        }
        XCTAssertFalse(built.documentation.contains("\u{2014}"))
    }

    func testNoAirflowAndNoPhotosAreDrawn() throws {
        let input = try AirflowTestRooms.classroomInput()
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.hvac = input.hvac
        annotations.photos = [PhotoAnnotation(roomID: UUID(), relativePath: "photos/001.heic", category: .hvac, note: nil, capturedAt: date, cameraTransform: nil)]
        let built = scene(geometry: input.geometry, annotations: annotations)

        XCTAssertEqual(Set(built.children.map(\.name)), ["Structure", "Furniture", "Vents"])
        let text = USDAWriter.text(for: built).lowercased()
        for word in ["airflow:", "streamline", "arrow", "velocity", "cfm", "photo"] {
            XCTAssertFalse(text.contains(word), word)
        }
    }

    func testEmptyGroupsAreLeftOutAndAnEmptyRoomHasNoGroups() throws {
        let empty = RoomAnnotations(roomID: UUID())
        XCTAssertTrue(scene(annotations: empty).children.isEmpty)
        XCTAssertTrue(scene(geometry: RoomGeometry(source: .fixture, capturedAt: date), annotations: empty).children.isEmpty)

        var placed = empty
        placed.samplers = [try sampler("AE-104", type: nil, at: .zero)]
        XCTAssertEqual(scene(annotations: placed).children.map(\.name), ["Samplers"])
        XCTAssertEqual(scene(geometry: try PersistenceFixtures.geometry(), annotations: empty).children.map(\.name), ["Structure"])
    }
}
