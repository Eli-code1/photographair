import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b114. The owner, 2026-11-20: "I forgot to check pictures. Can you please implement this as a feature such that
/// there is a reminder or smth so people don't forget to check picture?" The scan-finished screen and the project screen
/// say how many pictures wait for a check, with Review Pictures right there, and Settings no longer says "Everything
/// sent" while any wait. Nothing here lets a picture go: a person still looks at each one and taps Done.
final class PictureCheckReminderTests: XCTestCase {
    private func makeRoom(_ label: String = "reminder") throws -> URL {
        let directory = try SyncTestFixtures.temporaryDirectory(label)
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        let frames = directory.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        for folder in [photos, frames] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for (name, content) in [("wall", "an empty wall"), ("sign", "a sign on the door"), ("wall-copy", "an empty wall")] {
            try Data(content.utf8).write(to: photos.appendingPathComponent(name + ".jpg"))
        }
        try Data("a scan picture".utf8).write(to: frames.appendingPathComponent("frame-0001.jpg"))
        try Data("{}".utf8).write(to: frames.appendingPathComponent("frame-0001.json"))
        // A scan picture whose sidecar never came: the screen leaves it out, so the count does too.
        try Data("a stopped save".utf8).write(to: frames.appendingPathComponent("frame-0002.jpg"))
        // The room's other files, never read for the count.
        try Data(repeating: 7, count: 4096).write(to: directory.appendingPathComponent(RoomArtifact.worldMap.fileName))
        try Data(repeating: 8, count: 4096).write(to: directory.appendingPathComponent(RoomArtifact.usdz.fileName))
        return directory
    }

    // MARK: The count

    func testTheCountIsWhatCheckPicturesShows() throws {
        let directory = try makeRoom()
        let count = PictureReview.waitingCount(inRoomDirectory: directory)
        XCTAssertEqual(count, PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: directory)).count)
        XCTAssertEqual(count, 3, "the wall, the sign and the scan picture; the copy of the wall is the same picture")
    }

    func testAPictureSomeoneDecidedAboutNoLongerWaits() throws {
        let directory = try makeRoom()
        let wall = PictureReview.pictures(inRoomDirectory: directory).first { $0.relativePath.hasSuffix("/wall.jpg") }!.sha256
        let sign = PictureReview.pictures(inRoomDirectory: directory).first { $0.relativePath.hasSuffix("/sign.jpg") }!.sha256
        try PictureReview.recordAsTapped([wall: .send, sign: .stays], directory: directory)
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory), 1)
    }

    func testWhatTheLookAheadFoundIsNoDecisionSoThePicturesStillWait() throws {
        let directory = try makeRoom()
        try SyncPeopleBook.update(inDirectory: directory) { book in
            for picture in PictureReview.pictures(inRoomDirectory: directory) {
                book.verdicts[picture.sha256] = .noPeople
                book.textBoxCounts[picture.sha256] = 0
            }
        }
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory), 3)
    }

    func testCountingHashesOnlyThePicturesAndOnlyOnce() throws {
        let directory = try makeRoom()
        let hashes = PictureHashCache()
        _ = PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes)
        XCTAssertEqual(Set(hashes.hashedPaths.map { ($0 as NSString).lastPathComponent }), ["wall.jpg", "sign.jpg", "wall-copy.jpg", "frame-0001.jpg"],
                       "never the world map or the model")
        hashes.forgetWhatWasHashed()
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes), 3)
        XCTAssertTrue(hashes.hashedPaths.isEmpty, "a room with nothing new costs a listing: \(hashes.hashedPaths)")
    }

    /// The app keeps one hash cache for the launch, so a picture whose bytes changed after its check must not keep the
    /// old hash (and the old decision) from the cache. A changed picture waits for a new check, whether it was let go
    /// or kept on the iPad before, and the unchanged copy keeps its decision.
    func testAPictureChangedAfterItsCheckWaitsAgainWithTheLaunchsCache() throws {
        let directory = try makeRoom("reminder-changed")
        let hashes = PictureHashCache()
        let pictures = PictureReview.pictures(inRoomDirectory: directory)
        // The wall and its copy are one picture, so one decision.
        try PictureReview.recordAsTapped(Dictionary(pictures.map {
            ($0.sha256, $0.relativePath.hasSuffix("/sign.jpg") ? PictureDecision.stays : .send)
        }, uniquingKeysWith: { first, _ in first }), directory: directory)
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes), 0)

        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try Data("a person in front of the empty wall".utf8).write(to: photos.appendingPathComponent("wall.jpg"))
        try Data("the sign, taken again closer".utf8).write(to: photos.appendingPathComponent("sign.jpg"))

        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes), 2,
                       "the changed wall and sign wait; the copy of the old wall keeps its yes")
        XCTAssertEqual(Set(hashes.hashedPaths.map { ($0 as NSString).lastPathComponent }).intersection(["wall.jpg", "sign.jpg"]),
                       ["wall.jpg", "sign.jpg"], "both changed pictures were hashed again")
        XCTAssertEqual(Set(PictureReview.waiting(inRoomDirectory: directory).map(\.relativePath)), ["photos/wall.jpg", "photos/sign.jpg"])
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes),
                       PictureReview.waitingCount(inRoomDirectory: directory), "the cache counts what a fresh look counts")
    }

    func testARoomWithoutPicturesWaitsForNothing() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("reminder-empty")
        XCTAssertEqual(PictureReview.waitingCount(inRoomDirectory: directory), 0)
    }

    // MARK: When it reminds

    private func room(_ name: String, waiting: Int, stays: Bool = false) -> PictureCheckReminder.Room {
        PictureCheckReminder.Room(projectID: UUID(), roomID: UUID(), name: name, waiting: waiting, staysOnThisIPad: stays)
    }

    func testItRemindsOnlyWhileTheIPadSendsToTheLab() {
        XCTAssertTrue(PictureCheckReminder.reminds(sendsToLab: true, waiting: 12, staysOnThisIPad: false))
        XCTAssertFalse(PictureCheckReminder.reminds(sendsToLab: false, waiting: 12, staysOnThisIPad: false), "with sending off nothing goes, so nothing to remind")
        XCTAssertFalse(PictureCheckReminder.reminds(sendsToLab: true, waiting: 0, staysOnThisIPad: false))
        XCTAssertFalse(PictureCheckReminder.reminds(sendsToLab: true, waiting: 12, staysOnThisIPad: true), "a room that stays on the iPad sends no pictures")
    }

    func testTheRoomsThatRemindKeepTheirOrder() {
        let rooms = [room("Hall", waiting: 0), room("Living Room", waiting: 36), room("Office", waiting: 4, stays: true), room("Kitchen", waiting: 2)]
        XCTAssertEqual(PictureCheckReminder.rooms(rooms, sendsToLab: true).map(\.name), ["Living Room", "Kitchen"])
        XCTAssertTrue(PictureCheckReminder.rooms(rooms, sendsToLab: false).isEmpty)
        XCTAssertEqual(PictureCheckReminder.total(rooms, sendsToLab: true), 38)
        XCTAssertEqual(PictureCheckReminder.total(rooms, sendsToLab: false), 0)
    }

    // MARK: The words

    func testTheScanFinishedLineSaysHowManyWaitAndWhy() {
        XCTAssertEqual(PictureCheckReminder.scanLine(waiting: 36), "36 pictures from this room wait for your check before upload to LabKey.")
        XCTAssertEqual(PictureCheckReminder.scanLine(waiting: 1), "1 picture from this room waits for your check before upload to LabKey.")
    }

    func testTheProjectLineNamesTheRoomTheButtonOpens() {
        XCTAssertNil(PictureCheckReminder.projectLine(rooms: []))
        XCTAssertEqual(PictureCheckReminder.projectLine(rooms: [room("Living Room", waiting: 36)]),
                       "36 pictures from Living Room wait for your check before upload to LabKey.")
        XCTAssertEqual(PictureCheckReminder.projectLine(rooms: [room("Living Room", waiting: 1)]),
                       "1 picture from Living Room waits for your check before upload to LabKey.")
        XCTAssertEqual(PictureCheckReminder.projectLine(rooms: [room("Living Room", waiting: 36), room("Kitchen", waiting: 2)]),
                       "Pictures from Living Room and 1 other room wait for your check before upload to LabKey.")
        XCTAssertEqual(PictureCheckReminder.projectLine(rooms: [room("Living Room", waiting: 36), room("Kitchen", waiting: 2), room("Hall", waiting: 9)]),
                       "Pictures from Living Room and 2 other rooms wait for your check before upload to LabKey.")
    }

    func testTheButtonIsTheRoomScreensButton() {
        XCTAssertEqual(PictureCheckReminder.button, "Review Pictures")
        XCTAssertEqual(PictureCheckReminder.button, PictureReviewText.cardButton)
    }

    func testTheWordsAreCalmAndPlain() {
        for text in PictureCheckReminder.allTexts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
            XCTAssertFalse(text.contains("!"), text)
            for word in ["house", "home", "tracking", "frame", "coordinate", "relocalize", "features"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
    }

    func testTheMessagesHaveTheirKindAndPlace() {
        XCTAssertEqual(AppMessage.scanPicturesWait.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.scanPicturesWait.place, .scanCompletion)
        XCTAssertEqual(AppMessage.scanPicturesWait.texts, [PictureCheckReminder.scanLine(waiting: 1), PictureCheckReminder.scanLine(waiting: 36), PictureCheckReminder.button])
        XCTAssertEqual(AppMessage.projectPicturesWait.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.projectPicturesWait.place, .firstScreen)
        XCTAssertEqual(AppMessage.projectPicturesWait.texts.last, PictureCheckReminder.button)
    }

    // MARK: Settings never says "Everything sent" while pictures wait

    func testSettingsSaysHowManyPicturesWaitInPlaceOfEverythingSent() {
        XCTAssertEqual(SyncStatus.everythingSent.showing(picturesWaiting: 36), .picturesWaitForCheck(count: 36))
        XCTAssertEqual(SyncText.statusLine(.picturesWaitForCheck(count: 36)), "36 pictures wait for your check")
        XCTAssertEqual(SyncText.statusLine(.picturesWaitForCheck(count: 1)), "1 picture waits for your check")
        XCTAssertEqual(SyncText.look(of: .picturesWaitForCheck(count: 36)), .waiting, "a clock, not the green check")
        XCTAssertNotNil(SyncText.detailLine(for: .picturesWaitForCheck(count: 36), lastSentAt: nil), "the last send, or that nothing went yet")
        XCTAssertTrue(SyncText.allTexts.contains("36 pictures wait for your check"))
    }

    func testEverythingSentStaysWhenNothingWaits() {
        XCTAssertEqual(SyncStatus.everythingSent.showing(picturesWaiting: 0), .everythingSent)
    }

    func testTheOtherLinesStayAsTheyAre() {
        for status in [SyncStatus.sending(filesLeft: 4), .paused, .notSending, .waitingForWiFi, .labRefused, .tryingAgain(filesLeft: 2), .notSetUp, .held(.noConnection, filesLeft: 3)] {
            XCTAssertEqual(status.showing(picturesWaiting: 36), status, "\(status) already says it isn't done")
        }
    }

    // MARK: Review Pictures from the scan-finished screen

    func testCheckPicturesFromTheScanOpensOnTheRoomScreenRightAfter() {
        let roomID = UUID()
        let asked = Date(timeIntervalSince1970: 1_000)
        let pending = PictureCheckReminder.PendingCheck(roomID: roomID, askedAt: asked)
        XCTAssertTrue(pending.opens(roomID: roomID, at: asked.addingTimeInterval(3)))
        XCTAssertFalse(pending.opens(roomID: UUID(), at: asked.addingTimeInterval(3)), "only the room of the scan")
        XCTAssertFalse(pending.opens(roomID: roomID, at: asked.addingTimeInterval(PictureCheckReminder.PendingCheck.lastsSeconds + 1)),
                       "a request nobody picked up never opens the check out of the blue later")
    }
}
