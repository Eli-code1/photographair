import XCTest
import simd
#if canImport(ModelIO)
import ModelIO
#endif
@testable import IndoorAirMapperCore

/// Task 124: the owner asked whether "3D Models With Samplers and Vents" really holds the samplers and vents. These
/// tests run the export the Export screen runs (`AnnotatedRoomModelExportService` on a project store on disk), then
/// open the .usdz it wrote with Apple's own reader, Model I/O, and not with any code of this package. They find the
/// room, and every sampler, vent, reference point, and measurement end at its recorded position.
final class AnnotatedRoomModelFileReadBackTests: ProjectStoreTestCase {
    /// About 1 cm, as the owner asked.
    private let tolerance: Float = 0.01

    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)

    private func export(_ store: ProjectStore, projectID: UUID) async throws -> RoomModelExportResult {
        var service = AnnotatedRoomModelExportService(store: store, outputDirectory: root.appendingPathComponent("ModelExports", isDirectory: true), appVersion: "1.0-test")
        service.stagingRoot = root.appendingPathComponent("Staging", isDirectory: true)
        return try await service.exportModels(projectID: projectID)
    }

    /// The classroom of the airflow tests (9 x 7 x 3 m, a door, a window, four pieces of furniture, four vents, two
    /// on the ceiling, one on the ceiling with a measured normal, one on a wall), with three samplers of three kinds:
    /// one on a table, one on the floor, one of a type the app has no model of. Plus a reference point and a
    /// measurement, because the 3D model screen says the file holds them too.
    private func fillClassroom(_ room: RoomRecord, projectID: UUID, in store: ProjectStore) async throws -> RoomAnnotations {
        let input = try AirflowTestRooms.classroomInput()
        try await store.saveGeometry(try XCTUnwrap(input.geometry), projectID: projectID, roomID: room.id)
        var annotations = RoomAnnotations(roomID: room.id)
        var onTable = try PersistenceFixtures.sampler("AE-104", at: SIMD3(-2, 0.95, 0))
        onTable.samplerType = "Apollo"
        let onFloor = try PersistenceFixtures.sampler("AE-105", at: SIMD3(3, 1.2, 2))
        var unknownType = try PersistenceFixtures.sampler("AE-106", at: SIMD3(-3.5, 1.5, 2.5))
        unknownType.samplerType = "Homemade"
        annotations.samplers = [onTable, onFloor, unknownType]
        annotations.hvac = input.hvac
        annotations.referencePoints = [ReferencePointAnnotation(label: "Door corner", transform: try SpatialTransform(translation: SIMD3(4.5, 0, 2.05)), createdAt: PersistenceFixtures.start, provenance: provenance)]
        annotations.measurements = [MeasurementAnnotation(label: "Sampler to supply", pointA: CodableVector3(SIMD3<Float>(-2, 0.95, 0)), pointB: CodableVector3(SIMD3<Float>(-2.5, 3, -1.5)), createdAt: PersistenceFixtures.start, provenance: provenance)]
        try await store.saveAnnotations(annotations, projectID: projectID)
        return annotations
    }

    // MARK: The file is a usdz

    func testTheFileIsAUSDZThatApplesCheckerAccepts() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        _ = try await fillClassroom(room, projectID: project.id, in: store)
        let exported = try await export(store, projectID: project.id)
        let file = try XCTUnwrap(exported.files.first)

        XCTAssertEqual(file.url.pathExtension, "usdz")
        // A usdz is a ZIP whose first file is the scene, stored as is, starting on a 64 byte boundary.
        let bytes = try Data(contentsOf: file.url)
        XCTAssertEqual(Array(bytes.prefix(4)), [0x50, 0x4B, 0x03, 0x04], "a ZIP starts with a local file header")
        let method = UInt16(bytes[8]) | UInt16(bytes[9]) << 8
        XCTAssertEqual(method, 0, "stored, not compressed")
        let nameLength = Int(UInt16(bytes[26]) | UInt16(bytes[27]) << 8)
        let extraLength = Int(UInt16(bytes[28]) | UInt16(bytes[29]) << 8)
        XCTAssertEqual(String(decoding: bytes[30..<(30 + nameLength)], as: UTF8.self), "room.usda")
        XCTAssertEqual((30 + nameLength + extraLength) % 64, 0, "the scene starts on a 64 byte boundary")

        let check = try USDToolRunner.run("usdchecker", ["--arkit", file.url.path])
        XCTAssertEqual(check.status, 0, check.text)
        XCTAssertTrue(check.text.contains("Success"), check.text)
    }

    // MARK: Read back with Model I/O

    #if canImport(ModelIO)
    func testTheFileHoldsTheRoomAndEverySamplerAndVentAtItsRecordedPosition() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let annotations = try await fillClassroom(room, projectID: project.id, in: store)
        let stored = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        let geometry = try XCTUnwrap(stored)
        let exported = try await export(store, projectID: project.id)
        let file = try XCTUnwrap(exported.files.first)

        let scene = try ReadBack(url: file.url)

        // The room: every wall and the floor is a mesh with points, where the scan put it.
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        XCTAssertEqual(scene.objects(named: "Wall_").count, walls.count)
        for (index, wall) in walls.enumerated() {
            let node = try scene.object("/Room/Structure/Wall_\(index + 1)")
            XCTAssertGreaterThan((node as? MDLMesh)?.vertexCount ?? 0, 0, "Wall_\(index + 1) has no points")
            assertNear(scene.position(of: node), wall.transform.position, "Wall_\(index + 1)")
        }
        XCTAssertGreaterThan((try scene.object("/Room/Structure/Floor_1") as? MDLMesh)?.vertexCount ?? 0, 0)
        XCTAssertNotNil(try? scene.object("/Room/Structure/Door_1"))
        XCTAssertNotNil(try? scene.object("/Room/Structure/Window_1"))
        // The room reaches from wall to wall: 9 by 3 by 7 m.
        let bounds = scene.bounds(under: try scene.object("/Room/Structure"))
        assertNear(bounds.max - bounds.min, SIMD3(9, 3, 7), "the size of the room", tolerance: 0.05)

        // Every sampler, and its red ball, at its recorded position.
        XCTAssertEqual(scene.objects(named: "Sampler_").count, annotations.samplers.count)
        for (index, sampler) in annotations.samplers.enumerated() {
            let node = try scene.object("/Room/Samplers/Sampler_\(index + 1)")
            assertNear(scene.position(of: node), sampler.transform.position, "Sampler_\(index + 1) (\(sampler.samplerID))")
            let ball = try scene.object("/Room/Samplers/Sampler_\(index + 1)/Position")
            assertNear(scene.position(of: ball), sampler.transform.position, "the ball of Sampler_\(index + 1)")
        }
        // A model is drawn for the two kinds the app knows, a plain marker for the other.
        XCTAssertNotNil(try? scene.object("/Room/Samplers/Sampler_1/Model"))
        XCTAssertNotNil(try? scene.object("/Room/Samplers/Sampler_2/Model"))
        XCTAssertNotNil(try? scene.object("/Room/Samplers/Sampler_3/Marker"))
        XCTAssertFalse(scene.meshes(under: try scene.object("/Room/Samplers/Sampler_1/Model")).isEmpty, "the sampler's model has shapes")

        // Every vent, with its plate, at its recorded position.
        XCTAssertEqual(scene.objects(named: "Vent_").count, annotations.hvac.count)
        for (index, vent) in annotations.hvac.enumerated() {
            let node = try scene.object("/Room/Vents/Vent_\(index + 1)")
            assertNear(scene.position(of: node), vent.transform.position, "Vent_\(index + 1) (\(vent.type.rawValue))")
            let face = try scene.object("/Room/Vents/Vent_\(index + 1)/Face")
            XCTAssertGreaterThan((face as? MDLMesh)?.vertexCount ?? 0, 0, "Vent_\(index + 1) has no plate")
            // The plate is its recorded size, 0.6 by 0.6 m, and lies within a few centimeters of the vent's position.
            let plate = scene.bounds(under: face)
            XCTAssertLessThan(simd_distance((plate.min + plate.max) / 2, vent.transform.position), 0.02, "the plate of Vent_\(index + 1)")
            let sides = (plate.max - plate.min).sorted()
            XCTAssertEqual(sides[1], 0.6, accuracy: tolerance, "Vent_\(index + 1) is 0.6 m wide")
            XCTAssertEqual(sides[2], 0.6, accuracy: tolerance, "Vent_\(index + 1) is 0.6 m high")
        }

        // The reference point and both ends of the measurement.
        assertNear(scene.position(of: try scene.object("/Room/ReferencePoints/ReferencePoint_1")), annotations.referencePoints[0].transform.position, "ReferencePoint_1")
        assertNear(scene.position(of: try scene.object("/Room/Measurements/Measurement_1/EndA")), annotations.measurements[0].pointA.simd, "EndA")
        assertNear(scene.position(of: try scene.object("/Room/Measurements/Measurement_1/EndB")), annotations.measurements[0].pointB.simd, "EndB")
    }

    /// Each room's file holds its own samplers and vents and no one else's, and a scanned room with nothing placed
    /// in it still exports, as the room alone.
    func testARoomWithoutSamplersOrVentsStillExportsAsTheRoomAlone() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        _ = try await fillClassroom(room, projectID: project.id, in: store)
        let empty = try await store.createRoom(projectID: project.id, name: "Hallway")
        try await store.saveGeometry(try XCTUnwrap(try AirflowTestRooms.classroomInput().geometry), projectID: project.id, roomID: empty.id)

        let result = try await export(store, projectID: project.id)

        XCTAssertEqual(result.files.map(\.roomName), ["Room 214", "Hallway"])
        XCTAssertTrue(result.roomsWithoutModel.isEmpty)
        let full = try ReadBack(url: result.files[0].url)
        XCTAssertEqual(full.objects(named: "Sampler_").count, 3)
        XCTAssertEqual(full.objects(named: "Vent_").count, 4)

        let hallway = try ReadBack(url: result.files[1].url)
        XCTAssertEqual(hallway.objects(named: "Wall_").count, 4, "the room is there")
        XCTAssertGreaterThan((try hallway.object("/Room/Structure/Floor_1") as? MDLMesh)?.vertexCount ?? 0, 0)
        XCTAssertTrue(hallway.objects(named: "Sampler_").isEmpty, "no sampler of the other room")
        XCTAssertTrue(hallway.objects(named: "Vent_").isEmpty, "no vent of the other room")
        XCTAssertNil(try? hallway.object("/Room/Samplers"))
        XCTAssertNil(try? hallway.object("/Room/Vents"))
    }

    // MARK: Helpers

    private func assertNear(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, _ what: String, tolerance: Float? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let limit = tolerance ?? self.tolerance
        XCTAssertLessThanOrEqual(simd_distance(actual, expected), limit, "\(what) is at \(actual), recorded at \(expected)", file: file, line: line)
    }

    /// A usdz as Model I/O reads it, with every object by its path.
    private struct ReadBack {
        let asset: MDLAsset
        let paths: [String: MDLObject]

        enum Failure: Error, CustomStringConvertible {
            case cannotImport
            case empty(URL)
            case missing(String, known: [String])
            var description: String {
                switch self {
                case .cannotImport: return "Model I/O cannot read usdz on this machine"
                case .empty(let url): return "Model I/O read nothing from \(url.lastPathComponent)"
                case .missing(let path, let known): return "\(path) is not in the file. It holds:\n\(known.sorted().joined(separator: "\n"))"
                }
            }
        }

        init(url: URL) throws {
            guard MDLAsset.canImportFileExtension("usdz") else { throw Failure.cannotImport }
            asset = MDLAsset(url: url)
            guard asset.count > 0 else { throw Failure.empty(url) }
            var paths: [String: MDLObject] = [:]
            func walk(_ object: MDLObject) {
                paths[object.path] = object
                for child in object.children.objects { walk(child) }
            }
            for index in 0..<asset.count { walk(asset.object(at: index)) }
            self.paths = paths
        }

        func object(_ path: String) throws -> MDLObject {
            guard let object = paths[path] else { throw Failure.missing(path, known: Array(paths.keys)) }
            return object
        }

        /// The objects whose own name starts with `prefix`, such as "Sampler_".
        func objects(named prefix: String) -> [MDLObject] {
            paths.values.filter { $0.name.hasPrefix(prefix) }
        }

        func position(of object: MDLObject) -> SIMD3<Float> {
            let matrix = MDLTransform.globalTransform(with: object, atTime: 0)
            return SIMD3(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        }

        func meshes(under object: MDLObject) -> [MDLMesh] {
            var found: [MDLMesh] = []
            func walk(_ object: MDLObject) {
                if let mesh = object as? MDLMesh { found.append(mesh) }
                for child in object.children.objects { walk(child) }
            }
            walk(object)
            return found
        }

        /// The box around every point of every mesh under `object`, in the room's frame.
        func bounds(under object: MDLObject) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
            var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for mesh in meshes(under: object) {
                let matrix = MDLTransform.globalTransform(with: mesh, atTime: 0)
                guard let positions = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { continue }
                for index in 0..<mesh.vertexCount {
                    let pointer = positions.dataStart.advanced(by: index * positions.stride).assumingMemoryBound(to: Float.self)
                    let point = matrix * SIMD4<Float>(pointer[0], pointer[1], pointer[2], 1)
                    low = simd_min(low, SIMD3(point.x, point.y, point.z))
                    high = simd_max(high, SIMD3(point.x, point.y, point.z))
                }
            }
            return (low, high)
        }
    }
    #endif
}

private extension SIMD3 where Scalar == Float {
    func sorted() -> [Float] { [x, y, z].sorted() }
}
