import XCTest
@testable import IndoorAirMapperCore

/// Behavior every `ProjectStoring` must share. Subclasses supply the store, and XCTest runs every
/// inherited test once per subclass, so `InMemoryProjectStore` and `ProjectStore` are held to the
/// same assertions.
class ProjectStoringConformanceTests: XCTestCase {
    let clock = TestClock()

    /// Subclasses return a fresh, empty store that reads time from `clock`.
    func makeStore() throws -> any ProjectStoring {
        throw XCTSkip("abstract base class")
    }

    override class var defaultTestSuite: XCTestSuite {
        self == ProjectStoringConformanceTests.self ? XCTestSuite(name: "ProjectStoringConformanceTests (abstract)") : super.defaultTestSuite
    }

    private func makeProjectAndRoom(_ store: any ProjectStoring) async throws -> (Project, RoomRecord) {
        let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: PersistenceFixtures.start))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        return (project, room)
    }

    private func assertPersistenceError(_ matches: (PersistenceError) -> Bool, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected an error", file: file, line: line)
        } catch let error as PersistenceError {
            XCTAssertTrue(matches(error), "got \(error)", file: file, line: line)
        } catch {
            XCTFail("got \(error)", file: file, line: line)
        }
    }

    private func isInvalidData(_ error: PersistenceError) -> Bool {
        if case .invalidData = error { return true }
        return false
    }

    // MARK: Projects

    func testCreatedProjectIsListedWithEqualFields() async throws {
        let store = try makeStore()
        let draft = ProjectDraft(name: "  Project A ", site: "Engineering Hall", investigator: "J. D'Example", date: PersistenceFixtures.start, notes: "Line one\nLine two, \"quoted\"")
        let project = try await store.createProject(draft)

        XCTAssertEqual(project.name, "Project A")
        XCTAssertEqual(project.site, "Engineering Hall")
        XCTAssertEqual(project.createdAt, clock.now)
        XCTAssertEqual(project.updatedAt, clock.now)
        XCTAssertEqual(project.schemaVersion, SchemaVersion.current)
        let summaries = try await store.listProjects()
        XCTAssertEqual(summaries, [ProjectSummary(project: project, roomCount: 0, samplerCount: 0, hvacCount: 0)])
        let loaded = try await store.loadProject(id: project.id)
        XCTAssertEqual(loaded, project)
    }

    func testBlankNamesThrowInvalidData() async throws {
        let store = try makeStore()
        await assertPersistenceError(isInvalidData) { _ = try await store.createProject(ProjectDraft(name: " \n ", date: PersistenceFixtures.start)) }
        let (project, room) = try await makeProjectAndRoom(store)
        await assertPersistenceError(isInvalidData) { _ = try await store.createRoom(projectID: project.id, name: "") }
        var renamedProject = project
        renamedProject.name = "  "
        await assertPersistenceError(isInvalidData) { try await store.saveProject(renamedProject) }
        var renamedRoom = room
        renamedRoom.name = "\t"
        await assertPersistenceError(isInvalidData) { try await store.saveRoom(renamedRoom) }
        let loadedProject = try await store.loadProject(id: project.id)
        let loadedRoom = try await store.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loadedProject.name, "Engineering 214")
        XCTAssertEqual(loadedRoom.name, "Room 214")
    }

    func testUnknownIDsThrowNotFound() async throws {
        let store = try makeStore()
        let unknown = UUID()
        await assertPersistenceError({ $0 == .projectNotFound(unknown) }) { _ = try await store.loadProject(id: unknown) }
        await assertPersistenceError({ $0 == .projectNotFound(unknown) }) { try await store.deleteProject(id: unknown) }
        await assertPersistenceError({ $0 == .projectNotFound(unknown) }) { _ = try await store.createRoom(projectID: unknown, name: "R") }
        await assertPersistenceError({ $0 == .projectNotFound(unknown) }) { _ = try await store.roomSummaries(projectID: unknown) }

        let (project, _) = try await makeProjectAndRoom(store)
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { _ = try await store.loadRoom(projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { try await store.deleteRoom(projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { _ = try await store.loadAnnotations(projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { try await store.saveAirflow(AirflowDocument(roomID: unknown), projectID: project.id) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { try await store.saveArtifact(Data([1]), kind: .usdz, projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { _ = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) { try await store.deletePhoto(relativePath: "photos/001.heic", projectID: project.id, roomID: unknown) }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) {
            try await store.saveTrainingSample(image: Data([1]), fileExtension: "heic", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: unknown)
        }
    }

    func testSaveAnnotationsForUnknownRoomThrowsRoomNotFound() async throws {
        let store = try makeStore()
        let (project, _) = try await makeProjectAndRoom(store)
        let orphan = RoomAnnotations(roomID: UUID())
        await assertPersistenceError({ $0 == .roomNotFound(orphan.roomID) }) { try await store.saveAnnotations(orphan, projectID: project.id) }
    }

    func testSaveProjectInsertsAndReplaces() async throws {
        let store = try makeStore()
        let fixture = Project(id: UUID(), name: "Fixture", date: PersistenceFixtures.start, createdAt: PersistenceFixtures.start, updatedAt: PersistenceFixtures.start)
        try await store.saveProject(fixture)
        let inserted = try await store.loadProject(id: fixture.id)
        XCTAssertEqual(inserted, fixture)

        var edited = fixture
        edited.notes = "Edited"
        try await store.saveProject(edited)
        let replaced = try await store.loadProject(id: fixture.id)
        let listed = try await store.listProjects().map(\.project)
        XCTAssertEqual(replaced, edited)
        XCTAssertEqual(listed, [edited])
    }

    func testListProjectsIsNewestFirstByUpdatedAt() async throws {
        let store = try makeStore()
        var older = try await store.createProject(ProjectDraft(name: "Older", date: PersistenceFixtures.start))
        clock.advance(seconds: 10)
        let newer = try await store.createProject(ProjectDraft(name: "Newer", date: PersistenceFixtures.start))
        let names = try await store.listProjects().map(\.project.name)
        XCTAssertEqual(names, ["Newer", "Older"])

        older.updatedAt = newer.updatedAt.addingTimeInterval(60)
        try await store.saveProject(older)
        let reordered = try await store.listProjects().map(\.project.name)
        XCTAssertEqual(reordered, ["Older", "Newer"])
    }

    func testDeleteProjectRemovesItAndItsRooms() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let other = try await store.createProject(ProjectDraft(name: "Other", date: PersistenceFixtures.start))
        try await store.deleteProject(id: project.id)

        let remaining = try await store.listProjects().map(\.project.id)
        XCTAssertEqual(remaining, [other.id])
        await assertPersistenceError({ $0 == .projectNotFound(project.id) }) { _ = try await store.loadProject(id: project.id) }
        await assertPersistenceError({ $0 == .projectNotFound(project.id) }) { _ = try await store.loadRoom(projectID: project.id, roomID: room.id) }
    }

    // MARK: Rooms

    func testCreateAndDeleteRoomUpdateProject() async throws {
        let store = try makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: PersistenceFixtures.start))
        clock.advance(seconds: 5)
        let first = try await store.createRoom(projectID: project.id, name: " First ")
        clock.advance(seconds: 5)
        let second = try await store.createRoom(projectID: project.id, name: "Second")

        XCTAssertEqual(first.name, "First")
        XCTAssertEqual(first.projectID, project.id)
        XCTAssertEqual(second.createdAt, clock.now)
        let afterCreate = try await store.loadProject(id: project.id)
        XCTAssertEqual(afterCreate.roomIDs, [first.id, second.id])
        XCTAssertEqual(afterCreate.updatedAt, clock.now)

        clock.advance(seconds: 5)
        try await store.deleteRoom(projectID: project.id, roomID: first.id)
        let afterDelete = try await store.loadProject(id: project.id)
        XCTAssertEqual(afterDelete.roomIDs, [second.id])
        XCTAssertEqual(afterDelete.updatedAt, clock.now)
        let names = try await store.roomSummaries(projectID: project.id).map(\.room.name)
        XCTAssertEqual(names, ["Second"])
        await assertPersistenceError({ $0 == .roomNotFound(first.id) }) { _ = try await store.loadRoom(projectID: project.id, roomID: first.id) }
    }

    func testSaveRoomInsertsNewRoomAndReplacesExistingOne() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var edited = room
        edited.doorState = .closed
        edited.approximateOccupancy = 24
        try await store.saveRoom(edited)
        let replaced = try await store.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(replaced, edited)

        let fixtureRoom = RoomRecord(id: UUID(), projectID: project.id, name: "Fixture room", createdAt: PersistenceFixtures.start, updatedAt: PersistenceFixtures.start)
        try await store.saveRoom(fixtureRoom)
        let inserted = try await store.loadRoom(projectID: project.id, roomID: fixtureRoom.id)
        let roomIDs = try await store.loadProject(id: project.id).roomIDs
        XCTAssertEqual(inserted, fixtureRoom)
        XCTAssertEqual(roomIDs, [room.id, fixtureRoom.id])
    }

    /// Task b109, fix round 1: the one-step update changes only what its change sets, never moves the room, and never
    /// makes a room that is gone.
    func testUpdateRoomChangesOnlyWhatItSetsAndKeepsTheRoomWhereItIs() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var scanned = room
        scanned.scanStatus = .complete
        scanned.roomNumber = "214"
        try await store.saveRoom(scanned)
        let location = RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: PersistenceFixtures.start)
        let update = try await store.updateRoom(projectID: project.id, roomID: room.id) {
            $0.location = location
            $0.id = UUID()
            $0.projectID = UUID()
        }
        XCTAssertEqual(update.before, scanned)
        var expected = scanned
        expected.location = location
        XCTAssertEqual(update.after, expected, "only the location, in the same room of the same project")
        let loaded = try await store.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loaded, expected)
        let unchanged = try await store.updateRoom(projectID: project.id, roomID: room.id) { _ in }
        XCTAssertFalse(unchanged.changed)
    }

    func testUpdateRoomOfARoomThatIsGoneThrowsAndMakesNothing() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.deleteRoom(projectID: project.id, roomID: room.id)
        await assertPersistenceError({ $0 == .roomNotFound(room.id) }) {
            _ = try await store.updateRoom(projectID: project.id, roomID: room.id) { $0.notes = "back" }
        }
        let rooms = try await store.roomSummaries(projectID: project.id)
        XCTAssertTrue(rooms.isEmpty)
    }

    func testSaveRoomOwnedByAnotherProjectThrowsRoomNotFound() async throws {
        let store = try makeStore()
        let (_, room) = try await makeProjectAndRoom(store)
        let other = try await store.createProject(ProjectDraft(name: "Other", date: PersistenceFixtures.start))
        var moved = room
        moved.projectID = other.id
        await assertPersistenceError({ $0 == .roomNotFound(room.id) }) { try await store.saveRoom(moved) }
        let otherRooms = try await store.loadProject(id: other.id).roomIDs
        XCTAssertEqual(otherRooms, [])
    }

    func testSummariesCountRoomsSamplersHVACAndPhotos() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        _ = try await store.createRoom(projectID: project.id, name: "Empty room")
        var annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        annotations.samplers = try PersistenceFixtures.threeSamplers()
        annotations.hvac = [try PersistenceFixtures.hvac()]
        annotations.photos = [PhotoAnnotation(roomID: room.id, relativePath: "photos/001.heic", category: .roomOverview, capturedAt: PersistenceFixtures.start)]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let summary = try await store.listProjects().first
        XCTAssertEqual(summary?.roomCount, 2)
        XCTAssertEqual(summary?.samplerCount, 3)
        XCTAssertEqual(summary?.hvacCount, 1)
        let rooms = try await store.roomSummaries(projectID: project.id)
        XCTAssertEqual(rooms.map(\.samplerCount), [3, 0])
        XCTAssertEqual(rooms.map(\.hvacCount), [1, 0])
        XCTAssertEqual(rooms.map(\.photoCount), [1, 0])
    }

    // MARK: Room documents

    func testMissingDocumentsHaveDefaults() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        let geometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        let airflow = try await store.loadAirflow(projectID: project.id, roomID: room.id)
        XCTAssertEqual(annotations, RoomAnnotations(roomID: room.id))
        XCTAssertNil(geometry)
        XCTAssertEqual(airflow, AirflowDocument(roomID: room.id))
    }

    func testDocumentsRoundTrip() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var annotations = RoomAnnotations(roomID: room.id, samplers: try PersistenceFixtures.threeSamplers(), hvac: [try PersistenceFixtures.hvac()])
        try await store.saveAnnotations(annotations, projectID: project.id)
        let geometry = try PersistenceFixtures.geometry()
        try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
        var airflow = AirflowDocument(roomID: room.id)
        airflow.settings = AirflowSettings(isEnabled: true, disclaimerAcknowledged: true, showStreamlines: false, gridResolutionMeters: 0.5)
        try await store.saveAirflow(airflow, projectID: project.id)

        let loadedAnnotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        let loadedGeometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        let loadedAirflow = try await store.loadAirflow(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loadedAnnotations, annotations)
        XCTAssertEqual(Set(loadedAnnotations.samplers.map(\.transform)).count, 3)
        XCTAssertEqual(loadedGeometry, geometry)
        XCTAssertEqual(loadedAirflow, airflow)

        annotations.samplers.removeFirst()
        try await store.saveAnnotations(annotations, projectID: project.id)
        let replaced = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(replaced.samplers.map(\.samplerID), ["TEST-002", "TEST-003"])
    }

    func testConcurrentAnnotationSavesLeaveOneCompleteVersion() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let base = try PersistenceFixtures.sampler("TEST-001", at: SIMD3(0.5, 1.2, -1.0))
        let versions = (1...50).map { count in
            RoomAnnotations(roomID: room.id, samplers: (1...count).map { index in
                var sampler = base
                sampler.id = UUID()
                sampler.samplerID = String(format: "TEST-%03d", index)
                return sampler
            })
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for version in versions {
                group.addTask { try await store.saveAnnotations(version, projectID: project.id) }
            }
            try await group.waitForAll()
        }

        let loaded = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertTrue(versions.contains(loaded))
    }

    // MARK: Photos, artifacts, training

    func testPhotoNumbersGoUpAndAreNeverReused() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var paths: [String] = []
        for byte in UInt8(1)...3 {
            paths.append(try await store.savePhoto(Data([byte]), fileExtension: "heic", projectID: project.id, roomID: room.id))
        }
        XCTAssertEqual(paths, ["photos/001.heic", "photos/002.heic", "photos/003.heic"])

        try await store.deletePhoto(relativePath: "photos/002.heic", projectID: project.id, roomID: room.id)
        let fourth = try await store.savePhoto(Data([4]), fileExtension: ".heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(fourth, "photos/004.heic")

        try await store.deletePhoto(relativePath: fourth, projectID: project.id, roomID: room.id)
        let fifth = try await store.savePhoto(Data([5]), fileExtension: "jpg", projectID: project.id, roomID: room.id)
        XCTAssertEqual(fifth, "photos/005.jpg")
    }

    func testDeletingMissingOrEscapingPhotoDoesNothing() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for path in ["photos/999.heic", "../../project.json", "/etc/hosts", "photos/../room.json", ""] {
            try await store.deletePhoto(relativePath: path, projectID: project.id, roomID: room.id)
        }
        let loadedRoom = try await store.loadRoom(projectID: project.id, roomID: room.id)
        let loadedProject = try await store.loadProject(id: project.id)
        XCTAssertEqual(loadedRoom, room)
        XCTAssertEqual(loadedProject.roomIDs, [room.id])
    }

    func testUnsafeFileExtensionsThrowInvalidData() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for fileExtension in ["", ".", "he/ic", "../x", "h\u{E9}ic", "heic "] {
            await assertPersistenceError(isInvalidData) { _ = try await store.savePhoto(Data([1]), fileExtension: fileExtension, projectID: project.id, roomID: room.id) }
            await assertPersistenceError(isInvalidData) {
                try await store.saveTrainingSample(image: Data([1]), fileExtension: fileExtension, metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)
            }
        }
        let next = try await store.savePhoto(Data([1]), fileExtension: "HEIC", projectID: project.id, roomID: room.id)
        XCTAssertEqual(next, "photos/001.HEIC")
    }

    func testImportFromUnreadableSourceThrowsWriteFailed() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).usdz")
        await assertPersistenceError({ $0 == .writeFailed(file: "room.usdz", reason: "the source file could not be read") }) {
            try await store.importArtifact(from: missing, kind: .usdz, projectID: project.id, roomID: room.id)
        }
    }

    func testDeletingGeometryRemovesIt() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)

        try await store.deleteGeometry(projectID: project.id, roomID: room.id)

        let geometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        XCTAssertNil(geometry)
        let loadedRoom = try await store.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loadedRoom.id, room.id)
    }

    func testDeletingWhatDoesNotExistIsNotAnError() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)

        try await store.deleteGeometry(projectID: project.id, roomID: room.id)
        for kind in RoomArtifact.allCases {
            try await store.deleteArtifact(kind, projectID: project.id, roomID: room.id)
        }
    }

    func testDeletingAnArtifactLeavesTheOthers() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for kind in RoomArtifact.allCases {
            try await store.saveArtifact(Data([7]), kind: kind, projectID: project.id, roomID: room.id)
        }

        try await store.deleteArtifact(.usdz, projectID: project.id, roomID: room.id)

        let deleted = await store.artifactURL(.usdz, projectID: project.id, roomID: room.id)
        XCTAssertNil(deleted)
        // Only a store with disk backing can hand out URLs, so the others are checked only there.
        if await store.roomDirectoryURL(projectID: project.id, roomID: room.id) != nil {
            for kind in RoomArtifact.allCases where kind != .usdz {
                let url = await store.artifactURL(kind, projectID: project.id, roomID: room.id)
                XCTAssertNotNil(url, kind.fileName)
            }
        }
        // Saving again after a delete works.
        try await store.saveArtifact(Data([8]), kind: .usdz, projectID: project.id, roomID: room.id)
    }

    /// Task b119, review finding 10: the bytes of a file and of a thumbnail read back, on every store and through a wrapper.
    func testArtifactsAndThumbnailsReadBack() async throws {
        let inner = try makeStore()
        for store in [inner, ForwardingProjectStore(inner) as any ProjectStoring] {
            let (project, room) = try await makeProjectAndRoom(store)
            let candidate = UUID()
            try await store.saveArtifact(Data([5, 6]), kind: .worldMap, projectID: project.id, roomID: room.id)
            try await store.saveCandidateThumbnail(Data([9]), candidateID: candidate, projectID: project.id, roomID: room.id)
            let map = await store.loadArtifact(.worldMap, projectID: project.id, roomID: room.id)
            let missing = await store.loadArtifact(.usdz, projectID: project.id, roomID: room.id)
            let thumbnail = await store.loadCandidateThumbnail(candidateID: candidate, projectID: project.id, roomID: room.id)
            let noThumbnail = await store.loadCandidateThumbnail(candidateID: UUID(), projectID: project.id, roomID: room.id)
            XCTAssertEqual(map, Data([5, 6]))
            XCTAssertNil(missing)
            XCTAssertEqual(thumbnail, Data([9]))
            XCTAssertNil(noThumbnail)
        }
    }

    func testDeletingInAnUnknownRoomThrowsRoomNotFound() async throws {
        let store = try makeStore()
        let (project, _) = try await makeProjectAndRoom(store)
        let unknown = UUID()

        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) {
            try await store.deleteArtifact(.usdz, projectID: project.id, roomID: unknown)
        }
        await assertPersistenceError({ $0 == .roomNotFound(unknown) }) {
            try await store.deleteGeometry(projectID: project.id, roomID: unknown)
        }
    }

    func testEveryArtifactKindCanBeSaved() async throws {
        let store = try makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for (index, kind) in RoomArtifact.allCases.enumerated() {
            try await store.saveArtifact(Data([UInt8(index)]), kind: kind, projectID: project.id, roomID: room.id)
        }
        // Every kind holds its own bytes afterwards: none was dropped, and none went to the file of another.
        for (index, kind) in RoomArtifact.allCases.enumerated() {
            let saved = await artifactData(store, kind, project.id, room.id)
            XCTAssertEqual(saved, Data([UInt8(index)]), kind.rawValue)
        }
        try await store.saveTrainingSample(image: Data([1]), fileExtension: "heic", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)
    }
}

// MARK: - Candidate thumbnails (Task 18)

extension ProjectStoringConformanceTests {
    /// The bytes a store holds for an artifact: through its file URL, or for the in-memory store
    /// (which has no files) through its test accessor.
    func artifactData(_ store: any ProjectStoring, _ kind: RoomArtifact, _ projectID: UUID, _ roomID: UUID) async -> Data? {
        if let url = await store.artifactURL(kind, projectID: projectID, roomID: roomID) {
            return try? Data(contentsOf: url)
        }
        if let memory = store as? InMemoryProjectStore {
            return await memory.artifactData(kind, projectID: projectID, roomID: roomID)
        }
        return nil
    }

    /// The bytes a store holds for a thumbnail: through its file URL, or for the in-memory store
    /// (which has no files) through its test accessor.
    func thumbnailData(_ store: any ProjectStoring, _ candidateID: UUID, _ projectID: UUID, _ roomID: UUID) async -> Data? {
        if let url = await store.candidateThumbnailURL(candidateID: candidateID, projectID: projectID, roomID: roomID) {
            return try? Data(contentsOf: url)
        }
        if let memory = store as? InMemoryProjectStore {
            return await memory.candidateThumbnailData(candidateID: candidateID, projectID: projectID, roomID: roomID)
        }
        return nil
    }

    func testCandidateThumbnailIsSavedAndReplaced() async throws {
        let store = try makeStore()
        let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: PersistenceFixtures.start))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        let candidateID = UUID()
        let noThumbnail = await thumbnailData(store, candidateID, project.id, room.id)
        XCTAssertNil(noThumbnail)
        try await store.saveCandidateThumbnail(Data([1, 2, 3]), candidateID: candidateID, projectID: project.id, roomID: room.id)
        try await store.saveCandidateThumbnail(Data([4, 5]), candidateID: candidateID, projectID: project.id, roomID: room.id)
        let stored = await thumbnailData(store, candidateID, project.id, room.id)
        XCTAssertEqual(stored, Data([4, 5]))
        if let url = await store.candidateThumbnailURL(candidateID: candidateID, projectID: project.id, roomID: room.id) {
            XCTAssertEqual(url.lastPathComponent, "\(candidateID.uuidString).jpg")
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "candidate-thumbnails")
        }
    }

    func testDeletingThumbnailsKeepsTheNamedOnesAndTouchesNothingElse() async throws {
        let store = try makeStore()
        let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: PersistenceFixtures.start))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        let kept = UUID()
        let dropped = UUID()
        for id in [kept, dropped] {
            try await store.saveCandidateThumbnail(Data([9]), candidateID: id, projectID: project.id, roomID: room.id)
        }
        try await store.saveArtifact(Data("{}".utf8), kind: .hvacCandidates, projectID: project.id, roomID: room.id)
        _ = try await store.savePhoto(Data([7]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        try await store.saveTrainingSample(image: Data([1]), fileExtension: "heic", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)
        let roomDirectory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let filesBefore = roomDirectory.map(Self.filesOutsideThumbnails(in:))

        try await store.deleteCandidateThumbnails(projectID: project.id, roomID: room.id, keeping: [kept])

        let keptData = await thumbnailData(store, kept, project.id, room.id)
        let droppedData = await thumbnailData(store, dropped, project.id, room.id)
        XCTAssertEqual(keptData, Data([9]))
        XCTAssertNil(droppedData)
        if let roomDirectory {
            XCTAssertEqual(Self.filesOutsideThumbnails(in: roomDirectory), filesBefore)
        }

        try await store.deleteCandidateThumbnails(projectID: project.id, roomID: room.id, keeping: [])
        let afterAll = await thumbnailData(store, kept, project.id, room.id)
        XCTAssertNil(afterAll)
        if let roomDirectory {
            XCTAssertEqual(Self.filesOutsideThumbnails(in: roomDirectory), filesBefore)
        }
    }

    func testThumbnailsInAnUnknownRoomThrowRoomNotFound() async throws {
        let store = try makeStore()
        let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: PersistenceFixtures.start))
        let unknown = UUID()
        do {
            try await store.saveCandidateThumbnail(Data([1]), candidateID: UUID(), projectID: project.id, roomID: unknown)
            XCTFail("expected roomNotFound")
        } catch let error as PersistenceError {
            XCTAssertEqual(error, .roomNotFound(unknown))
        }
        let url = await store.candidateThumbnailURL(candidateID: UUID(), projectID: project.id, roomID: unknown)
        XCTAssertNil(url)
    }

    private static func filesOutsideThumbnails(in directory: URL) -> Set<String> {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        var result = Set<String>()
        while let url = enumerator?.nextObject() as? URL {
            let relative = url.path.replacingOccurrences(of: directory.path, with: "")
            if !relative.contains("candidate-thumbnails") { result.insert(relative) }
        }
        return result
    }
}

final class InMemoryProjectStoreConformanceTests: ProjectStoringConformanceTests {
    override func makeStore() throws -> any ProjectStoring {
        InMemoryProjectStore(now: clock.function)
    }
}
