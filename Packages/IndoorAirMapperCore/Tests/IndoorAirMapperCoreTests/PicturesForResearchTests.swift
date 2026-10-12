import XCTest
@testable import IndoorAirMapperCore

/// Task 71: a tester sends the saved pictures to the owner in one zip. The rule decides what goes
/// in (pictures with sidecars, three room files, a manifest) and what stays out (notes, the user's
/// own photos, world maps), and names the file.
final class PicturesForResearchTests: ExportServiceTestCase {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03])

    private func write(_ text: String, _ relative: String, in directory: URL) throws {
        let url = directory.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func writeJPEG(_ relative: String, in directory: URL) throws {
        let url = directory.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: url)
    }

    /// A room folder with everything a room can hold.
    private func makeRoomFolder(_ name: String) throws -> URL {
        let room = root.appendingPathComponent(name, isDirectory: true)
        try writeJPEG("dataset-frames/frame-0001.jpg", in: room)
        try write("{}", "dataset-frames/frame-0001.json", in: room)
        try writeJPEG("dataset-frames/frame-0002.jpg", in: room)
        try write("{}", "dataset-frames/frame-0002.json", in: room)
        try writeJPEG("dataset-frames/frame-0003.jpg", in: room)   // no sidecar: a stopped save
        let answer = UUID().uuidString
        try writeJPEG("answered-pictures/\(answer).jpg", in: room)
        try write("{}", "answered-pictures/\(answer).json", in: room)
        try write("{\"notes\":\"private\"}", "room.json", in: room)
        try write("{}", "annotations.json", in: room)
        try write("{}", "room-geometry.json", in: room)
        try write("{}", "hvac-candidates.json", in: room)
        try write("{}", "hvac-answers.json", in: room)
        try write("{}", "world-map.arworldmap", in: room)
        try write("{}", "world-map.json", in: room)
        try write("{}", "room.usdz", in: room)
        try writeJPEG("photos/001.jpg", in: room)
        try writeJPEG("training/sample.jpg", in: room)
        return room
    }

    func testTheFileNameHasTheDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 11, hour: 9))!
        XCTAssertEqual(PicturesForResearch.archiveName(date: date, timeZone: calendar.timeZone), "PhotographAir-pictures-2026-10-11.zip")
        XCTAssertEqual(PicturesForResearch.archiveFolderName(date: date, timeZone: calendar.timeZone), "PhotographAir-pictures-2026-10-11")
    }

    func testWhatIsInAndWhatIsOut() throws {
        let room = try makeRoomFolder("room-a")
        let files = PicturesForResearch.files(inRoomDirectory: room)
        XCTAssertEqual(files.filter { $0.hasPrefix("dataset-frames/") }, [
            "dataset-frames/frame-0001.jpg", "dataset-frames/frame-0001.json",
            "dataset-frames/frame-0002.jpg", "dataset-frames/frame-0002.json"
        ], "pictures with their sidecar; the one without a sidecar stays out")
        XCTAssertEqual(files.filter { $0.hasPrefix("answered-pictures/") }.count, 2)
        for name in ["annotations.json", "room-geometry.json", "hvac-candidates.json"] {
            XCTAssertTrue(files.contains(name), name)
        }
        for out in ["room.json", "hvac-answers.json", "world-map.arworldmap", "world-map.json", "room.usdz", "photos/001.jpg", "training/sample.jpg"] {
            XCTAssertFalse(files.contains(out), "\(out) stays out")
        }
        XCTAssertEqual(files.count, 4 + 2 + 3)
        XCTAssertEqual(files, files.sorted())
    }

    func testARoomWithoutFoldersOrFilesGivesNothing() throws {
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: empty), [])
        XCTAssertEqual(PicturesForResearch.pictureCount(inRoomDirectory: empty), 0)
        XCTAssertEqual(PicturesForResearch.answeredPictureCount(inRoomDirectory: empty), 0)
    }

    func testCountsAndBytes() throws {
        let room = try makeRoomFolder("room-a")
        XCTAssertEqual(PicturesForResearch.pictureCount(inRoomDirectory: room), 2)
        XCTAssertEqual(PicturesForResearch.answeredPictureCount(inRoomDirectory: room), 1)
        let expected: Int64 = 14 + 4 + 7 + 2 + 6
        XCTAssertEqual(PicturesForResearch.byteCount(inRoomDirectory: room), expected)
    }

    func testTheSizeLineRoundsToMegabytes() {
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 0), "Nothing chosen to share.")
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 10_000), "The file will be under 1 MB.")
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 12_400_000), "The file will be about 12 MB.")
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 12_600_000), "The file will be about 13 MB.")
    }

    func testTheTextsAreCalm() {
        XCTAssertEqual(PicturesForResearch.rowTitle, "Share pictures for research")
        XCTAssertEqual(PicturesForResearch.shareButtonTitle, "Share")
        XCTAssertEqual(PicturesForResearch.noteLine, "Pictures and room files only. No notes, names of people, or project notes are included.")
        for text in [PicturesForResearch.rowTitle, PicturesForResearch.noteLine, PicturesForResearch.sizeLine(bytes: 5_000_000),
                     PicturesForResearch.countsLine(pictures: 1, answered: 0), PicturesForResearch.countsLine(pictures: 12, answered: 3)] {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            for word in ["tracking", "frame", "coordinate", "relocalize", "features"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertEqual(PicturesForResearch.countsLine(pictures: 1, answered: 0), "1 picture, 0 answered pictures")
        XCTAssertEqual(PicturesForResearch.countsLine(pictures: 12, answered: 1), "12 pictures, 1 answered picture")
        XCTAssertEqual(AppMessage.settingsSharePictures.kind, .information)
        XCTAssertEqual(AppMessage.settingsSharePictures.place, .settings)
    }

    func testTheArchiveHoldsTheChosenProjectsAndAManifest() throws {
        let roomA = try makeRoomFolder("room-a")
        let roomB = try makeRoomFolder("room-b")
        let projectA = PictureShareProject(id: UUID(), name: "Engineering 214", rooms: [
            PictureShareRoom(id: UUID(), name: "Room 1", directory: roomA)
        ])
        let projectB = PictureShareProject(id: UUID(), name: "Library", rooms: [
            PictureShareRoom(id: UUID(), name: "Reading room", directory: roomB)
        ])
        let date = Date(timeIntervalSince1970: 1_791_700_000)
        let output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let url = try PicturesForResearch.makeArchive(projects: [projectA], appVersion: "1.0", build: "62", date: date, in: output)
        XCTAssertEqual(url.lastPathComponent, PicturesForResearch.archiveName(date: date))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [url.lastPathComponent], "no staging left behind")

        let reader = try ZipArchiveReader(url: url)
        let rootName = PicturesForResearch.archiveFolderName(date: date)
        let paths = reader.entries.map(\.path)
        let roomPrefix = "\(rootName)/projects/\(projectA.id.uuidString)/rooms/\(projectA.rooms[0].id.uuidString)/"
        XCTAssertTrue(paths.contains(rootName + "/manifest.json"))
        XCTAssertTrue(paths.contains(roomPrefix + "dataset-frames/frame-0001.jpg"))
        XCTAssertTrue(paths.contains(roomPrefix + "annotations.json"))
        XCTAssertTrue(paths.contains(roomPrefix + "room-geometry.json"))
        XCTAssertTrue(paths.contains(roomPrefix + "hvac-candidates.json"))
        XCTAssertEqual(paths.count, 1 + 9)
        XCTAssertFalse(paths.contains { $0.contains(projectB.id.uuidString) }, "an unchosen project is not in")
        XCTAssertFalse(paths.contains { $0.hasSuffix("room.json") || $0.contains("photos/") || $0.contains("world-map") })
        XCTAssertEqual(try reader.data(forEntryPath: roomPrefix + "dataset-frames/frame-0001.jpg"), jpeg)

        let manifest = try JSONCoding.decoder().decode(PicturesForResearchManifest.self, from: reader.data(forEntryPath: rootName + "/manifest.json"))
        XCTAssertEqual(manifest.appVersion, "1.0")
        XCTAssertEqual(manifest.build, "62")
        XCTAssertEqual(manifest.createdAt, date)
        XCTAssertEqual(manifest.pictureCount, 2)
        XCTAssertEqual(manifest.answeredPictureCount, 1)
        XCTAssertEqual(manifest.projects.map(\.name), ["Engineering 214"])
        XCTAssertEqual(manifest.projects[0].id, projectA.id)
        XCTAssertEqual(manifest.projects[0].rooms[0].name, "Room 1")
        XCTAssertEqual(manifest.projects[0].rooms[0].id, projectA.rooms[0].id)
        XCTAssertEqual(manifest.projects[0].rooms[0].pictureCount, 2)
        XCTAssertEqual(manifest.projects[0].rooms[0].answeredPictureCount, 1)
        let text = String(decoding: try reader.data(forEntryPath: rootName + "/manifest.json"), as: UTF8.self)
        XCTAssertFalse(text.contains("private"), "no room notes in the manifest")
    }

    func testNothingChosenThrows() {
        XCTAssertThrowsError(try PicturesForResearch.makeArchive(projects: [], appVersion: "1", build: "1", date: Date(), in: root))
    }

    func testTheProjectsListCountsPicturesPerProject() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store, name: "Engineering 214")
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(found)
        try writeJPEG("dataset-frames/frame-0001.jpg", in: directory)
        try write("{}", "dataset-frames/frame-0001.json", in: directory)
        let projects = await PicturesForResearch.projects(in: store)
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(projects[0].name, "Engineering 214")
        XCTAssertEqual(projects[0].pictureCount, 1)
        XCTAssertEqual(projects[0].answeredPictureCount, 0)
        XCTAssertEqual(projects[0].rooms.count, 1)
        XCTAssertGreaterThan(projects[0].byteCount, 0)
    }
}
