import XCTest
@testable import IndoorAirMapperCore

/// Review Focus 1 (storage failure or corrupt file) and path safety for the disk store.
final class ProjectStoreRecoveryTests: ProjectStoreTestCase {
    // MARK: Damaged and unsupported files (Review Focus 1)

    func testTruncatedProjectFileIsSkippedByListAndThrowsCorruptOnLoad() async throws {
        let store = makeStore()
        let broken = try await store.createProject(ProjectDraft(name: "Broken", date: PersistenceFixtures.start))
        let healthy = try await store.createProject(ProjectDraft(name: "Healthy", date: PersistenceFixtures.start))
        let projectFile = projectFolder(broken.id).appendingPathComponent("project.json")
        let data = try Data(contentsOf: projectFile)
        try data.prefix(data.count / 2).write(to: projectFile)

        let reopened = makeStore()
        let listed = try await reopened.listProjects().map(\.project)
        XCTAssertEqual(listed, [healthy])
        await expectError(.corruptFile(file: "project.json")) { _ = try await reopened.loadProject(id: broken.id) }
    }

    func testFutureSchemaVersionIsSkippedByListAndReportedOnLoad() async throws {
        let store = makeStore()
        let future = try await store.createProject(ProjectDraft(name: "Future", date: PersistenceFixtures.start))
        let healthy = try await store.createProject(ProjectDraft(name: "Healthy", date: PersistenceFixtures.start))
        let projectFile = projectFolder(future.id).appendingPathComponent("project.json")
        let text = try String(contentsOf: projectFile, encoding: .utf8).replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 99")
        try Data(text.utf8).write(to: projectFile)

        let listed = try await store.listProjects().map(\.project)
        XCTAssertEqual(listed, [healthy])
        await expectError(.unsupportedSchemaVersion(found: 99, file: "project.json")) { _ = try await store.loadProject(id: future.id) }
        // A newer app's file must not be overwritten by this one.
        let unchanged = try String(contentsOf: projectFile, encoding: .utf8)
        XCTAssertEqual(unchanged, text)
    }

    /// airflow.json has a version of its own (4 now). A file from a newer app is refused on load and left as it was,
    /// while the room itself still lists.
    func testANewerAirflowFileIsRefusedAndLeftAsItWas() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveAirflow(AirflowDocument(roomID: room.id), projectID: project.id)
        let file = roomFolder(project.id, room.id).appendingPathComponent("airflow.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let newer = AirflowDocument.currentSchemaVersion + 1
        object["schemaVersion"] = newer
        let bytes = try JSONSerialization.data(withJSONObject: object)
        try bytes.write(to: file)

        await expectError(.unsupportedSchemaVersion(found: newer, file: "airflow.json")) { _ = try await store.loadAirflow(projectID: project.id, roomID: room.id) }
        XCTAssertEqual(try Data(contentsOf: file), bytes, "a newer app's file is not overwritten")
        let rooms = try await store.roomSummaries(projectID: project.id).map(\.room.id)
        XCTAssertEqual(rooms, [room.id])
    }

    func testRoomFileWithoutSchemaVersionThrowsCorrupt() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try Data(#"{"name": "Room 214"}"#.utf8).write(to: roomFolder(project.id, room.id).appendingPathComponent("room.json"))

        await expectError(.corruptFile(file: "room.json")) { _ = try await store.loadRoom(projectID: project.id, roomID: room.id) }
        let summaries = try await store.roomSummaries(projectID: project.id)
        XCTAssertEqual(summaries, [])
        let listed = try await store.listProjects().map(\.project.id)
        XCTAssertEqual(listed, [project.id])
    }

    func testDamagedAnnotationsStillListProjectAndRoomButThrowOnLoad() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try Data(#"{"schemaVersion": 1, "samplers": ["#.utf8).write(to: roomFolder(project.id, room.id).appendingPathComponent("annotations.json"))

        let listed = try await store.listProjects()
        XCTAssertEqual(listed.map(\.project.id), [project.id])
        XCTAssertEqual(listed.first?.samplerCount, 0)
        let rooms = try await store.roomSummaries(projectID: project.id).map(\.room)
        XCTAssertEqual(rooms, [room])
        await expectError(.corruptFile(file: "annotations.json")) { _ = try await store.loadAnnotations(projectID: project.id, roomID: room.id) }
    }

    func testProjectFileWithMismatchedIDIsCorrupt() async throws {
        let store = makeStore()
        let first = try await store.createProject(ProjectDraft(name: "First", date: PersistenceFixtures.start))
        let second = try await store.createProject(ProjectDraft(name: "Second", date: PersistenceFixtures.start))
        let copied = try Data(contentsOf: projectFolder(first.id).appendingPathComponent("project.json"))
        try copied.write(to: projectFolder(second.id).appendingPathComponent("project.json"))

        await expectError(.corruptFile(file: "project.json")) { _ = try await store.loadProject(id: second.id) }
        let listed = try await store.listProjects().map(\.project.id)
        XCTAssertEqual(listed, [first.id])
    }

    func testListIgnoresStrayEntriesAndCreatesProjectsFolder() async throws {
        let store = makeStore()
        let empty = try await store.listProjects()
        XCTAssertEqual(empty, [])
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectsFolder.path, isDirectory: &isDirectory) && isDirectory.boolValue)

        try Data().write(to: projectsFolder.appendingPathComponent(".DS_Store"))
        try FileManager.default.createDirectory(at: projectsFolder.appendingPathComponent("not-a-uuid"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projectFolder(UUID()), withIntermediateDirectories: true)
        let project = try await store.createProject(ProjectDraft(name: "Real", date: PersistenceFixtures.start))

        let listed = try await store.listProjects().map(\.project.id)
        XCTAssertEqual(listed, [project.id])
    }

    // MARK: Write failures (Review Focus 1)

    func testFailedAnnotationSaveKeepsPreviousFileAndLeavesNoTemporaryFiles() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let saved = RoomAnnotations(roomID: room.id, samplers: try PersistenceFixtures.threeSamplers())
        try await store.saveAnnotations(saved, projectID: project.id)
        let folder = roomFolder(project.id, room.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)

        do {
            try await store.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
            XCTFail("expected an error")
        } catch {
            guard case .writeFailed(let file, _) = error as? PersistenceError else { return XCTFail("got \(error)") }
            XCTAssertEqual(file, "annotations.json")
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        let loaded = try await makeStore().loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(allFiles(under: root).filter { $0.contains(".tmp-") }, [])
    }

    func testNoTemporaryFilesRemainAfterManySaves() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for _ in 0..<5 {
            try await store.saveAnnotations(RoomAnnotations(roomID: room.id, samplers: try PersistenceFixtures.threeSamplers()), projectID: project.id)
            try await store.saveRoom(room)
            _ = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        }
        XCTAssertEqual(allFiles(under: root).filter { $0.contains(".tmp-") }, [])
    }

    func testLeftoversFromAnInterruptedSessionAreCleanedUp() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let folder = roomFolder(project.id, room.id)
        // What a kill during a write or a delete leaves behind.
        try Data("{\"schemaVersion\": 1, \"half".utf8).write(to: folder.appendingPathComponent("annotations.json.tmp-\(UUID().uuidString)"))
        let interruptedDelete = projectsFolder.appendingPathComponent(".deleting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: interruptedDelete.appendingPathComponent("rooms"), withIntermediateDirectories: true)

        let reopened = makeStore()
        let listed = try await reopened.listProjects().map(\.project.id)
        XCTAssertEqual(listed, [project.id])
        XCTAssertEqual(allFiles(under: root).filter { $0.contains(".tmp-") }, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: interruptedDelete.path))
        let annotations = try await reopened.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(annotations, RoomAnnotations(roomID: room.id))
    }

    // MARK: Room delete ordering and dangling room IDs

    private func directoryNames(under folder: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        var names: [String] = []
        while let item = enumerator?.nextObject() as? URL {
            names.append(item.lastPathComponent)
        }
        return names
    }

    func testFailedProjectWriteDuringDeleteRoomChangesNothing() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveAnnotations(RoomAnnotations(roomID: room.id, samplers: try PersistenceFixtures.threeSamplers()), projectID: project.id)
        _ = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let folder = roomFolder(project.id, room.id)
        let filesBefore = allFiles(under: folder)
        let projectBefore = try Data(contentsOf: projectFolder(project.id).appendingPathComponent("project.json"))
        // project.json cannot be replaced, while rooms/ stays writable, so only the order of steps protects the room.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: projectFolder(project.id).path)

        do {
            try await store.deleteRoom(projectID: project.id, roomID: room.id)
            XCTFail("expected an error")
        } catch {
            guard case .writeFailed(let file, _) = error as? PersistenceError else { return XCTFail("got \(error)") }
            XCTAssertEqual(file, "project.json")
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: projectFolder(project.id).path)
        XCTAssertEqual(allFiles(under: folder), filesBefore)
        XCTAssertEqual(try Data(contentsOf: projectFolder(project.id).appendingPathComponent("project.json")), projectBefore)
        XCTAssertEqual(directoryNames(under: root).filter { $0.hasPrefix(".deleting-") }, [])
        let reopened = makeStore()
        let loadedRoom = try await reopened.loadRoom(projectID: project.id, roomID: room.id)
        let annotations = try await reopened.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loadedRoom, room)
        XCTAssertEqual(annotations.samplers.count, 3)
    }

    func testRoomFolderThatCannotBeMovedStillLeavesTheProject() async throws {
        // The other half of the test above: project.json can be replaced, the room folder cannot
        // be moved. The project is written first, so the room is out of the project and the
        // delete succeeds. If the folder were moved first, the delete would fail here.
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let rooms = projectFolder(project.id).appendingPathComponent("rooms")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: rooms.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rooms.path) }

        try await store.deleteRoom(projectID: project.id, roomID: room.id)

        let loaded = try await store.loadProject(id: project.id)
        XCTAssertEqual(loaded.roomIDs, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: roomFolder(project.id, room.id).path), "the folder stays until it can be removed")
        let listed = try await makeStore().roomSummaries(projectID: project.id)
        XCTAssertEqual(listed.map(\.room.id), [])
    }

    func testDanglingRoomIDIsToleratedAndDroppedByTheNextRoomChange() async throws {
        // The state a kill leaves when a room folder is gone but project.json still lists the room.
        func makeDangling(_ name: String) async throws -> (project: Project, kept: RoomRecord, gone: RoomRecord) {
            let store = makeStore()
            let project = try await store.createProject(ProjectDraft(name: name, date: PersistenceFixtures.start))
            let gone = try await store.createRoom(projectID: project.id, name: "Gone")
            let kept = try await store.createRoom(projectID: project.id, name: "Kept")
            try FileManager.default.removeItem(at: roomFolder(project.id, gone.id))
            return (project, kept, gone)
        }
        let viaCreate = try await makeDangling("Create")
        let viaSave = try await makeDangling("Save")
        let viaDelete = try await makeDangling("Delete")

        let store = makeStore()
        let summaries = try await store.listProjects()
        XCTAssertEqual(summaries.count, 3)
        XCTAssertEqual(summaries.map(\.roomCount), [1, 1, 1])
        let loaded = try await store.loadProject(id: viaCreate.project.id)
        XCTAssertEqual(loaded.roomIDs, [viaCreate.gone.id, viaCreate.kept.id])
        let rooms = try await store.roomSummaries(projectID: viaCreate.project.id).map(\.room)
        XCTAssertEqual(rooms, [viaCreate.kept])

        let created = try await store.createRoom(projectID: viaCreate.project.id, name: "New")
        let afterCreate = try await store.loadProject(id: viaCreate.project.id).roomIDs
        XCTAssertEqual(afterCreate, [viaCreate.kept.id, created.id])

        var edited = viaSave.kept
        edited.notes = "Edited"
        try await store.saveRoom(edited)
        let afterSave = try await store.loadProject(id: viaSave.project.id).roomIDs
        XCTAssertEqual(afterSave, [viaSave.kept.id])

        let extra = try await store.createRoom(projectID: viaDelete.project.id, name: "Extra")
        try await store.deleteRoom(projectID: viaDelete.project.id, roomID: extra.id)
        let afterDelete = try await store.loadProject(id: viaDelete.project.id).roomIDs
        XCTAssertEqual(afterDelete, [viaDelete.kept.id])
    }

    func testOrphanRoomFolderIsListedAgainOnSaveRoom() async throws {
        // The state a kill leaves between writing room.json and writing project.json.
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var unlisted = try await store.loadProject(id: project.id)
        unlisted.roomIDs = []
        try await store.saveProject(unlisted)
        let hidden = try await store.roomSummaries(projectID: project.id)
        XCTAssertEqual(hidden, [])

        try await store.saveRoom(room)

        let roomIDs = try await makeStore().loadProject(id: project.id).roomIDs
        XCTAssertEqual(roomIDs, [room.id])
        let visible = try await store.roomSummaries(projectID: project.id).map(\.room)
        XCTAssertEqual(visible, [room])
    }

    // MARK: Path safety

    func testFileURLRefusesPathsOutsideTheRoomFolder() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let photo = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let outside = root.appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: outside)
        let folder = roomFolder(project.id, room.id)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("photos/link.heic"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("photos/linked-folder"), withDestinationURL: root)

        let valid = await store.fileURL(relativePath: photo, projectID: project.id, roomID: room.id)
        XCTAssertEqual(valid.map { try? Data(contentsOf: $0) }, Data([1]))
        let roomFile = await store.fileURL(relativePath: "room.json", projectID: project.id, roomID: room.id)
        XCTAssertNotNil(roomFile)
        for path in ["../../../secret.txt", "photos/../../../../secret.txt", outside.path, "/etc/hosts", "", ".", "photos/", "photos//001.heic", "./photos/001.heic", "photos/link.heic", "photos/linked-folder/secret.txt", "photos", "photos/404.heic"] {
            let url = await store.fileURL(relativePath: path, projectID: project.id, roomID: room.id)
            XCTAssertNil(url, path)
        }
        let unknownRoom = await store.fileURL(relativePath: photo, projectID: project.id, roomID: UUID())
        XCTAssertNil(unknownRoom)
    }

    func testDeletePhotoRefusesPathsOutsideThePhotosFolder() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let photo = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let outside = root.appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: outside)
        let folder = roomFolder(project.id, room.id)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("photos/link.heic"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("photos/linked-folder"), withDestinationURL: root)

        for path in ["../../../secret.txt", "photos/../../../../secret.txt", outside.path, "room.json", "photos/../room.json", "photos/link.heic", "photos/linked-folder/secret.txt", "photos"] {
            try await store.deletePhoto(relativePath: path, projectID: project.id, roomID: room.id)
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("secret".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("room.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(photo).path))

        try await store.deletePhoto(relativePath: photo, projectID: project.id, roomID: room.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(photo).path))
    }

    func testURLsAreNilForUnknownRoomsAndMissingArtifacts() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let unknownRoom = await store.roomDirectoryURL(projectID: project.id, roomID: UUID())
        let unknownProject = await store.roomDirectoryURL(projectID: UUID(), roomID: room.id)
        let missingArtifact = await store.artifactURL(.worldMap, projectID: project.id, roomID: room.id)
        XCTAssertNil(unknownRoom)
        XCTAssertNil(unknownProject)
        XCTAssertNil(missingArtifact)
    }

    func testDefaultRootDirectoryIsApplicationSupport() throws {
        let url = try ProjectStore.defaultRootDirectory()
        XCTAssertEqual(url.lastPathComponent, "Application Support")
    }
}
