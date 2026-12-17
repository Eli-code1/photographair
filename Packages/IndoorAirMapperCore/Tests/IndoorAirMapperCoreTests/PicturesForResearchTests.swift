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
        let sidecar = String(decoding: try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()), as: UTF8.self)
        try writeJPEG("dataset-frames/frame-0001.jpg", in: room)
        try write(sidecar, "dataset-frames/frame-0001.json", in: room)
        try writeJPEG("dataset-frames/frame-0002.jpg", in: room)
        try write(sidecar, "dataset-frames/frame-0002.json", in: room)
        try writeJPEG("dataset-frames/frame-0003.jpg", in: room)   // no sidecar: a stopped save
        let answer = UUID().uuidString
        try writeJPEG("answered-pictures/\(answer).jpg", in: room)
        try write("{}", "answered-pictures/\(answer).json", in: room)
        try write("{\"notes\":\"private\"}", "room.json", in: room)
        let annotationRoom = UUID()
        let privatePhoto = PhotoAnnotation(roomID: annotationRoom, relativePath: "photos/001.jpg", category: .hvac,
                                           note: "Private photo note", capturedAt: Date())
        var vent = try PersistenceFixtures.hvac()
        vent.referencePhotoID = privatePhoto.id
        let annotations = RoomAnnotations(roomID: annotationRoom, hvac: [vent], photos: [privatePhoto])
        try JSONCoding.encoder().encode(annotations).write(to: room.appendingPathComponent("annotations.json"))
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
        try PictureReview.recordAsTapped(decisions, directory: room)
    }

    /// Two scan pictures and two answered pictures with different bytes, each with its sidecar, and
    /// the room files. Nobody has looked at them.
    private func makeUncheckedRoom(_ name: String) throws -> (room: URL, hashes: [String: String]) {
        let room = root.appendingPathComponent(name, isDirectory: true)
        var hashes: [String: String] = [:]
        for path in ["dataset-frames/empty", "dataset-frames/person", "answered-pictures/vent", "answered-pictures/person"] {
            try write("the picture " + path, path + ".jpg", in: room)
            if path.hasPrefix("dataset-frames/") {
                try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()).write(to: room.appendingPathComponent(path + ".json"))
            } else {
                try write("{}", path + ".json", in: room)
            }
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

    /// The owner's concern is what pictures capture, and the people check runs only on Check
    /// pictures. So the zip keeps to the marks for everyone, and nothing here can even ask about
    /// sending: nobody looked, it stays out.
    func testWithSendingOffOnlyAPictureLetGoIsInTheZip() throws {
        let (room, hashes) = try makeUncheckedRoom("off")
        try PictureReview.recordAsTapped([hashes["dataset-frames/empty"]!: .send, hashes["answered-pictures/person"]!: .stays], directory: room)
        let shared = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room)])
        XCTAssertEqual(shared.pictureCount, 1)
        XCTAssertEqual(shared.answeredPictureCount, 0)
        let output = root.appendingPathComponent("off-out", isDirectory: true)
        let url = try PicturesForResearch.makeArchive(projects: [shared], appVersion: "1", build: "1", date: Date(), in: output)
        let pictures = try ZipArchiveReader(url: url).entries.map(\.path).filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(pictures.count, 1, "\(pictures)")
        XCTAssertTrue(pictures[0].hasSuffix("dataset-frames/empty.jpg"), "\(pictures)")
    }

    // MARK: Pictures waiting for a look

    private func project(_ room: URL) -> PictureShareProject {
        PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "Room " + room.lastPathComponent, directory: room)])
    }

    /// The row says what its Check pictures screen will show: copies count once.
    func testARoomWithPicturesWaitingIsListedWithTheCountOfItsScreen() throws {
        let (room, _) = try makeUncheckedRoom("waits")
        try write("the picture answered-pictures/vent", "answered-pictures/copy.jpg", in: room)
        try write("{}", "answered-pictures/copy.json", in: room)
        let chosen = project(room)
        let rooms = PicturesForResearch.waitingRooms(in: [chosen])
        XCTAssertEqual(rooms.map(\.name), ["Room waits"])
        XCTAssertEqual(rooms.first?.projectID, chosen.id)
        XCTAssertEqual(rooms.first?.id, chosen.rooms[0].id)
        XCTAssertEqual(rooms.first?.directory, room)
        XCTAssertEqual(rooms.first?.count, 4, "five files, one of them a copy")
        XCTAssertEqual(rooms.first?.count, PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: room)).count)
    }

    func testARoomWithNothingWaitingIsNotListed() throws {
        let (room, hashes) = try makeUncheckedRoom("decided")
        XCTAssertEqual(PicturesForResearch.waitingRooms(in: [project(room)]).count, 1)
        var decisions: [String: PictureDecision] = [:]
        for hash in hashes.values { decisions[hash] = .stays }
        try PictureReview.recordAsTapped(decisions, directory: room)
        XCTAssertEqual(PicturesForResearch.waitingRooms(in: [project(room)]), [], "a picture marked to stay isn't waiting")
    }

    /// The file holds no photos and no picture without its sidecar, so checking those wouldn't put
    /// anything in it, and the sheet doesn't ask for that.
    func testARoomWhereNothingWaitingCouldGoInTheFileIsNotListed() throws {
        let room = root.appendingPathComponent("photos-only", isDirectory: true)
        try writeJPEG("photos/001.jpg", in: room)
        try writeJPEG("dataset-frames/stopped-save.jpg", in: room)
        XCTAssertFalse(PictureReview.waiting(inRoomDirectory: room).isEmpty)
        XCTAssertEqual(PicturesForResearch.waitingRooms(in: [project(room)]), [])
    }

    /// Letting a picture go on the screen is what puts it in the file.
    func testLettingAPictureGoMakesSomethingToShare() throws {
        let (room, hashes) = try makeUncheckedRoom("let-go")
        XCTAssertFalse(PicturesForResearch.canShare([project(room)]))
        try PictureReview.recordAsTapped([hashes["answered-pictures/vent"]!: .send], directory: room)
        XCTAssertTrue(PicturesForResearch.canShare([project(room)]))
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
        let bare = root.appendingPathComponent("line-bare", isDirectory: true)
        try write("{}", "annotations.json", in: bare)
        let (waitingRoom, _) = try makeUncheckedRoom("line-waiting")
        let (letGoRoom, hashes) = try makeUncheckedRoom("line-let-go")
        var decisions: [String: PictureDecision] = [:]
        for hash in hashes.values { decisions[hash] = .send }
        try PictureReview.recordAsTapped(decisions, directory: letGoRoom)
        let nothing = project(bare), waits = project(waitingRoom), some = project(letGoRoom)
        let waiting = PicturesForResearch.waitingRooms(in: [nothing, waits, some])
        let check = "Open Review Pictures first: the file includes only pictures you approve."
        let none = "No pictures to share."
        let notChosen = "Nothing chosen to share."

        XCTAssertEqual(PicturesForResearch.footerLine(projects: [], chosen: [], waiting: []), none)
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing], chosen: [nothing], waiting: []), none)
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing], chosen: [], waiting: []), none)
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [waits], chosen: [waits], waiting: waiting), check)
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [waits], chosen: [], waiting: waiting), notChosen, "there are pictures, none chosen")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [nothing, waits], chosen: [nothing], waiting: waiting), notChosen)
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [some], chosen: [], waiting: []), notChosen)
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [some], chosen: [some], waiting: []), "The file will be under 1 MB.")
        XCTAssertEqual(PicturesForResearch.footerLine(projects: [some, waits], chosen: [some, waits], waiting: waiting), "The file will be under 1 MB.", "what's let go can go now")
    }

    func testTheWaitingLineCounts() {
        XCTAssertEqual(PicturesForResearch.waitingLine(count: 1), "1 picture waits")
        XCTAssertEqual(PicturesForResearch.waitingLine(count: 5), "5 pictures wait")
    }

    // MARK: The marks of Check pictures

    func testAPictureMarkedToStayIsNotInTheZip() throws {
        let (room, hashes) = try makeUncheckedRoom("marked")
        try PictureReview.recordAsTapped([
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
        try PictureReview.recordAsTapped([hashes["dataset-frames/empty"]!: .send], directory: room)
        XCTAssertTrue(PicturesForResearch.files(inRoomDirectory: room).contains("dataset-frames/empty.jpg"))
        try write("different bytes", "dataset-frames/empty.jpg", in: room)
        XCTAssertFalse(PicturesForResearch.files(inRoomDirectory: room).contains("dataset-frames/empty.jpg"))
    }

    /// The zip and the sync give the same pictures.
    func testTheZipLetsGoTheSamePicturesAsTheSync() throws {
        let (room, hashes) = try makeUncheckedRoom("same")
        try PictureReview.recordAsTapped([hashes["dataset-frames/empty"]!: .send, hashes["answered-pictures/person"]!: .stays], directory: room)
        let manifest = SyncManifest.files(forRoomDirectory: room, deviceID: "D", projectID: UUID(), roomID: UUID())
        let synced = SyncPeopleFilter.apply(manifest, directory: room).manifest.filter { $0.kind.pictureKind != nil }.map(\.relativePath)
        XCTAssertEqual(PicturesForResearch.files(inRoomDirectory: room).filter { $0.hasSuffix(".jpg") }, synced.sorted())
    }

    /// The sheet reads its numbers often, so a room holds them from when it was listed.
    func testTheSheetCountsOnlyWhatWouldGo() throws {
        let (room, hashes) = try makeUncheckedRoom("sheet")
        try PictureReview.recordAsTapped([hashes["dataset-frames/empty"]!: .send, hashes["dataset-frames/person"]!: .stays], directory: room)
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

    /// Review of task 101 (must fix 1): the zip holds what the sync would send, never more. A scan picture's sidecar from
    /// before task b98 holds `frameTimestamp` (the camera's time since the iPad started), and hvac-candidates.json holds
    /// Vision's feature prints of candidate pictures; neither leaves the iPad this way either.
    func testTheZipHoldsNoCameraTimeAndNoFeaturePrints() throws {
        let room = root.appendingPathComponent("old-room", isDirectory: true)
        try writeJPEG("dataset-frames/frame-0001.jpg", in: room)
        try write("""
        {"schemaVersion":1,"frameTimestamp":81234.5,"savedAt":"2026-11-01T10:00:00Z","scanStartedAt":"2026-11-01T09:59:00Z",
         "imageWidth":1920,"imageHeight":1440}
        """, "dataset-frames/frame-0001.json", in: room)
        try write("""
        {"schemaVersion":1,"candidates":[{"id":"A","featurePrint":{"elements":[0.25,0.5]},"label":"grille"}]}
        """, "hvac-candidates.json", in: room)
        try letEveryPictureGo(in: room)
        let shared = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room)])
        let output = root.appendingPathComponent("out-" + UUID().uuidString, isDirectory: true)
        let url = try PicturesForResearch.makeArchive(projects: [shared], appVersion: "1", build: "1", date: Date(), in: output)
        let reader = try ZipArchiveReader(url: url)
        let sidecarPath = try XCTUnwrap(reader.entries.map(\.path).first { $0.hasSuffix("dataset-frames/frame-0001.json") })
        let candidatesPath = try XCTUnwrap(reader.entries.map(\.path).first { $0.hasSuffix("hvac-candidates.json") })
        let sidecar = String(decoding: try reader.data(forEntryPath: sidecarPath), as: UTF8.self)
        XCTAssertFalse(sidecar.contains("frameTimestamp"), sidecar)
        XCTAssertFalse(sidecar.contains("81234"), sidecar)
        XCTAssertTrue(sidecar.contains("imageWidth"), "the rest of the sidecar goes")
        let candidates = String(decoding: try reader.data(forEntryPath: candidatesPath), as: UTF8.self)
        XCTAssertFalse(candidates.contains("featurePrint"), candidates)
        XCTAssertTrue(candidates.contains("grille"), "the rest of the file goes")
    }

    /// Review 2 of task 101 (should fix 1): an answered vent picture's sidecar goes into the zip without the candidate's
    /// feature print, as the sync sends it.
    func testTheZipHoldsNoFeaturePrintInAnAnsweredPictureSidecar() throws {
        let room = root.appendingPathComponent("answered-room", isDirectory: true)
        var sidecar = SyncTestFixtures.answeredSidecar()
        sidecar.facts.featurePrint = HVACFeaturePrint(revision: 1, values: [0.25, 0.5])
        let stem = sidecar.answerID.uuidString
        try writeJPEG("answered-pictures/\(stem).jpg", in: room)
        try write(String(decoding: try JSONCoding.encoder().encode(sidecar), as: UTF8.self), "answered-pictures/\(stem).json", in: room)
        try letEveryPictureGo(in: room)
        let shared = PictureShareProject(id: UUID(), name: "P", rooms: [PictureShareRoom(id: UUID(), name: "R", directory: room)])
        let output = root.appendingPathComponent("out-" + UUID().uuidString, isDirectory: true)
        let url = try PicturesForResearch.makeArchive(projects: [shared], appVersion: "1", build: "1", date: Date(), in: output)
        let reader = try ZipArchiveReader(url: url)
        let path = try XCTUnwrap(reader.entries.map(\.path).first { $0.hasSuffix("answered-pictures/\(stem).json") })
        let written = String(decoding: try reader.data(forEntryPath: path), as: UTF8.self)
        XCTAssertFalse(written.contains("featurePrint"), written)
        XCTAssertTrue(written.contains("surfaceContext"), "the rest of the facts go")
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
        let annotationsBytes = try Data(contentsOf: room.appendingPathComponent("annotations.json")).count
        let sidecarBytes = try Data(contentsOf: room.appendingPathComponent("dataset-frames/frame-0001.json")).count
        let expected = Int64(14 + 2 * sidecarBytes + 7 + 2 + 4 + annotationsBytes)
        XCTAssertEqual(PicturesForResearch.byteCount(inRoomDirectory: room), expected)
    }

    func testTheSizeLineRoundsToMegabytes() {
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 0), "Nothing chosen to share.")
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 10_000), "The file will be under 1 MB.")
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 12_400_000), "The file will be about 12 MB.")
        XCTAssertEqual(PicturesForResearch.sizeLine(bytes: 12_600_000), "The file will be about 13 MB.")
    }

    func testTheTextsAreCalm() {
        XCTAssertEqual(PicturesForResearch.rowTitle, "Share Pictures for Research")
        XCTAssertEqual(PicturesForResearch.shareButtonTitle, "Share")
        XCTAssertEqual(PicturesForResearch.noteLine, "Pictures you've checked and room files, with your notes on what you placed in the room. Project and room names are attached as well. Pictures waiting or staying on the iPad aren't in it.")
        XCTAssertFalse(PicturesForResearch.noteLine.lowercased().contains("no notes"), "annotations.json holds notes")
        for line in [PicturesForResearch.nothingToShareLine, PicturesForResearch.checkFirstLine, PicturesForResearch.checkSectionTitle, PicturesForResearch.waitingLine(count: 1), PicturesForResearch.waitingLine(count: 5)] {
            XCTAssertTrue(AppMessage.settingsSharePictures.texts.contains(line), line)
        }
        for text in [PicturesForResearch.rowTitle, PicturesForResearch.noteLine, PicturesForResearch.nothingToShareLine, PicturesForResearch.checkFirstLine, PicturesForResearch.checkSectionTitle, PicturesForResearch.waitingLine(count: 1), PicturesForResearch.sizeLine(bytes: 5_000_000),
                     PicturesForResearch.countsLine(pictures: 1, answered: 0), PicturesForResearch.countsLine(pictures: 12, answered: 3)] {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            for word in ["tracking", "frame", "coordinate", "relocalize", "features"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertEqual(PicturesForResearch.countsLine(pictures: 1, answered: 0), "1 scan picture, 0 vent pictures")
        XCTAssertEqual(PicturesForResearch.countsLine(pictures: 12, answered: 1), "12 scan pictures, 1 vent picture")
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
        let published = url.deletingLastPathComponent()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [published.lastPathComponent])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: published.path), [url.lastPathComponent])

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
        let annotations = try JSONCoding.decoder().decode(RoomAnnotations.self, from: reader.data(forEntryPath: roomPrefix + "annotations.json"))
        XCTAssertTrue(annotations.photos.isEmpty)
        XCTAssertNil(annotations.hvac.first?.referencePhotoID)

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

    func testTwoSharesOnTheSameDayKeepTheirOwnZIPAndManifest() throws {
        let firstRoom = try makeRoomFolder("first-share")
        let secondRoom = try makeRoomFolder("second-share")
        let first = PictureShareProject(id: UUID(), name: "First", rooms: [.init(id: UUID(), name: "Room A", directory: firstRoom)])
        let second = PictureShareProject(id: UUID(), name: "Second", rooms: [.init(id: UUID(), name: "Room B", directory: secondRoom)])
        let date = Date(timeIntervalSince1970: 1_791_700_000)
        let output = root.appendingPathComponent("out", isDirectory: true)

        let firstZIP = try PicturesForResearch.makeArchive(projects: [first], appVersion: "1", build: "1", date: date, in: output)
        let firstBytes = try Data(contentsOf: firstZIP)
        let secondZIP = try PicturesForResearch.makeArchive(projects: [second], appVersion: "1", build: "1", date: date, in: output)
        XCTAssertEqual(firstZIP.lastPathComponent, secondZIP.lastPathComponent)
        XCTAssertNotEqual(firstZIP, secondZIP)
        XCTAssertEqual(try Data(contentsOf: firstZIP), firstBytes)

        let path = PicturesForResearch.archiveFolderName(date: date) + "/manifest.json"
        for (url, id) in [(firstZIP, first.id), (secondZIP, second.id)] {
            let data = try ZipArchiveReader(url: url).data(forEntryPath: path)
            let manifest = try JSONCoding.decoder().decode(PicturesForResearchManifest.self, from: data)
            XCTAssertEqual(manifest.projects.map(\.id), [id])
        }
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
