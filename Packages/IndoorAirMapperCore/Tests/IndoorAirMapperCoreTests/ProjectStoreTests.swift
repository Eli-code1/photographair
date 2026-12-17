import XCTest
@testable import IndoorAirMapperCore

final class ProjectStoreConformanceTests: ProjectStoringConformanceTests {
    private var root: URL?

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    override func makeStore() throws -> any ProjectStoring {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectStoreConformance-\(UUID().uuidString)", isDirectory: true)
        self.root = root
        return ProjectStore(rootDirectory: root, now: clock.function)
    }
}

final class ProjectStoreTests: ProjectStoreTestCase {
    // MARK: Survives a restart (spec §113, §119)

    func testProjectListedByNewStoreInstanceWithEqualFields() async throws {
        let project = try await makeStore().createProject(ProjectDraft(name: "Project A", site: "Site", investigator: "A. Researcher", date: PersistenceFixtures.start, notes: "Notes"))

        let reopened = try await makeStore().listProjects()
        XCTAssertEqual(reopened.map(\.project), [project])
    }

    func testCreatedValuesEqualWhatIsReadBackEvenWithSubsecondTimes() async throws {
        // A real clock and a date picker give fractional seconds. JSON keeps whole seconds, so the
        // store returns the saved form and a reopened store sees exactly the same value.
        let store = ProjectStore(rootDirectory: root, now: { Date(timeIntervalSince1970: 1_790_000_000.789) })
        let project = try await store.createProject(ProjectDraft(name: "Project A", date: Date(timeIntervalSince1970: 1_790_000_000.25)))
        let room = try await store.createRoom(projectID: project.id, name: "Room")

        let reopened = ProjectStore(rootDirectory: root)
        let loadedProject = try await reopened.loadProject(id: project.id)
        let loadedRoom = try await reopened.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loadedProject.createdAt, project.createdAt)
        XCTAssertEqual(loadedProject.date, project.date)
        XCTAssertEqual(loadedRoom, room)
    }

    func testFullRoomRoundTripThroughNewStoreInstance() async throws {
        let store = makeStore()
        let (project, createdRoom) = try await makeProjectAndRoom(store)
        var room = createdRoom
        room.roomNumber = "214"
        room.building = "Engineering Hall"
        room.windowState = .partiallyOpen
        room.scanStatus = .complete
        room.geometrySource = .roomPlan
        room.scanCompletedAt = PersistenceFixtures.start
        try await store.saveRoom(room)
        let photoPath = try await store.savePhoto(Data("photo bytes".utf8), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let annotations = RoomAnnotations(
            roomID: room.id,
            samplers: try PersistenceFixtures.threeSamplers(),
            hvac: [try PersistenceFixtures.hvac()],
            photos: [PhotoAnnotation(roomID: room.id, relativePath: photoPath, category: .sampler, capturedAt: PersistenceFixtures.start, cameraTransform: .identity)]
        )
        try await store.saveAnnotations(annotations, projectID: project.id)
        let geometry = try PersistenceFixtures.geometry()
        try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
        var airflow = AirflowDocument(roomID: room.id)
        airflow.settings = AirflowSettings(isEnabled: true, disclaimerAcknowledged: true, showStreamlines: false, gridResolutionMeters: 0.25)
        try await store.saveAirflow(airflow, projectID: project.id)
        let usdz = Data((0..<4096).map { UInt8($0 % 251) })
        try await store.saveArtifact(usdz, kind: .usdz, projectID: project.id, roomID: room.id)

        let reopened = makeStore()
        let loadedRoom = try await reopened.loadRoom(projectID: project.id, roomID: room.id)
        let loadedAnnotations = try await reopened.loadAnnotations(projectID: project.id, roomID: room.id)
        let loadedGeometry = try await reopened.loadGeometry(projectID: project.id, roomID: room.id)
        let loadedAirflow = try await reopened.loadAirflow(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loadedRoom, room)
        XCTAssertEqual(loadedAnnotations, annotations)
        XCTAssertEqual(loadedAnnotations.samplers.map(\.samplerID), ["TEST-001", "TEST-002", "TEST-003"])
        XCTAssertEqual(Set(loadedAnnotations.samplers.map(\.transform)).count, 3)
        XCTAssertEqual(loadedGeometry, geometry)
        XCTAssertEqual(loadedAirflow, airflow)

        let foundArtifact = await reopened.artifactURL(.usdz, projectID: project.id, roomID: room.id)
        let artifactURL = try XCTUnwrap(foundArtifact)
        XCTAssertEqual(try Data(contentsOf: artifactURL), usdz)
        let foundPhoto = await reopened.fileURL(relativePath: photoPath, projectID: project.id, roomID: room.id)
        let photoURL = try XCTUnwrap(foundPhoto)
        XCTAssertEqual(try Data(contentsOf: photoURL), Data("photo bytes".utf8))
        let summary = try await reopened.listProjects().first
        XCTAssertEqual(summary?.samplerCount, 3)
        XCTAssertEqual(summary?.hvacCount, 1)
    }

    // MARK: Disk layout (spec §70)

    func testFilesExistAtSpecPaths() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        try await store.saveAirflow(AirflowDocument(roomID: room.id), projectID: project.id)
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)
        for kind in RoomArtifact.allCases {
            try await store.saveArtifact(Data([1]), kind: kind, projectID: project.id, roomID: room.id)
        }
        _ = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        _ = try await store.savePhoto(Data([2]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        try await store.saveTrainingSample(image: Data([3]), fileExtension: "heic", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)

        let p = project.id.uuidString
        let r = "rooms/\(room.id.uuidString)"
        XCTAssertEqual(allFiles(under: projectsFolder), [
            "\(p)/manifest.json",
            "\(p)/project.json",
            "\(p)/\(r)/airflow.json",
            "\(p)/\(r)/annotations.json",
            "\(p)/\(r)/captured-room-data.json",
            "\(p)/\(r)/captured-room.json",
            "\(p)/\(r)/hvac-candidates.json",
            "\(p)/\(r)/hvac-scan-marks.json",
            "\(p)/\(r)/level-points.json",
            "\(p)/\(r)/photos/001.heic",
            "\(p)/\(r)/photos/002.heic",
            "\(p)/\(r)/room-geometry.json",
            "\(p)/\(r)/room.json",
            "\(p)/\(r)/room.usdz",
            "\(p)/\(r)/scan-alignment.json",
            "\(p)/\(r)/training/candidate-0001.heic",
            "\(p)/\(r)/training/candidate-0001.json",
            "\(p)/\(r)/world-map.arworldmap",
            "\(p)/\(r)/world-map.json"
        ])
        let roomDirectory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        XCTAssertEqual(roomDirectory?.resolvingSymlinksInPath(), roomFolder(project.id, room.id).resolvingSymlinksInPath())
    }

    func testEveryJSONFileTheStoreEncodesHasItsSchemaVersion() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveAnnotations(RoomAnnotations(roomID: room.id, samplers: try PersistenceFixtures.threeSamplers()), projectID: project.id)
        try await store.saveAirflow(AirflowDocument(roomID: room.id), projectID: project.id)
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)
        try await store.saveTrainingSample(image: Data([3]), fileExtension: "heic", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)

        // Artifacts are opaque bytes from RoomPlan or the detector and are not encoded by the store, so none are saved here.
        let jsonFiles = allFiles(under: projectsFolder).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(jsonFiles.count, 7)
        for path in jsonFiles {
            let text = try String(contentsOf: projectsFolder.appendingPathComponent(path), encoding: .utf8)
            // Task 50: airflow.json alone has its own version 2.
            let expected = path.hasSuffix("airflow.json") ? AirflowDocument.currentSchemaVersion : 1
            XCTAssertTrue(text.contains("\"schemaVersion\" : \(expected)"), path)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], path)
            XCTAssertEqual(object["schemaVersion"] as? Int, expected, path)
        }
    }

    func testDeletedScanFilesLeaveTheDiskAndTheManifest() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)
        try await store.saveArtifact(Data([1]), kind: .usdz, projectID: project.id, roomID: room.id)
        try await store.saveArtifact(Data([2]), kind: .capturedRoom, projectID: project.id, roomID: room.id)

        try await store.deleteArtifact(.usdz, projectID: project.id, roomID: room.id)
        try await store.deleteGeometry(projectID: project.id, roomID: room.id)

        let p = project.id.uuidString
        let r = "rooms/\(room.id.uuidString)"
        XCTAssertEqual(allFiles(under: projectsFolder), [
            "\(p)/manifest.json",
            "\(p)/project.json",
            "\(p)/\(r)/captured-room.json",
            "\(p)/\(r)/room.json",
        ])
        let manifest = try FileStore().read(ProjectManifest.self, from: projectFolder(project.id).appendingPathComponent("manifest.json"))
        XCTAssertEqual(manifest.rooms.first?.files, ["captured-room.json", "room.json"])
    }

    func testManifestListsRoomsAndFilesAndIsRewrittenOnSave() async throws {
        let store = makeStore()
        let (project, createdRoom) = try await makeProjectAndRoom(store)
        _ = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: createdRoom.id)
        var room = createdRoom
        room.name = "Room 214B"
        try await store.saveRoom(room)

        let manifest = try FileStore().read(ProjectManifest.self, from: projectFolder(project.id).appendingPathComponent("manifest.json"))
        XCTAssertEqual(manifest.schemaVersion, 1)
        XCTAssertEqual(manifest.projectID, project.id)
        XCTAssertFalse(manifest.appVersion.isEmpty)
        XCTAssertEqual(manifest.rooms, [ManifestRoom(roomID: room.id, name: "Room 214B", files: ["photos/001.heic", "room.json"], lastPhotoNumber: 1)])
    }

    // MARK: Deletion

    func testDeleteRoomAndProjectRemoveTheirFolders() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let kept = try await store.createRoom(projectID: project.id, name: "Kept")
        _ = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)

        try await store.deleteRoom(projectID: project.id, roomID: room.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: roomFolder(project.id, room.id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: roomFolder(project.id, kept.id).path))
        let roomIDs = try await makeStore().loadProject(id: project.id).roomIDs
        XCTAssertEqual(roomIDs, [kept.id])

        try await store.deleteProject(id: project.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectFolder(project.id).path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: projectsFolder.path), [])
    }

    // MARK: Photos, artifacts, training

    func testPhotoNumbersAreNeverReusedAcrossStoreInstances() async throws {
        let (project, room) = try await makeProjectAndRoom(makeStore())
        for byte in UInt8(1)...3 {
            _ = try await makeStore().savePhoto(Data([byte]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        }
        try await makeStore().deletePhoto(relativePath: "photos/002.heic", projectID: project.id, roomID: room.id)
        let fourth = try await makeStore().savePhoto(Data([4]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(fourth, "photos/004.heic")

        // Deleting the highest number must not free it either.
        try await makeStore().deletePhoto(relativePath: fourth, projectID: project.id, roomID: room.id)
        let fifth = try await makeStore().savePhoto(Data([5]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(fifth, "photos/005.heic")
        XCTAssertEqual(allFiles(under: roomFolder(project.id, room.id)).filter { $0.hasPrefix("photos/") }, ["photos/001.heic", "photos/003.heic", "photos/005.heic"])
    }

    func testPhotoNumberSurvivesALostManifest() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for byte in UInt8(1)...2 {
            _ = try await store.savePhoto(Data([byte]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        }
        try FileManager.default.removeItem(at: projectFolder(project.id).appendingPathComponent("manifest.json"))

        let next = try await makeStore().savePhoto(Data([3]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(next, "photos/003.heic")
    }

    /// The line review of 2026-12-16: a damaged manifest or annotations.json with a photo number at the largest whole
    /// number stopped the app at the next picture (the number plus one overflowed). A number past a billion is damage.
    func testADamagedPhotoNumberDoesNotStopThePictureSave() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.photos = [PhotoAnnotation(roomID: room.id, relativePath: "photos/9223372036854775807.heic", category: .other,
                                              capturedAt: PersistenceFixtures.start)]
        try await store.saveAnnotations(annotations, projectID: project.id)
        let first = try await makeStore().savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(first, "photos/001.heic")

        let manifestURL = projectFolder(project.id).appendingPathComponent("manifest.json")
        var manifest = try JSONCoding.decoder().decode(ProjectManifest.self, from: Data(contentsOf: manifestURL))
        manifest.rooms[0].lastPhotoNumber = Int.max
        try JSONCoding.encoder().encode(manifest).write(to: manifestURL)
        let second = try await makeStore().savePhoto(Data([2]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(second, "photos/002.heic")
    }

    func testImportArtifactCopiesFileAndReplacesOlderOne() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let missing = await store.artifactURL(.usdz, projectID: project.id, roomID: room.id)
        XCTAssertNil(missing)
        try await store.saveArtifact(Data("old model".utf8), kind: .usdz, projectID: project.id, roomID: room.id)
        let source = root.appendingPathComponent("Exports/scan.usdz")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("new model".utf8).write(to: source)

        try await store.importArtifact(from: source, kind: .usdz, projectID: project.id, roomID: room.id)

        let found = await store.artifactURL(.usdz, projectID: project.id, roomID: room.id)
        let url = try XCTUnwrap(found)
        XCTAssertEqual(url.lastPathComponent, "room.usdz")
        XCTAssertEqual(try Data(contentsOf: url), Data("new model".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("new model".utf8))
    }

    func testTrainingSamplesAreNumberedWithMetadata() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let sample = PersistenceFixtures.trainingSample()
        try await store.saveTrainingSample(image: Data([1]), fileExtension: "heic", metadata: sample, projectID: project.id, roomID: room.id)
        try await store.saveTrainingSample(image: Data([2]), fileExtension: "png", metadata: sample, projectID: project.id, roomID: room.id)

        let training = roomFolder(project.id, room.id).appendingPathComponent("training")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: training.path).sorted(), ["candidate-0001.heic", "candidate-0001.json", "candidate-0002.json", "candidate-0002.png"])
        XCTAssertEqual(try Data(contentsOf: training.appendingPathComponent("candidate-0001.heic")), Data([1]))
        XCTAssertEqual(try FileStore().read(HVACTrainingSample.self, from: training.appendingPathComponent("candidate-0001.json")), sample)
    }
}
