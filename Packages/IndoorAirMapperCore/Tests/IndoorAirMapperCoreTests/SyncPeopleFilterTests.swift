import Foundation
import simd
import XCTest
@testable import IndoorAirMapperCore

/// The owner, 2026-10-27: "any photos with any people in them are not uploaded", with the check
/// and a quick look by a person. A picture goes to the lab only once a person let it go on Check
/// pictures; the check on the iPad marks the ones it thinks show people as "stays" first. A picture
/// nobody looked at waits, one marked "stays" never goes, and neither file nor Pictures row leaves.
final class SyncPeopleFilterTests: XCTestCase {
    /// Says a picture shows people when its bytes say "person"; can't read one that says "broken".
    final class StubChecker: SyncPeopleChecking, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        var questions: [String] { lock.withLock { asked } }

        func showsPeople(imageAt url: URL) async throws -> Bool {
            lock.withLock { asked.append(url.lastPathComponent) }
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            if text.contains("broken") { throw CocoaError(.fileReadCorruptFile) }
            return text.contains("person")
        }
    }

    /// These tests are about people: no picture here has text in it.
    struct NoText: SyncTextChecking {
        func textBoxCount(imageAt url: URL) async throws -> Int { 0 }
    }

    private struct Made {
        let store: ProjectStore
        let directory: URL
    }

    /// One scanned room: three scan pictures (an empty room, a person, one that can't be read) and
    /// two answered pictures (a vent, a person beside it), each with its sidecar.
    private func makeRoom() async throws -> Made {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("people"))
        let project = try await store.createProject(ProjectDraft(name: "P", date: SyncTestFixtures.day))
        var room = try await store.createRoom(projectID: project.id, name: "R")
        room.scanStatus = .complete
        room.scanCompletedAt = SyncTestFixtures.laterDay
        try await store.saveRoom(room)
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(found)
        let frames = directory.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        for (n, content) in [(1, "an empty room"), (2, "a person by the door"), (3, "broken bytes")] {
            try Data(content.utf8).write(to: frames.appendingPathComponent(String(format: "frame-%04d.jpg", n)))
            try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()).write(to: frames.appendingPathComponent(String(format: "frame-%04d.json", n)))
        }
        let answered = directory.appendingPathComponent(HVACAnsweredPictures.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: answered, withIntermediateDirectories: true)
        for (name, content) in [("vent", "a ceiling vent"), ("beside", "a person under a vent")] {
            try Data(content.utf8).write(to: answered.appendingPathComponent(name + ".jpg"))
            try Data("{}".utf8).write(to: answered.appendingPathComponent(name + ".json"))
        }
        return Made(store: store, directory: directory)
    }

    private func sent(_ made: Made) async throws -> [String] {
        let plan = try await SyncPlan.make(store: made.store, deviceID: "D", onlyCheckedPictures: true)
        return try XCTUnwrap(plan.projects.first?.rooms.first).unsent.map(\.relativePath)
    }

    private func path(_ name: String, in made: Made) -> String {
        PictureReview.pictures(inRoomDirectory: made.directory).first { $0.relativePath.hasSuffix(name) }!.sha256
    }

    func testNoPictureGoesBeforeSomeoneLooked() async throws {
        let made = try await makeRoom()
        let paths = try await sent(made)
        XCTAssertFalse(paths.contains { $0.hasPrefix(DatasetFrames.folderName + "/") || $0.hasPrefix(HVACAnsweredPictures.folderName + "/") }, "\(paths)")
        XCTAssertTrue(paths.contains("room.json"), "the room's own files still go")
        let plan = try await SyncPlan.make(store: made.store, deviceID: "D", onlyCheckedPictures: true)
        XCTAssertEqual(plan.projects.first?.rooms.first?.picturesKeptBack, 5)
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: made.directory).count, 5)
    }

    func testOlderApprovalAndHoldBothCarryForward() throws {
        let room = try SyncTestFixtures.temporaryDirectory("old-review")
        let file = room.appendingPathComponent(SyncPeopleBook.fileName)
        try Data(#"{"schemaVersion":1,"decisions":{"older-yes":"send","keep-here":"stays"}}"#.utf8).write(to: file)

        // Task 88 (the picture bug hunt, item 1, the owner's "Ask again"): an older book can't tell a tap from a default,
        // so an older "send" the checks don't back up is undecided again and waits for the person. A hold carries forward.
        let migrated = SyncPeopleBook.load(fromDirectory: room)
        XCTAssertFalse(migrated.lets(sha256: "older-yes"))
        XCTAssertNil(migrated.decisions["older-yes"], "asked again on Review Pictures")
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "older-yes", book: migrated))
        XCTAssertTrue(migrated.keepsOnThisIPad(sha256: "keep-here"))

        try PictureReview.recordAsTapped(["new-yes": .send], directory: room)
        let reviewed = SyncPeopleBook.load(fromDirectory: room)
        XCTAssertNil(reviewed.decisions["older-yes"], "the migration is saved with the next change")
        XCTAssertTrue(reviewed.lets(sha256: "new-yes"), "a person's own decision")
        XCTAssertTrue(reviewed.keepsOnThisIPad(sha256: "keep-here"))
    }

    func testOnlyApprovedPhotoMetadataAndReferencesReachTheUpload() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("photo-annotations"))
        let original = room.appendingPathComponent("annotations.json")
        var annotations = try FileStore().read(RoomAnnotations.self, from: original)
        let approved = try XCTUnwrap(annotations.photos.first)
        var kept = approved
        kept.id = UUID()
        kept.relativePath = "photos/002.heic"
        kept.note = "kept private"
        try Data("held bytes".utf8).write(to: room.appendingPathComponent(kept.relativePath))
        var waiting = kept
        waiting.id = UUID()
        waiting.relativePath = "photos/003.heic"
        waiting.note = "awaiting a look"
        try Data("unreviewed bytes".utf8).write(to: room.appendingPathComponent(waiting.relativePath))
        var vent = try PersistenceFixtures.hvac()
        vent.referencePhotoID = kept.id
        annotations.photos += [kept, waiting]
        annotations.hvac.append(vent)
        try FileStore().writeAtomically(annotations, to: original)

        let manifest = SyncTestFixtures.roomFiles(in: room)
        let approvedFile = try XCTUnwrap(manifest.first { $0.relativePath == approved.relativePath })
        let heldFile = try XCTUnwrap(manifest.first { $0.relativePath == kept.relativePath })
        try PictureReview.recordAsTapped([approvedFile.sha256: .send, heldFile.sha256: .stays], directory: room)
        let filtered = SyncPeopleFilter.apply(manifest, directory: room).manifest
        XCTAssertEqual(filtered.filter { $0.kind == .photo }.map(\.relativePath), [approved.relativePath])
        let upload = try XCTUnwrap(filtered.first { $0.relativePath == "annotations.json" })
        let payload = room.appendingPathComponent(".staged-annotations")
        try upload.stageUpload(at: payload)
        let sent = try FileStore().read(RoomAnnotations.self, from: payload)
        XCTAssertEqual(sent.photos, [approved])
        XCTAssertNil(sent.hvac.last?.referencePhotoID)
        XCTAssertEqual(try SyncManifest.sha256(ofFileAt: payload), upload.sha256)
        XCTAssertTrue(upload.labKeyPath.contains(String(upload.sha256.prefix(12))))
        XCTAssertEqual(upload.sourceSHA256, try SyncManifest.sha256(ofFileAt: original))
        XCTAssertEqual(try upload.annotationsForRows(), sent)
        XCTAssertTrue(upload.stillApprovedForUpload)
        try PictureReview.recordAsTapped([approvedFile.sha256: .stays], directory: room)
        XCTAssertFalse(upload.stillApprovedForUpload)

        let updated = SyncPeopleFilter.apply(manifest, directory: room).manifest
        let updatedUpload = try XCTUnwrap(updated.first { $0.relativePath == "annotations.json" })
        XCTAssertTrue(try updatedUpload.annotationsForRows().photos.isEmpty)
        XCTAssertNotEqual(updatedUpload.sha256, upload.sha256)
        XCTAssertEqual(updatedUpload.sourceSHA256, upload.sourceSHA256)

        var record = SendRecord()
        record.recordRows(of: .ventVersions, sourceHash: upload.sourceSHA256)
        record.recordRows(of: .samplerVersions, sourceHash: upload.sourceSHA256)
        let plannedRoom = SyncPlan.Room(
            project: SyncTestFixtures.project(), room: SyncTestFixtures.room(), samplerCount: 1,
            ventCount: 2, directory: room, manifest: updated, record: record
        )
        XCTAssertFalse(plannedRoom.listsWaiting.contains(.ventVersions))
        XCTAssertFalse(plannedRoom.listsWaiting.contains(.samplerVersions))
        XCTAssertEqual(try FileStore().read(RoomAnnotations.self, from: original), annotations)
    }

    /// Task 107: a picture the check couldn't read is marked to upload, like every picture no check flagged.
    func testTheCheckMarksPeopleAsStayingAndUnreadablePicturesToUpload() async throws {
        let made = try await makeRoom()
        let pictures = PictureReview.pictures(inRoomDirectory: made.directory)
        XCTAssertEqual(pictures.count, 5, "only pictures, never their sidecars")
        let marks = await PictureReview.firstMarks(for: pictures, directory: made.directory, checker: StubChecker(), textChecker: NoText())
        XCTAssertEqual(marks[path("frame-0001.jpg", in: made)], .send)
        XCTAssertEqual(marks[path("frame-0002.jpg", in: made)], .stays)
        XCTAssertEqual(marks[path("frame-0003.jpg", in: made)], .send, "a picture the check couldn't read is marked to upload")
        XCTAssertEqual(marks[path("vent.jpg", in: made)], .send)
        XCTAssertEqual(marks[path("beside.jpg", in: made)], .stays)
    }

    func testAfterDoneOnlyThePicturesLetGoAreSentWithTheirSidecars() async throws {
        let made = try await makeRoom()
        let pictures = PictureReview.pictures(inRoomDirectory: made.directory)
        var marks = await PictureReview.firstMarks(for: pictures, directory: made.directory, checker: StubChecker(), textChecker: NoText())
        // The person sees the vent picture shows a hand the check missed, and keeps it too.
        marks[path("vent.jpg", in: made)] = .stays
        try PictureReview.recordAsTapped(marks, directory: made.directory)
        let paths = try await sent(made)
        XCTAssertTrue(paths.contains("dataset-frames/frame-0001.jpg"))
        XCTAssertTrue(paths.contains("dataset-frames/frame-0001.json"))
        XCTAssertTrue(paths.contains("dataset-frames/frame-0003.jpg"), "task 107: the unreadable picture went as marked")
        for stays in ["dataset-frames/frame-0002.jpg", "dataset-frames/frame-0002.json",
                      "answered-pictures/vent.jpg", "answered-pictures/vent.json", "answered-pictures/beside.jpg", "answered-pictures/beside.json"] {
            XCTAssertFalse(paths.contains(stays), stays)
        }
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: made.directory), [])
    }

    func testThePersonCanLetGoAPictureTheCheckHeldBack() async throws {
        let made = try await makeRoom()
        let pictures = PictureReview.pictures(inRoomDirectory: made.directory)
        var marks = await PictureReview.firstMarks(for: pictures, directory: made.directory, checker: StubChecker(), textChecker: NoText())
        marks[path("beside.jpg", in: made)] = .send
        try PictureReview.recordAsTapped(marks, directory: made.directory)
        let paths = try await sent(made)
        XCTAssertTrue(paths.contains("answered-pictures/beside.jpg"))
    }

    func testAChangedPictureWaitsForALookAgain() async throws {
        let made = try await makeRoom()
        let pictures = PictureReview.pictures(inRoomDirectory: made.directory)
        try PictureReview.recordAsTapped(Dictionary(uniqueKeysWithValues: pictures.map { ($0.sha256, PictureDecision.send) }), directory: made.directory)
        try Data("now a person walked in".utf8).write(to: made.directory.appendingPathComponent(DatasetFrames.folderName).appendingPathComponent("frame-0001.jpg"))
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: made.directory).map(\.relativePath), ["dataset-frames/frame-0001.jpg"])
        let paths = try await sent(made)
        XCTAssertFalse(paths.contains("dataset-frames/frame-0001.jpg"))
    }

    /// The owner, 2026-11-20: "make sure if i scanned again that new pics would get checked and uploaded". The room was
    /// checked and sent; a second scan adds pictures. Only the new ones wait for a look, the reminders count them, and
    /// after that look and Done they go too.
    func testASecondScansPicturesWaitForTheirOwnLookAndThenGo() async throws {
        let made = try await makeRoom()
        let first = PictureReview.pictures(inRoomDirectory: made.directory)
        try PictureReview.recordAsTapped(Dictionary(uniqueKeysWithValues: first.map { ($0.sha256, PictureDecision.send) }), directory: made.directory)
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: made.directory), [])

        let frames = made.directory.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        try Data("the same room, scanned again".utf8).write(to: frames.appendingPathComponent("frame-0004.jpg"))
        try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()).write(to: frames.appendingPathComponent("frame-0004.json"))
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: made.directory).map(\.relativePath), ["dataset-frames/frame-0004.jpg"])
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: made.directory, hashes: PictureHashCache()), 1, "the reminders count it")
        var paths = try await sent(made)
        XCTAssertTrue(paths.contains("dataset-frames/frame-0001.jpg"), "what was checked before still goes")
        XCTAssertFalse(paths.contains("dataset-frames/frame-0004.jpg"), "the new picture waits for a look")

        let marks = await PictureReview.firstMarks(for: PictureReview.waiting(inRoomDirectory: made.directory), directory: made.directory,
                                                   checker: StubChecker(), textChecker: NoText())
        try PictureReview.recordAsTapped(marks, directory: made.directory)
        paths = try await sent(made)
        XCTAssertTrue(paths.contains("dataset-frames/frame-0004.jpg"), "after the look and Done it goes")
        XCTAssertTrue(paths.contains("dataset-frames/frame-0004.json"))
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: made.directory), [])
    }

    func testEachPictureIsCheckedOnce() async throws {
        let made = try await makeRoom()
        let checker = StubChecker()
        let pictures = PictureReview.pictures(inRoomDirectory: made.directory)
        _ = await PictureReview.firstMarks(for: pictures, directory: made.directory, checker: checker, textChecker: NoText())
        _ = await PictureReview.firstMarks(for: pictures, directory: made.directory, checker: checker, textChecker: NoText())
        XCTAssertEqual(checker.questions.filter { $0 == "frame-0002.jpg" }.count, 1, "a verdict is kept")
        XCTAssertEqual(checker.questions.filter { $0 == "frame-0003.jpg" }.count, 2, "a picture it couldn't read is asked about again")
    }

    func testTheBookStaysOnTheIPad() async throws {
        let made = try await makeRoom()
        try PictureReview.recordAsTapped([:], directory: made.directory)
        let manifest = SyncManifest.files(forRoomDirectory: made.directory, deviceID: "D", projectID: UUID(), roomID: UUID())
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.directory.appendingPathComponent(SyncPeopleBook.fileName).path))
        XCTAssertFalse(manifest.contains { $0.relativePath.contains(SyncPeopleBook.fileName) })
    }

    /// Two pictures with the same bytes are two files, each with its own id.
    func testTwoIdenticalPicturesKeepTheirOwnIDs() async throws {
        let made = try await makeRoom()
        let frames = made.directory.appendingPathComponent(DatasetFrames.folderName)
        try Data("an empty room".utf8).write(to: frames.appendingPathComponent("frame-0009.jpg"))
        try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()).write(to: frames.appendingPathComponent("frame-0009.json"))
        let pictures = PictureReview.pictures(inRoomDirectory: made.directory)
        XCTAssertEqual(Set(pictures.map(\.id)).count, pictures.count)
    }

    /// A scan picture taken with the iPad upright shows the room on its side: the screen turns it.
    func testAScanPictureIsTurnedSoTheRoomIsUpright() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("turn")
        let upright = matrix_identity_float4x4
        var sideways = matrix_identity_float4x4
        sideways.columns.0 = SIMD4(0, 1, 0, 0) // the camera's x points up the room
        sideways.columns.1 = SIMD4(-1, 0, 0, 0)
        for (name, m) in [("a", upright), ("b", sideways)] {
            let sidecar = DatasetFrameSidecar(secondsSinceScanStart: 1, savedAt: SyncTestFixtures.day, scanStartedAt: SyncTestFixtures.day, cameraTransform: m, intrinsics: nil, imageWidth: 4, imageHeight: 3)
            try JSONCoding.encoder().encode(sidecar).write(to: directory.appendingPathComponent(name + ".json"))
        }
        XCTAssertEqual(PictureReview.turn(ofSidecarAt: directory.appendingPathComponent("a.json")), 0)
        XCTAssertEqual(PictureReview.turn(ofSidecarAt: directory.appendingPathComponent("b.json")), 270)
    }
}
