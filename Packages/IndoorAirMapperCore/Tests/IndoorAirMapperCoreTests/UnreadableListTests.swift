import XCTest
@testable import IndoorAirMapperCore

/// Audit STORE-7: a project or room whose file can't be read (damaged, or saved by a newer build) was left out of the
/// lists with no word, so it looked deleted with every file still on the iPad. The store now says how many it left
/// out, and the two list screens say so in one calm line.
final class UnreadableListTests: ProjectStoreTestCase {
    func testTheProjectListCountsAProjectItCouldNotRead() async throws {
        let store = makeStore()
        let broken = try await store.createProject(ProjectDraft(name: "Broken", date: PersistenceFixtures.start))
        let healthy = try await store.createProject(ProjectDraft(name: "Healthy", date: PersistenceFixtures.start))
        let newer = try await store.createProject(ProjectDraft(name: "Newer", date: PersistenceFixtures.start))
        let brokenFile = projectFolder(broken.id).appendingPathComponent("project.json")
        let data = try Data(contentsOf: brokenFile)
        try data.prefix(data.count / 2).write(to: brokenFile)
        let newerFile = projectFolder(newer.id).appendingPathComponent("project.json")
        let text = try String(contentsOf: newerFile, encoding: .utf8).replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 99")
        try Data(text.utf8).write(to: newerFile)

        let listing = try await makeStore().projectListing()
        XCTAssertEqual(listing.projects.map(\.project), [healthy])
        XCTAssertEqual(listing.unreadable, 2)
        let listed = try await makeStore().listProjects().map(\.project)
        XCTAssertEqual(listed, [healthy], "the old call lists the same")
    }

    func testTheRoomListCountsARoomItCouldNotRead() async throws {
        let store = makeStore()
        let (project, kept) = try await makeProjectAndRoom(store)
        let broken = try await store.createRoom(projectID: project.id, name: "Room 215")
        try Data("{".utf8).write(to: roomFolder(project.id, broken.id).appendingPathComponent("room.json"))

        let listing = try await makeStore().roomListing(projectID: project.id)
        XCTAssertEqual(listing.rooms.map(\.room.id), [kept.id])
        XCTAssertEqual(listing.unreadable, 1)
        let projects = try await makeStore().projectListing()
        XCTAssertEqual(projects.unreadable, 0, "a project with one damaged room is still listed")
        XCTAssertEqual(projects.projects.first?.roomCount, 1)
    }

    /// Review of task 98: a room id whose room.json is gone (left after a kill during an older delete) or a project
    /// folder without its project.json (a create that failed) has no files to speak of, so it isn't counted.
    func testAnIDWithNoFileIsNotCounted() async throws {
        let store = makeStore()
        let (project, kept) = try await makeProjectAndRoom(store)
        let deleted = try await store.createRoom(projectID: project.id, name: "Room 215")
        try FileManager.default.removeItem(at: roomFolder(project.id, deleted.id))
        let empty = projectFolder(UUID())
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

        let rooms = try await makeStore().roomListing(projectID: project.id)
        XCTAssertEqual(rooms.rooms.map(\.room.id), [kept.id])
        XCTAssertEqual(rooms.unreadable, 0, "the deleted room has no files")
        let projects = try await makeStore().projectListing()
        XCTAssertEqual(projects.projects.map(\.project.id), [project.id])
        XCTAssertEqual(projects.unreadable, 0, "the empty folder holds no project")
    }

    /// First review of task 101 (minor 3): a project folder that still holds rooms but lost its project.json has files
    /// worth speaking of (pictures, readings), so the line counts it, as it did before.
    func testAFolderWithRoomsButNoProjectFileIsCounted() async throws {
        let store = makeStore()
        let (project, _) = try await makeProjectAndRoom(store)
        let healthy = try await store.createProject(ProjectDraft(name: "Healthy", date: PersistenceFixtures.start))
        try FileManager.default.removeItem(at: projectFolder(project.id).appendingPathComponent("project.json"))

        let listing = try await makeStore().projectListing()
        XCTAssertEqual(listing.projects.map(\.project.id), [healthy.id])
        XCTAssertEqual(listing.unreadable, 1, "its rooms are still on the iPad")
    }

    func testNothingLeftOutSaysNothing() async throws {
        let store = makeStore()
        let (project, _) = try await makeProjectAndRoom(store)
        let projects = try await store.projectListing()
        let rooms = try await store.roomListing(projectID: project.id)
        XCTAssertEqual(projects.unreadable, 0)
        XCTAssertEqual(rooms.unreadable, 0)
        XCTAssertNil(ProjectScreenText.unreadableProjectsLine(count: 0))
        XCTAssertNil(ProjectScreenText.unreadableRoomsLine(count: 0))
    }

    func testTheStandInsAndTheForwardingStoreSayTheSame() async throws {
        let memory = InMemoryProjectStore()
        let project = try await memory.createProject(ProjectDraft(name: "Demo", date: PersistenceFixtures.start))
        let memoryListing = try await memory.projectListing()
        XCTAssertEqual(memoryListing.projects.count, 1)
        XCTAssertEqual(memoryListing.unreadable, 0)
        let memoryRooms = try await memory.roomListing(projectID: project.id)
        XCTAssertEqual(memoryRooms.unreadable, 0)

        let disk = makeStore()
        let broken = try await disk.createProject(ProjectDraft(name: "Broken", date: PersistenceFixtures.start))
        try Data("{".utf8).write(to: projectFolder(broken.id).appendingPathComponent("project.json"))
        let forwarding = ForwardingProjectStore(disk)
        let forwarded = try await forwarding.projectListing()
        XCTAssertEqual(forwarded.unreadable, 1)
    }

    func testTheLinesAreCalmAndCountRight() {
        XCTAssertEqual(ProjectScreenText.unreadableProjectsLine(count: 1),
                       "1 project couldn't be opened, so it isn't listed here. Its files are still on the iPad.")
        XCTAssertEqual(ProjectScreenText.unreadableProjectsLine(count: 2),
                       "2 projects couldn't be opened, so they aren't listed here. Their files are still on the iPad.")
        XCTAssertEqual(ProjectScreenText.unreadableRoomsLine(count: 1),
                       "1 room couldn't be opened, so it isn't listed here. Its files are still on the iPad.")
        XCTAssertEqual(ProjectScreenText.unreadableRoomsLine(count: 3),
                       "3 rooms couldn't be opened, so they aren't listed here. Their files are still on the iPad.")
        XCTAssertEqual(AppMessage.listsLeaveOutUnreadable.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.listsLeaveOutUnreadable.kind.look, .calmLine)
        XCTAssertTrue(AppMessage.listsLeaveOutUnreadable.texts.contains(ProjectScreenText.unreadableRoomsLine(count: 1)!))
    }
}
