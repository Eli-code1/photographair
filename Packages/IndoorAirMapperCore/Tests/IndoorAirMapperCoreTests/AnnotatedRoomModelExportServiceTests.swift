import XCTest
import simd
@testable import IndoorAirMapperCore

/// "Export 3D Models With Samplers and Vents": one .usdz per room that holds the room and what
/// was marked in it.
final class AnnotatedRoomModelExportServiceTests: ProjectStoreTestCase {
    private var outputDirectory: URL { root.appendingPathComponent("ModelExports", isDirectory: true) }

    /// This test's own staging folder, so tests running side by side never see each other's.
    private var stagingRoot: URL { root.appendingPathComponent("Staging", isDirectory: true) }

    private func makeService(_ store: any ProjectStoring) -> AnnotatedRoomModelExportService {
        var service = AnnotatedRoomModelExportService(store: store, outputDirectory: outputDirectory, appVersion: "1.0-test")
        service.stagingRoot = stagingRoot
        return service
    }

    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)

    /// A scanned classroom with two samplers, its four vents, a reference point, and a measurement.
    private func fillClassroom(_ room: RoomRecord, project: Project, in store: ProjectStore, samplerID: String = "AE-104") async throws {
        let input = try AirflowTestRooms.classroomInput()
        try await store.saveGeometry(try XCTUnwrap(input.geometry), projectID: project.id, roomID: room.id)
        var annotations = RoomAnnotations(roomID: room.id)
        var first = try PersistenceFixtures.sampler(samplerID, at: SIMD3(-2, 0.95, 0))
        first.samplerType = "Apollo"
        annotations.samplers = [first, try PersistenceFixtures.sampler("AE-105", at: SIMD3(1, 0.95, 0))]
        annotations.hvac = input.hvac
        annotations.referencePoints = [ReferencePointAnnotation(label: "Door corner", transform: try SpatialTransform(translation: SIMD3(4.5, 0, 2.05)), createdAt: PersistenceFixtures.start, provenance: provenance)]
        annotations.measurements = [MeasurementAnnotation(label: "Sampler to supply", pointA: CodableVector3(SIMD3<Float>(-2, 0.95, 0)), pointB: CodableVector3(SIMD3<Float>(-2.5, 3, -1.5)), createdAt: PersistenceFixtures.start, provenance: provenance)]
        try await store.saveAnnotations(annotations, projectID: project.id)
    }

    private func sceneText(of file: RoomModelFile) throws -> String {
        let reader = try ZipArchiveReader(url: file.url)
        XCTAssertEqual(reader.entries.map(\.path), ["room.usda"], "one scene file and nothing else")
        return String(decoding: try reader.data(forEntryPath: "room.usda"), as: UTF8.self)
    }

    // MARK: What is written

    func testOneFilePerRoomWithTheRoomAndWhatWasPlacedInIt() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await fillClassroom(room, project: project, in: store)

        let result = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(result.files.map(\.fileName), ["Engineering214-room-214-annotated.usdz"])
        XCTAssertEqual(result.folderURL.lastPathComponent, "IndoorAirMapper-Engineering214-3D-annotated")
        XCTAssertEqual(allFiles(under: outputDirectory).map { $0.split(separator: "/").dropFirst().joined(separator: "/") }, ["IndoorAirMapper-Engineering214-3D-annotated/Engineering214-room-214-annotated.usdz"])
        XCTAssertTrue(result.roomsWithoutModel.isEmpty)
        let file = try XCTUnwrap(result.files.first)
        XCTAssertEqual(file.bytes, try Data(contentsOf: file.url).count)

        let text = try sceneText(of: file)
        for name in ["Wall_4", "Floor_1", "Door_1", "Window_1", "Object_4", "Sampler_2", "Vent_4", "ReferencePoint_1", "Measurement_1"] {
            XCTAssertTrue(text.contains("\"\(name)\""), "\(name) is missing")
        }
        XCTAssertTrue(text.contains("custom string indoorAirMapper:samplerID = \"AE-104\""))
        XCTAssertTrue(text.contains("displayName = \"Room 214\""))
    }

    func testRoomWithoutAModelFileFromRoomPlanIsStillWritten() async throws {
        // The plain export needs room.usdz. This one draws the room from the stored geometry.
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await fillClassroom(room, project: project, in: store)
        let modelFile = await store.artifactURL(.usdz, projectID: project.id, roomID: room.id)
        XCTAssertNil(modelFile)

        let result = try await makeService(store).exportModels(projectID: project.id)
        XCTAssertEqual(result.files.count, 1)
    }

    func testRoomWithNothingToDrawIsNamedAndTheOthersAreStillWritten() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await fillClassroom(room, project: project, in: store)
        _ = try await store.createRoom(projectID: project.id, name: "Hallway")
        let placedOnly = try await store.createRoom(projectID: project.id, name: "Office")
        var annotations = RoomAnnotations(roomID: placedOnly.id)
        annotations.samplers = [try PersistenceFixtures.sampler("AE-200", at: SIMD3(0, 1, 0))]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let result = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(result.files.map(\.roomName), ["Room 214", "Office"])
        XCTAssertEqual(result.files.map(\.fileName), ["Engineering214-room-214-annotated.usdz", "Engineering214-office-annotated.usdz"])
        XCTAssertEqual(result.roomsWithoutModel, ["Hallway"])
    }

    func testProjectWithNothingToDrawFailsAndWritesNothing() async throws {
        let store = makeStore()
        let (project, _) = try await makeProjectAndRoom(store)

        do {
            _ = try await makeService(store).exportModels(projectID: project.id)
            XCTFail("expected noModels")
        } catch {
            XCTAssertEqual(error as? RoomModelExportError, .noModels(roomCount: 1))
        }
        XCTAssertTrue(allFiles(under: outputDirectory).isEmpty)
    }

    func testNoWorkingFolderIsLeftBehind() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await fillClassroom(room, project: project, in: store)
        func stagingFolders() throws -> Set<String> {
            guard FileManager.default.fileExists(atPath: stagingRoot.path) else { return [] }
            return Set(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).filter { $0.hasPrefix(AnnotatedRoomModelExportService.stagingFolderPrefix) })
        }

        _ = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(try stagingFolders(), [])
    }

    func testRoomWhoseWholeGeometryIsUnusableHasNothingToDraw() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let unusable = RoomGeometry(
            source: .fixture,
            surfaces: [RoomSurface(kind: .wall, transform: .identity, dimensions: CodableVector3(x: 0, y: 3, z: 0))],
            objects: [RoomObject(category: "table", transform: .identity, dimensions: CodableVector3(x: 1, y: 0, z: 1))],
            capturedAt: PersistenceFixtures.start
        )
        try await store.saveGeometry(unusable, projectID: project.id, roomID: room.id)

        do {
            _ = try await makeService(store).exportModels(projectID: project.id)
            XCTFail("expected noModels")
        } catch {
            XCTAssertEqual(error as? RoomModelExportError, .noModels(roomCount: 1))
        }
    }

    func testUnknownProjectFails() async throws {
        do {
            _ = try await makeService(makeStore()).exportModels(projectID: UUID())
            XCTFail("expected projectUnreadable")
        } catch {
            XCTAssertEqual(error as? RoomModelExportError, .projectUnreadable)
        }
    }

    func testStoreWithoutFilesWorksToo() async throws {
        // The store of the UI tests keeps nothing on disk, but it has geometry and annotations.
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Demo", date: PersistenceFixtures.start))
        let room = try await store.createRoom(projectID: project.id, name: "Classroom 101")
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)

        let result = try await makeService(store).exportModels(projectID: project.id)
        XCTAssertEqual(result.files.map(\.fileName), ["Demo-classroom-101-annotated.usdz"])
    }

    func testTheProjectIsOnlyReadAndThePlainExportIsLeftAlone() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await fillClassroom(room, project: project, in: store)
        try await store.saveArtifact(Data("usdz".utf8), kind: .usdz, projectID: project.id, roomID: room.id)
        let plain = try await RoomModelExportService(store: store, outputDirectory: outputDirectory).exportModels(projectID: project.id)
        let before = allFiles(under: projectsFolder).sorted()

        _ = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(allFiles(under: projectsFolder).sorted(), before)
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(plain.files.first).url), Data("usdz".utf8))
    }

    // MARK: The independent judge

    func testApplesToolsAcceptTheFileAlsoForAR() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await fillClassroom(room, project: project, in: store, samplerID: "AE \"104\" </Room>\n{ def }")
        let result = try await makeService(store).exportModels(projectID: project.id)
        let file = try XCTUnwrap(result.files.first)

        let plain = try USDToolRunner.run("usdchecker", [file.url.path])
        XCTAssertEqual(plain.status, 0, plain.text)
        XCTAssertTrue(plain.text.contains("Success"), plain.text)

        // What Quick Look on the iPad asks of a file.
        let forAR = try USDToolRunner.run("usdchecker", ["--arkit", file.url.path])
        XCTAssertEqual(forAR.status, 0, forAR.text)
        XCTAssertTrue(forAR.text.contains("Success"), forAR.text)
    }

    func testApplesToolsReadBackWhatWasWritten() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let samplerID = "AE \"104\" </Room>"
        try await fillClassroom(room, project: project, in: store, samplerID: samplerID)
        let result = try await makeService(store).exportModels(projectID: project.id)
        let file = try XCTUnwrap(result.files.first)

        let tree = try USDToolRunner.run("usdtree", [file.url.path])
        XCTAssertEqual(tree.status, 0, tree.text)
        for prim in ["Room [def Xform]", "Structure [def Xform]", "Wall_1 [def Mesh]", "Door_1 [def Xform]", "leaf [def Mesh]", "Object_1 [def Mesh]", "Sampler_1 [def Xform]", "Position [def Sphere]", "Model [def Xform]", "Vent_1 [def Xform]", "Face [def Mesh]", "ReferencePoint_1 [def Sphere]", "Line [def Cylinder]"] {
            XCTAssertTrue(tree.text.contains(prim), "\(prim) is missing from:\n\(tree.text)")
        }

        let flattened = try USDToolRunner.run("usdcat", ["--flatten", file.url.path])
        XCTAssertEqual(flattened.status, 0, flattened.text)
        // The tool writes text that holds double quotes between single quotes, with nothing escaped.
        XCTAssertTrue(flattened.text.contains("indoorAirMapper:samplerID = 'AE \"104\" </Room>'"), "the sampler ID came back changed:\n\(flattened.text)")
        XCTAssertTrue(flattened.text.contains("metersPerUnit = 1"))
        XCTAssertTrue(flattened.text.contains("upAxis = \"Y\""))
    }
}
