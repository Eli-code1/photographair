import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 94, the Low findings of the code audit of 2026-11-24 under "Sync and privacy".
final class SyncAuditLowTests: XCTestCase {
    // MARK: SYNC-11: an approval for sharing counts for LabKey once uploads are on

    func testTheSharingLineSaysTheApprovalAlsoCountsForLabKey() {
        XCTAssertTrue(PictureReviewText.confirmSharing.contains("upload to LabKey"), PictureReviewText.confirmSharing)
        // Task 102 (Eli: "is uploaded to the lab later", not "goes to the lab later").
        XCTAssertTrue(PictureReviewText.confirmSharing.contains("if this room is uploaded to the lab later"), PictureReviewText.confirmSharing)
    }

    /// Task 102: Eli wants "is uploaded to the lab later" wherever a text says something goes to the lab later.
    func testNoTextSaysSomethingGoesToTheLabLater() {
        let pattern = try! NSRegularExpression(pattern: "\\b(go|goes|going|gone|went) to (the lab|LabKey) later", options: [.caseInsensitive])
        for text in AppMessage.allCases.flatMap(\.texts) + PictureReviewText.allTexts {
            let range = NSRange(text.startIndex..., in: text)
            XCTAssertNil(pattern.firstMatch(in: text, range: range), text)
        }
    }

    // MARK: SYNC-14: the Devices row follows the iPad's ID

    func testTheDevicesRowGoesAgainForAnotherID() {
        XCTAssertTrue(SyncRows.devicesRowDue(sentFor: nil, deviceID: "NEW"), "never sent, or sent by a build that kept only a date")
        XCTAssertTrue(SyncRows.devicesRowDue(sentFor: "OLD", deviceID: "NEW"), "a backup restored onto another iPad")
        XCTAssertFalse(SyncRows.devicesRowDue(sentFor: "NEW", deviceID: "NEW"))
    }

    // MARK: SYNC-15: a send record never makes a deleted folder again

    func testSavingARecordDoesNotMakeAFolderAgain() throws {
        let gone = try SyncTestFixtures.temporaryDirectory("record-gone").appendingPathComponent("rooms/deleted", isDirectory: true)
        XCTAssertThrowsError(try SendRecord().save(toDirectory: gone))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path), "a deleted room stays deleted")
    }

    // MARK: SYNC-16: the plan hashes a file again only when it changed

    func testThePlanHashesAnUnchangedFileOnce() throws {
        let room = try SyncTestFixtures.writeRoom(into: try SyncTestFixtures.temporaryDirectory("plan-hashes"))
        let hashes = PictureHashCache()
        let first = SyncManifest.files(forRoomDirectory: room, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, hashes: hashes)
        XCTAssertFalse(hashes.hashedPaths.isEmpty)
        hashes.forgetWhatWasHashed()
        let second = SyncManifest.files(forRoomDirectory: room, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, hashes: hashes)
        XCTAssertTrue(hashes.hashedPaths.isEmpty, "nothing read again: \(hashes.hashedPaths)")
        XCTAssertEqual(first.map(\.sha256), second.map(\.sha256))
        XCTAssertEqual(first.map(\.labKeyPath), SyncManifest.files(forRoomDirectory: room, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID).map(\.labKeyPath),
                       "the same files and names as without the cache")
    }

    // MARK: SYNC-17: an unreadable book doesn't lock the room's review

    func testDoneSetsAnUnreadableBookAsideAndStartsANewOne() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("unreadable-book")
        let book = directory.appendingPathComponent(SyncPeopleBook.fileName)
        try Data("not json".utf8).write(to: book)
        let done = PictureReview.Done(decisions: ["a": .stays], chosenByThePerson: ["a"], leftWaiting: 0)
        let setAside = try PictureReview.record(done, directory: directory)
        XCTAssertNotNil(setAside, "the unreadable book is kept under another name")
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(setAside)), Data("not json".utf8))
        XCTAssertEqual(SyncPeopleBook.load(fromDirectory: directory).decisions["a"], .stays)
        XCTAssertFalse(SyncPeopleBook.load(fromDirectory: directory).lets(sha256: "a"))
        XCTAssertNil(try PictureReview.record(done, directory: directory), "a readable book is used as it is")
    }
}
