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
        try letEveryPictureGo(in: room)
        return room
    }

    /// The person looked at every picture of the room and left them as "can go".
    private func letEveryPictureGo(in room: URL) throws {
        var decisions: [String: PictureDecision] = [:]
        for picture in PictureReview.pictures(inRoomDirectory: room) { decisions[picture.sha256] = .send }
        try PictureReview.record(decisions, directory: room)
    }

    /// Two scan pictures and two answered pictures with different bytes, each with its sidecar, and
    /// the room files. Nobody has looked at them.
    private func makeUncheckedRoom(_ name: String) throws -> (room: URL, hashes: [String: String]) {
        let room = root.appendingPathComponent(name, isDirectory: true)
        var hashes: [String: String] = [:]
        for path in ["dataset-frames/empty", "dataset-frames/person", "answered-pictures/vent", "answered-pictures/person"] {
            try write("the picture " + path, path + ".jpg", in: room)
            try write("{}", path + ".json", in: room)
            hashes[path] = try SyncManifest.sha256(ofFileAt: room.appendingPathComponent(path + ".jpg"))
        }
        try write("{}", "annotations.json", in: room)
        return (room, hashes)
    }

    private func zipPaths(of room: URL) throws -> [String] {
        let shared = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room)])
        let output = root.appendingPathComponent("out-" + UUID().uuidString, isDirectory: true)
        let url = try PicturesForResearch.makeArchive(projects: [shared], appVersion: "1", build: "1", date: Date(), in: output)
        return try ZipArchiveReader(url: url).entries.map(\.path)
    }

    // MARK: Sending to the lab is off

    /// Someone who said no has no Check pictures screen, so nothing can ever be let go. Sharing is
    /// their own action: every picture goes but the ones marked to stay, as in an export.
    func testWithSendingOffAPictureNobodyLookedAtIsInTheZip() throws {
        let (room, _) = try makeUncheckedRoom("off-waiting")
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room, rule: .allButMarkedToStay), [
            "annotations.json",
            "answered-pictures/person.jpg", "answered-pictures/person.json", "answered-pictures/vent.jpg", "answered-pictures/vent.json",
            "dataset-frames/empty.jpg", "dataset-frames/empty.json", "dataset-frames/person.jpg", "dataset-frames/person.json",
        ])
    }

    func testWithSendingOffAPictureMarkedToStayIsNotInTheZip() throws {
        let (room, hashes) = try makeUncheckedRoom("off-marked")
        try PictureReview.record([hashes["dataset-frames/person"]!: .stays, hashes["answered-pictures/person"]!: .stays, hashes["dataset-frames/empty"]!: .send], directory: room)
        let shared = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room, rule: .allButMarkedToStay)])
        XCTAssertEqual(shared.pictureCount, 1)
        XCTAssertEqual(shared.answeredPictureCount, 1)
        let output = root.appendingPathComponent("off-out", isDirectory: true)
        let url = try PicturesForResearch.makeArchive(projects: [shared], appVersion: "1", build: "1", date: Date(), in: output)
        let paths = try ZipArchiveReader(url: url).entries.map(\.path)
        XCTAssertFalse(paths.contains { $0.contains("person") }, "neither the picture that stays nor its sidecar: \(paths)")
        XCTAssertTrue(paths.contains { $0.hasSuffix("dataset-frames/empty.jpg") }, "\(paths)")
        XCTAssertTrue(paths.contains { $0.hasSuffix("answered-pictures/vent.jpg") }, "nobody looked at it: \(paths)")
    }

    /// The same decision an export makes, picture by picture. The iPad's own look alone holds nothing back.
    func testWithSendingOffTheZipFollowsTheMarksLikeAnExport() throws {
        let (room, hashes) = try makeUncheckedRoom("off-export")
        var book = SyncPeopleBook()
        book.verdicts[hashes["dataset-frames/person"]!] = .showsPeople
        book.decisions[hashes["answered-pictures/person"]!] = .stays
        try book.save(toDirectory: room)
        for (path, hash) in hashes {
            XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room, rule: .allButMarkedToStay).contains(path + ".jpg"), !book.keepsOnThisIPad(sha256: hash), path)
        }
    }

    /// Someone who sends still has Check pictures, so the zip keeps to what they let go.
    func testTheRuleFollowsTheAnswerAboutSending() throws {
        XCTAssertEqual(PictureShareRule(sendingDeclined: true), .allButMarkedToStay)
        XCTAssertEqual(PictureShareRule(sendingDeclined: false), .onlyLetGo)
        let (room, _) = try makeUncheckedRoom("on")
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room), ["annotations.json"])
        XCTAssertEqual(PicturesForResearch.noteLine(for: .onlyLetGo), PicturesForResearch.noteLine)
        XCTAssertEqual(PicturesForResearch.noteLine(for: .allButMarkedToStay), PicturesForResearch.noteLineSendingOff)
    }

    // MARK: Nothing to share

    /// Room files alone aren't what the person came for: no file, and the sheet says so.
    func testNoFileIsMadeWithoutAPicture() throws {
        let (room, _) = try makeUncheckedRoom("no-file")
        let project = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room)])
        XCTAssertGreaterThan(project.byteCount, 0, "the room files")
        XCTAssertFalse(PicturesForResearch.canShare([project]))
        XCTAssertFalse(PicturesForResearch.canShare([]))
        let output = root.appendingPathComponent("no-file-out", isDirectory: true)
        XCTAssertThrowsError(try PicturesForResearch.makeArchive(projects: [project], appVersion: "1", build: "1", date: Date(), in: output)) { error in
            XCTAssertEqual(error as? PicturesForResearch.ShareError, .nothingToShare)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent(PicturesForResearch.archiveName(date: Date())).path), "no empty file")
    }

    func testTheLineUnderTheProjects() throws {
        let (empty, _) = try makeUncheckedRoom("line-empty")
        let (full, _) = try makeUncheckedRoom("line-full")
        let nothing = PictureShareProject(id: UUID(), name: "A", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: empty)])
        let some = PictureShareProject(id: UUID(), name: "B", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: full, rule: .allButMarkedToStay)])
        XCTAssertTrue(PicturesForResearch.canShare([nothing, some]))
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing], chosen: [nothing]), "There are no pictures to share.")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing], chosen: []), "There are no pictures to share.")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [], chosen: []), "There are no pictures to share.")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing, some], chosen: []), "Nothing chosen to share.")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing, some], chosen: [nothing]), "Nothing chosen to share.")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [some], chosen: [some]), "The file will be under 1 MB.")
    }

    // MARK: The marks of Check pictures

    func testAPictureMarkedToStayIsNotInTheZip() throws {
        let (room, hashes) = try makeUncheckedRoom("marked")
        try PictureReview.record([
            hashes["dataset-frames/empty"]!: .send, hashes["dataset-frames/person"]!: .stays,
            hashes["answered-pictures/vent"]!: .send, hashes["answered-pictures/person"]!: .stays,
        ], directory: room)

        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room), [
            "annotations.json", "answered-pictures/vent.jpg", "answered-pictures/vent.json",
            "dataset-frames/empty.jpg", "dataset-frames/empty.json",
        ], "neither the picture that stays nor its sidecar")
        XCTAssertEqual(PicturesForResearch.pictureCount(inRoomDirectory: room), 1)
        XCTAssertEqual(PicturesForResearch.answeredPictureCount(inRoomDirectory: room), 1)
        let paths = try zipPaths(of: room)
        XCTAssertFalse(paths.contains { $0.contains("person") }, "\(paths)")
        XCTAssertTrue(paths.contains { $0.hasSuffix("dataset-frames/empty.jpg") })
    }

    func testAPictureTheCheckHeldAndNobodyClearedIsNotInTheZip() throws {
        let (room, hashes) = try makeUncheckedRoom("held")
        var book = SyncPeopleBook()
        book.verdicts[hashes["dataset-frames/person"]!] = .showsPeople
        try book.save(toDirectory: room)
        XCTAssertFalse(PicturesForResearch.files(inRoomDirectory: room).contains("dataset-frames/person.jpg"))
    }

    /// The send decision of the sync: only a picture a person let go. The check's "no people" alone
    /// doesn't let it go, and a room with no marks at all gives only its room files.
    func testAPictureNobodyLookedAtIsNotInTheZip() throws {
        let (room, hashes) = try makeUncheckedRoom("waiting")
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room), ["annotations.json"])
        var book = SyncPeopleBook()
        book.verdicts[hashes["dataset-frames/empty"]!] = .noPeople
        try book.save(toDirectory: room)
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room), ["annotations.json"])
    }

    func testAChangedPictureWaitsForAnotherLook() throws {
        let (room, hashes) = try makeUncheckedRoom("changed")
        try PictureReview.record([hashes["dataset-frames/empty"]!: .send], directory: room)
        XCTAssertTrue(PicturesForResearch.files(inRoomDirectory: room).contains("dataset-frames/empty.jpg"))
        try write("different bytes", "dataset-frames/empty.jpg", in: room)
        XCTAssertFalse(PicturesForResearch.files(inRoomDirectory: room).contains("dataset-frames/empty.jpg"))
    }

    /// The zip and the sync give the same pictures.
    func testTheZipLetsGoTheSamePicturesAsTheSync() throws {
        let (room, hashes) = try makeUncheckedRoom("same")
        try PictureReview.record([hashes["dataset-frames/empty"]!: .send, hashes["answered-pictures/person"]!: .stays], directory: room)
        let manifest = SyncManifest.files(forRoomDirectory: room, deviceID: "D", projectID: UUID(), roomID: UUID())
        let synced = SyncPeopleFilter.apply(manifest, directory: room).manifest.filter { $0.kind.pictureKind != nil }.map(\.relativePath)
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room).filter { $0.hasSuffix(".jpg") }, synced.sorted())
    }

    /// The sheet reads its numbers often, so a room holds them from when it was listed.
    func testTheSheetCountsOnlyWhatWouldGo() throws {
        let (room, hashes) = try makeUncheckedRoom("sheet")
        try PictureReview.record([hashes["dataset-frames/empty"]!: .send, hashes["dataset-frames/person"]!: .stays], directory: room)
        let project = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room)])
        XCTAssertEqual(project.pictureCount, 1)
        XCTAssertEqual(project.answeredPictureCount, 0)
        XCTAssertEqual(project.byteCount, PicturesForResearch.byteCount(inRoomDirectory: room))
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
        XCTAssertEqual(PicturesForResearch.noteLine, "Pictures you've checked and room files, with your notes on what you placed in the room. Project and room names go too. Pictures waiting or staying on the iPad aren't in it.")
        XCTAssertFalse(PicturesForResearch.noteLine.lowercased().contains("no notes"), "annotations.json holds notes")
        XCTAssertFalse(PicturesForResearch.noteLineSendingOff.lowercased().contains("no notes"), "annotations.json holds notes")
        for text in [PicturesForResearch.rowTitle, PicturesForResearch.noteLine, PicturesForResearch.noteLineSendingOff, PicturesForResearch.nothingToShareLine, PicturesForResearch.sizeLine(bytes: 5_000_000),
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
        try letEveryPictureGo(in: directory)
        let projects = await PicturesForResearch.projects(in: store)
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(projects[0].name, "Engineering 214")
        XCTAssertEqual(projects[0].pictureCount, 1)
        XCTAssertEqual(projects[0].answeredPictureCount, 0)
        XCTAssertEqual(projects[0].rooms.count, 1)
        XCTAssertGreaterThan(projects[0].byteCount, 0)
    }
}
