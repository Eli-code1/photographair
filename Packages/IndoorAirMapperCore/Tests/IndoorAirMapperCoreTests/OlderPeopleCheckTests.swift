import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 94 (code audit SYNC-10): `people-check.json` kept the people check's answers with no note of which check gave
/// them. A picture that waited through the update to build 96 kept the "no people" of Apple's check (955 of 1,000
/// caught) and was never shown to RF-DETR (981 of 1,000). Now the book says which people check answered
/// (`peopleCheckModel`), and an older check's answer is dropped for a picture still waiting, or one whose "send" the
/// person didn't tap, so the current check looks again. A "stays" keeps its answer.
final class OlderPeopleCheckTests: XCTestCase {
    func testAnOlderPeopleChecksAnswerIsAskedAgain() throws {
        // A book of build 96 or before: no textCheckLooks and no peopleCheckModel.
        let older = Data(#"""
        {"schemaVersion":2,"verdicts":{"waits":"noPeople","held":"showsPeople","sent":"noPeople","kept":"noPeople"},
         "textBoxCounts":{"waits":0,"held":0,"sent":0,"kept":0},"decisions":{"sent":"send","kept":"stays"}}
        """#.utf8)
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: older)
        XCTAssertNil(book.verdicts["waits"], "looked at again by today's check")
        XCTAssertNil(book.verdicts["held"], "Apple's person outline held plain walls: looked at again")
        XCTAssertNil(book.verdicts["sent"], "a send nobody tapped is looked at again by today's check")
        XCTAssertEqual(book.decisions["sent"], .send)
        // Task 107: nothing flagged it, so it may go meanwhile; today's check still looks and a flag holds it.
        XCTAssertTrue(book.lets(sha256: "sent"))
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "sent", book: book))
        XCTAssertEqual(book.verdicts["kept"], .noPeople, "a stay never goes; its answer stays")
        XCTAssertEqual(book.peopleCheckModel, SyncPeopleBook.currentPeopleCheckModel)
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "waits", book: book))
    }

    func testATappedSendKeepsItsAnswer() throws {
        let older = Data(#"{"schemaVersion":2,"verdicts":{"a":"showsPeople"},"decisions":{"a":"send"},"chosenByThePerson":["a"],"textBoxCounts":{"a":0},"textCheckLooks":3}"#.utf8)
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: older)
        XCTAssertTrue(book.lets(sha256: "a"), "the person's own tap decides")
    }

    /// Review finding 2: only a book that says `peopleCheckModel` holds today's people answers. One with `textCheckLooks`
    /// and no model number came from a dev copy of build-2 between tasks 88 and 94, which may have kept build 95's
    /// answers, so it is read again too.
    func testABookWithoutTheModelNumberIsAskedAgainEvenWithTextCheckLooks() throws {
        let devCopy = Data(#"{"schemaVersion":2,"verdicts":{"waits":"noPeople"},"decisions":{},"chosenByThePerson":[],"textBoxCounts":{"waits":0},"textCheckLooks":4}"#.utf8)
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: devCopy)
        XCTAssertNil(book.verdicts["waits"])
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "waits", book: book))
    }

    func testABookWithTodaysModelNumberKeepsItsPeopleAnswers() throws {
        let today = Data(#"{"schemaVersion":2,"verdicts":{"waits":"noPeople"},"decisions":{},"chosenByThePerson":[],"textBoxCounts":{"waits":0},"textCheckLooks":4,"peopleCheckModel":2}"#.utf8)
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: today)
        XCTAssertEqual(book.verdicts["waits"], .noPeople)
        let again = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: JSONCoding.encoder().encode(book))
        XCTAssertEqual(again, book)
    }
}
