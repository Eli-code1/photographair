import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 94 review, finding 1 (SYNC-17): Done set a book it couldn't decode aside and started an empty one, so every
/// "stays" in it was gone. The picture came back as "Will upload to LabKey", and a later Done with no tap on it sent it.
/// Eli's rule: a "stays" is never undone. Now the "stays" decisions, and their taps, go into the new book, and a book
/// that can't be read just now (the file itself) is never set aside.
final class SetAsideBookTests: XCTestCase {
    private func room(_ name: String, book: String) throws -> URL {
        let directory = try SyncTestFixtures.temporaryDirectory(name)
        try Data(book.utf8).write(to: directory.appendingPathComponent(SyncPeopleBook.fileName))
        return directory
    }

    func testAStaysInABookOfANewerBuildIsStillThereAfterDone() throws {
        let directory = try room("newer-book", book: #"""
        {"schemaVersion":3,"verdicts":{"kept":"noPeople","sent":"noPeople"},"textBoxCounts":{"kept":0,"sent":0},
         "decisions":{"kept":"stays","sent":"send"},"chosenByThePerson":["kept","sent"],"somethingNew":true}
        """#)
        let done = PictureReview.Done(decisions: ["other": .stays], chosenByThePerson: ["other"], leftWaiting: 0)
        XCTAssertNotNil(try PictureReview.record(done, directory: directory), "set aside: this build can't decode it")
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.decisions["kept"], .stays, "a stays is never undone")
        XCTAssertTrue(book.chosenByThePerson.contains("kept"), "its tap comes along")
        XCTAssertNil(book.decisions["sent"], "a send is decided again")
        XCTAssertFalse(book.lets(sha256: "sent"))
        XCTAssertEqual(book.decisions["other"], .stays)
        // The review's case: a later Done with no tap on that picture can't make it go.
        try PictureReview.record(.init(decisions: ["kept": .send], chosenByThePerson: [], leftWaiting: 0), directory: directory)
        XCTAssertEqual(SyncPeopleBook.load(fromDirectory: directory).decisions["kept"], .stays)
        XCTAssertFalse(SyncPeopleBook.load(fromDirectory: directory).lets(sha256: "kept"))
    }

    func testADamagedBookStillGivesUpItsStays() throws {
        let directory = try room("damaged-book", book: #"""
        {"schemaVersion":2,"decisions":{"kept" : "stays","sent":"send"},"chosenByThePerson":["kept"],"verdicts":{"kept":"no
        """#)
        let done = PictureReview.Done(decisions: ["other": .send], chosenByThePerson: ["other"], leftWaiting: 0)
        XCTAssertNotNil(try PictureReview.record(done, directory: directory))
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.decisions["kept"], .stays)
        XCTAssertTrue(book.chosenByThePerson.contains("kept"))
        XCTAssertNil(book.decisions["sent"])
        XCTAssertTrue(book.lets(sha256: "other"))
    }

    func testThePersonsOwnTapAtThatDoneStillDecides() throws {
        let directory = try room("tap-decides", book: #"{"schemaVersion":3,"decisions":{"kept":"stays"}}"#)
        try PictureReview.record(.init(decisions: ["kept": .send], chosenByThePerson: ["kept"], leftWaiting: 0), directory: directory)
        XCTAssertTrue(SyncPeopleBook.load(fromDirectory: directory).lets(sha256: "kept"), "they looked at it and allowed it")
    }

    func testANotTappedMarkNeverReplacesAStays() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("untapped-mark")
        try PictureReview.recordAsTapped(["kept": .stays], directory: directory)
        try PictureReview.record(.init(decisions: ["kept": .send], chosenByThePerson: [], leftWaiting: 0), directory: directory)
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.decisions["kept"], .stays)
        XCTAssertTrue(book.chosenByThePerson.contains("kept"))
    }

    func testABookThatCantBeReadJustNowIsNotSetAside() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("unreadable-file")
        // A folder in its place: it is there, but reading it fails like a file that can't be read just now.
        let book = directory.appendingPathComponent(SyncPeopleBook.fileName, isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: false)
        let done = PictureReview.Done(decisions: ["a": .send], chosenByThePerson: ["a"], leftWaiting: 0)
        XCTAssertThrowsError(try PictureReview.record(done, directory: directory))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(names, [SyncPeopleBook.fileName], "nothing set aside, nothing new")
    }
}
