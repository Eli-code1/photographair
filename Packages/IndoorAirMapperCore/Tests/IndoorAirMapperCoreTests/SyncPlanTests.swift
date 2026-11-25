import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88: the owner's past scans go up on the first run after an update. With empty send records
/// one run's plan holds every project and every room on the iPad, scanned or not, in the
/// documented order: projects oldest first, each project's file before its rooms, the rooms in the
/// project's order, and inside a room the manifest's order.
final class SyncPlanTests: XCTestCase {
    /// A clock that moves one minute per question, so the projects are made in a known order.
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var time = SyncTestFixtures.day
        func now() -> Date {
            lock.withLock {
                time = time.addingTimeInterval(60)
                return time
            }
        }
    }

    private struct Store {
        let store: ProjectStore
        var projects: [Project] = []
        var rooms: [[RoomRecord]] = []
    }

    /// Three projects, five rooms: A has two scanned rooms, B one scanned and one never scanned,
    /// C one scanned room with a CO2 file.
    private func makeStore() async throws -> Store {
        let clock = Clock()
        var made = Store(store: ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("plan"), now: { clock.now() }))
        let layout: [(String, [(String, Bool)])] = [
            ("A", [("A1", true), ("A2", true)]),
            ("B", [("B1", true), ("B2 never scanned", false)]),
            ("C", [("C1", true)]),
        ]
        for (name, rooms) in layout {
            let project = try await made.store.createProject(ProjectDraft(name: name, date: SyncTestFixtures.day))
            var records: [RoomRecord] = []
            for (roomName, scanned) in rooms {
                var room = try await made.store.createRoom(projectID: project.id, name: roomName)
                if scanned {
                    room.scanStatus = .complete
                    room.scanCompletedAt = SyncTestFixtures.laterDay
                    try await made.store.saveRoom(room)
                    try await made.store.saveArtifact(Data("usdz \(roomName)".utf8), kind: .usdz, projectID: project.id, roomID: room.id)
                    let found = await made.store.roomDirectoryURL(projectID: project.id, roomID: room.id)
                    let directory = try XCTUnwrap(found)
                    let frames = directory.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
                    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
                    try Data("picture \(roomName)".utf8).write(to: frames.appendingPathComponent("frame-0001.jpg"))
                    try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()).write(to: frames.appendingPathComponent("frame-0001.json"))
                    if name == "C" {
                        try Data(CO2ReadingsFile.csv([CO2ReadingsTests.reading(0)]).utf8).write(to: directory.appendingPathComponent(CO2ReadingsFile.fileName))
                    }
                }
                records.append(room)
            }
            made.projects.append(try await made.store.loadProject(id: project.id))
            made.rooms.append(records)
        }
        return made
    }

    func testOneRunWithEmptyRecordsHoldsEveryProjectAndEveryRoom() async throws {
        let made = try await makeStore()
        let plan = try await SyncPlan.make(store: made.store, deviceID: "D")
        XCTAssertEqual(plan.projects.map(\.project.name), ["A", "B", "C"], "oldest project first")
        XCTAssertEqual(plan.projects.map { $0.rooms.map(\.room.name) }, [["A1", "A2"], ["B1", "B2 never scanned"], ["C1"]], "every room, in the project's order")
        for project in plan.projects {
            XCTAssertEqual(project.unsent.map(\.relativePath), ["project.json"])
            XCTAssertEqual(project.listsWaiting, [.projectVersions])
            for room in project.rooms {
                XCTAssertTrue(room.unsent.contains { $0.relativePath == "room.json" }, room.room.name)
                XCTAssertTrue(room.listsWaiting.contains(.roomVersions), room.room.name)
                XCTAssertEqual(room.unsent, room.manifest, "nothing was sent yet")
                XCTAssertTrue(room.unsent.allSatisfy { $0.labKeyPath.hasPrefix(SyncManifest.roomFolder(deviceID: "D", projectID: project.project.id, roomID: room.room.id) + "/") })
            }
        }
        let never = plan.projects[1].rooms[1]
        XCTAssertEqual(never.room.scanStatus, .notScanned)
        XCTAssertFalse(never.unsent.contains { $0.kind == .model || $0.kind == .scanPicture }, "a room never scanned sends its own files only")
        XCTAssertFalse(never.listsWaiting.contains(.pictures))
        for room in plan.projects.flatMap(\.rooms) where room.room.scanStatus == .complete {
            XCTAssertEqual(room.unsent.map(\.kind).filter { $0 != .roomFile }, room.room.name == "C1" ? [.sensor, .scanPicture, .scanPictureSidecar, .model] : [.scanPicture, .scanPictureSidecar, .model], room.room.name)
            XCTAssertTrue(room.listsWaiting.contains(.pictures), room.room.name)
        }
        XCTAssertTrue(plan.projects[2].rooms[0].listsWaiting.contains(.co2Readings))
        XCTAssertEqual(plan.filesLeft, plan.unsentFiles.count)
    }

    func testTheFilesOfTheRunComeProjectByProjectEachProjectFileBeforeItsRooms() async throws {
        let made = try await makeStore()
        let plan = try await SyncPlan.make(store: made.store, deviceID: "D")
        var expected: [String] = []
        for project in plan.projects {
            expected += project.unsent.map(\.labKeyPath)
            for room in project.rooms { expected += room.unsent.map(\.labKeyPath) }
        }
        XCTAssertEqual(plan.unsentFiles.map(\.labKeyPath), expected)
        let projectFiles = plan.unsentFiles.enumerated().filter { $0.element.kind == .projectFile }.map(\.offset)
        XCTAssertEqual(projectFiles.count, 3)
        XCTAssertEqual(projectFiles.first, 0, "the oldest project's file goes first")
        let rooms = plan.unsentFiles.filter { $0.relativePath == "room.json" }.map(\.labKeyPath)
        XCTAssertEqual(rooms.count, 5, "every room's room.json in one run")
    }

    func testWhatTheRecordHoldsIsLeftOutAndTheListsAreDone() async throws {
        let made = try await makeStore()
        let first = try await SyncPlan.make(store: made.store, deviceID: "D")
        let room = first.projects[0].rooms[0]
        var record = SendRecord()
        for file in room.manifest { record.record(file, answer: .created, at: SyncTestFixtures.day) }
        record.recordRows(forPaths: Set(room.manifest.map(\.labKeyPath)), at: SyncTestFixtures.day)
        for list in [SyncList.roomVersions, .ventVersions, .samplerVersions] {
            let source = list == .roomVersions ? "room.json" : "annotations.json"
            if let hash = room.manifest.first(where: { $0.relativePath == source })?.sha256 { record.recordRows(of: list, sourceHash: hash) }
        }
        try record.save(toDirectory: room.directory)
        let second = try await SyncPlan.make(store: made.store, deviceID: "D")
        XCTAssertEqual(second.projects[0].rooms[0].unsent, [])
        XCTAssertEqual(second.projects[0].rooms[0].listsWaiting, [])
        XCTAssertEqual(second.filesLeft, first.filesLeft - room.manifest.count)
        XCTAssertEqual(second.projects[0].rooms[1].unsent, second.projects[0].rooms[1].manifest, "the other rooms still wait")
    }
}

/// Task 88: the check against the lab (`-syncTestAgainstLab`) proves pictures and many rooms:
/// the demo project plus a project of two small rooms, one with a photo and a scan picture.
final class SyncCheckSeedTests: XCTestCase {
    func testTheCheckSeedsTwoProjectsWithThreeRoomsAndPictures() async throws {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("check-seed"))
        try await SyncCheckSeed.seed(into: store, jpeg: Data("jpeg bytes".utf8), now: SyncTestFixtures.day)
        let plan = try await SyncPlan.make(store: store, deviceID: "simulator-check-2026-10-22", includesTheDemo: true)
        XCTAssertEqual(plan.projects.count, 2)
        XCTAssertEqual(plan.projects.flatMap(\.rooms).count, 3)
        XCTAssertEqual(Set(plan.projects.map(\.project.name)), [DemoClassroom.projectName, SyncCheckSeed.projectName])
        let check = try XCTUnwrap(plan.projects.first { $0.project.name == SyncCheckSeed.projectName })
        XCTAssertEqual(check.rooms.map(\.room.name), SyncCheckSeed.roomNames)
        let kinds = check.rooms[0].unsent.map(\.kind)
        XCTAssertTrue(kinds.contains(.photo))
        XCTAssertTrue(kinds.contains(.scanPicture))
        XCTAssertTrue(kinds.contains(.scanPictureSidecar))
        XCTAssertEqual(check.rooms[0].unsent.first { $0.kind == .photo }?.picture?.takenAt, SyncTestFixtures.day, "the photo is in annotations.json")
        XCTAssertEqual(check.rooms[0].listsWaiting.first, .pictures)
        XCTAssertTrue(check.rooms[1].unsent.contains { $0.relativePath == "room.json" })
    }

    func testSeedingTwiceAddsNothing() async throws {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("check-seed-twice"))
        try await SyncCheckSeed.seed(into: store, jpeg: Data("jpeg".utf8), now: SyncTestFixtures.day)
        try await SyncCheckSeed.seed(into: store, jpeg: Data("jpeg".utf8), now: SyncTestFixtures.day)
        let projects = try await store.listProjects()
        XCTAssertEqual(projects.count, 2)
    }
}

/// Task 88 (code audit APP-3, SYNC-13): the made up demo project went to the lab like a recorded room, with the same fixed
/// ids on every iPad and nothing saying it is made up. Only the check against the lab sends it, on purpose.
final class SyncPlanLeavesOutTheDemoTests: XCTestCase {
    func testTheDemoProjectStaysOnTheIPad() async throws {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("demo-stays"))
        try await SyncCheckSeed.seed(into: store, jpeg: Data("jpeg bytes".utf8), now: SyncTestFixtures.day)
        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        XCTAssertEqual(plan.projects.map(\.project.name), [SyncCheckSeed.projectName], "a recorded project goes, the demo doesn't")
        XCTAssertTrue(SyncPlan.isTheDemo(DemoClassroom.make().project))
        XCTAssertFalse(SyncPlan.isTheDemo(Project(name: "Real", date: SyncTestFixtures.day, createdAt: SyncTestFixtures.day, updatedAt: SyncTestFixtures.day)))
    }
}

