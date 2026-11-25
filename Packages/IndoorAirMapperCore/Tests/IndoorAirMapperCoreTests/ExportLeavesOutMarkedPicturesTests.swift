import XCTest
@testable import IndoorAirMapperCore

/// A picture marked "Stays on this iPad" stays out of an export someone starts, the same mark the sync and
/// the research zip read. A picture nobody has decided about still goes: an export is the person's own
/// record, and they choose where it goes.
final class ExportLeavesOutMarkedPicturesTests: ExportServiceTestCase {
    private struct Room {
        var project: Project
        var hashes: [String]
        var directory: URL
    }

    /// Three photos with different bytes; the vent's reference picture is the first.
    private func makeRoom(_ store: ProjectStore) async throws -> Room {
        let (project, room) = try await makeProjectAndRoom(store)
        var annotations = RoomAnnotations(roomID: room.id)
        var hashes: [String] = []
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(found)
        for number in 1...3 {
            let path = try await store.savePhoto(Data("photo \(number)".utf8), fileExtension: "jpg", projectID: project.id, roomID: room.id)
            annotations.photos.append(PhotoAnnotation(roomID: room.id, relativePath: path, category: .hvac, note: "Note \(number)", capturedAt: PersistenceFixtures.start))
            hashes.append(try SyncManifest.sha256(ofFileAt: directory.appendingPathComponent(path)))
        }
        var vent = try PersistenceFixtures.hvac()
        vent.referencePhotoID = annotations.photos[0].id
        annotations.hvac = [vent]
        try await store.saveAnnotations(annotations, projectID: project.id)
        return Room(project: project, hashes: hashes, directory: directory)
    }

    private func exportedPhotoPaths(_ result: ExportResult) throws -> [String] {
        let photos = try XCTUnwrap(try jsonObject(result, "rooms/room-214/annotations.json")["photos"] as? [[String: Any]])
        return photos.compactMap { $0["path"] as? String }
    }

    private func entryPaths(_ result: ExportResult) throws -> [String] {
        try reader(result).entries.map(\.path)
    }

    func testAPictureMarkedToStayIsLeftOutOfEveryPartOfTheExport() async throws {
        let store = makeStore()
        let made = try await makeRoom(store)
        try PictureReview.recordAsTapped([made.hashes[0]: .stays, made.hashes[1]: .send], directory: made.directory)

        let result = try await makeService(store).exportProject(id: made.project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertFalse(try entryPaths(result).contains { $0.hasSuffix("photos/001.jpg") })
        XCTAssertEqual(try exportedPhotoPaths(result), ["photos/002.jpg", "photos/003.jpg"])
        XCTAssertFalse(try text(result, "rooms/room-214/annotations.json").contains("Note 1"))
        let hvac = try XCTUnwrap(try jsonObject(result, "rooms/room-214/annotations.json")["hvac"] as? [[String: Any]])
        XCTAssertTrue(hvac[0]["referencePhotoPath"] is NSNull, "no picture to point at")
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms[0]["photoCount"] as? Int, 2)
    }

    func testAnUnreadableReviewBookBlocksExportAndKeepsExistingBytes() async throws {
        let store = makeStore()
        let made = try await makeRoom(store)
        let book = made.directory.appendingPathComponent(SyncPeopleBook.fileName)
        let malformed = Data("incomplete decision book".utf8)
        try malformed.write(to: book)

        do {
            _ = try await makeService(store).exportProject(id: made.project.id)
            XCTFail("Export should stop when it cannot tell which photos stay")
        } catch let error as ExportError {
            XCTAssertTrue(error.localizedDescription.contains("the picture review"))
        }
        XCTAssertThrowsError(try PictureReview.recordAsTapped([made.hashes[0]: .send], directory: made.directory))
        XCTAssertEqual(try Data(contentsOf: book), malformed)
        XCTAssertTrue(try zipFilesInOutput().isEmpty)
    }

    func testAPictureNobodyDecidedAboutStillGoes() async throws {
        let store = makeStore()
        let made = try await makeRoom(store)

        let result = try await makeService(store).exportProject(id: made.project.id)

        XCTAssertEqual(try exportedPhotoPaths(result), ["photos/001.jpg", "photos/002.jpg", "photos/003.jpg"])
    }

    /// The iPad's own look only suggests a mark. Until a person taps Done the picture hasn't been decided.
    func testTheIPadsOwnLookAloneDoesNotHoldAPictureBack() async throws {
        let store = makeStore()
        let made = try await makeRoom(store)
        var book = SyncPeopleBook()
        book.verdicts[made.hashes[0]] = .showsPeople
        try book.save(toDirectory: made.directory)

        let result = try await makeService(store).exportProject(id: made.project.id)

        XCTAssertTrue(try exportedPhotoPaths(result).contains("photos/001.jpg"))
    }

    func testTheCheckItselfIsNotInTheExport() async throws {
        let store = makeStore()
        let made = try await makeRoom(store)
        try PictureReview.recordAsTapped([made.hashes[0]: .stays], directory: made.directory)

        let result = try await makeService(store).exportProject(id: made.project.id)

        XCTAssertFalse(try entryPaths(result).contains { $0.hasSuffix(SyncPeopleBook.fileName) })
    }

    func testTheExportAndTheSyncReadTheSameMark() {
        var book = SyncPeopleBook()
        book.decisions = ["stays": .stays, "goes": .send]
        // Task 88: a send goes when the person chose it or both checks found nothing.
        book.chosenByThePerson = ["goes"]
        XCTAssertTrue(book.keepsOnThisIPad(sha256: "stays"))
        XCTAssertFalse(book.lets(sha256: "stays"))
        XCTAssertFalse(book.keepsOnThisIPad(sha256: "goes"))
        XCTAssertTrue(book.lets(sha256: "goes"))
        XCTAssertFalse(book.keepsOnThisIPad(sha256: "nobody looked"))
        XCTAssertFalse(book.lets(sha256: "nobody looked"))
    }

    func testThePolicySaysWhatAnExportDoes() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let policy = try String(contentsOf: repository.appendingPathComponent("docs/PRIVACY-POLICY.md"), encoding: .utf8)
        XCTAssertFalse(policy.contains("Exports don't use the marks"))
        XCTAssertTrue(policy.contains("Exports leave out pictures marked \"Stays on this iPad\""))
    }

    /// The owner, for the Check pictures screen. The same goes for the other screen that said it.
    func testNoScreenTextSaysPlease() {
        for line in PictureReviewText.allTexts + [ReviewAirflowText.estimateNotice] {
            XCTAssertFalse(line.lowercased().contains("please"), line)
        }
    }
}
