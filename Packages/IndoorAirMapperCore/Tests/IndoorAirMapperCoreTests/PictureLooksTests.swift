import Foundation
import ImageIO
import XCTest
@testable import IndoorAirMapperCore

/// Task 88 (code audit H3, SYNC-3 and SYNC-10): a scan picture is the camera's own landscape image, so held landscape the
/// other way round it is upside down. The people check looked four ways since 2026-11-24, the text check only three, so a
/// page or a badge in such a picture was read only upside down and sideways. Both now use one list of four looks, and
/// a zero text count from the three looks is read again for a picture still waiting.
final class PictureLooksTests: XCTestCase {
    func testBothChecksLookTheSameFourWays() {
        XCTAssertEqual(PicturePersonRule.quarterTurns, PictureLooks.quarterTurns)
        XCTAssertEqual(Set(PictureLooks.quarterTurns), [0, 1, 2, 3], "as it is, both quarter turns and upside down")
        XCTAssertEqual(PictureLooks.orientations, [.up, .right, .left, .down], "the text check's turns, in the same order")
        XCTAssertEqual(PictureLooks.orientations.count, Set(PictureLooks.orientations.map(\.rawValue)).count)
    }

    func testAZeroTextCountFromTheThreeLooksIsReadAgainForAPictureStillWaiting() throws {
        let older = Data(#"""
        {"schemaVersion":2,"verdicts":{"waits":"noPeople","decided":"noPeople"},"decisions":{"decided":"send"},
         "textBoxCounts":{"waits":0,"decided":0,"sign":2}}
        """#.utf8)
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: older)
        XCTAssertNil(book.textBoxCounts["waits"], "read again with the four looks")
        // Review C: an older "send" kept by its checks loses its three-look zero too, so it goes only after a four-look read.
        XCTAssertNil(book.textBoxCounts["decided"], "read again with the four looks before it goes")
        XCTAssertEqual(book.decisions["decided"], .send, "it doesn't come back to Review Pictures")
        // Task 107: nothing flagged it, so it may go meanwhile; the four-look read still comes, and a flag holds it.
        XCTAssertTrue(book.lets(sha256: "decided"))
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "decided", book: book))
        XCTAssertEqual(book.textBoxCounts["sign"], 2, "text found stays found")
        XCTAssertEqual(book.textCheckLooks, PictureLooks.quarterTurns.count)
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "waits", book: book))

        let again = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: JSONCoding.encoder().encode(book))
        XCTAssertEqual(again, book)
        var fresh = SyncPeopleBook()
        fresh.textBoxCounts["new"] = 0
        let read = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: JSONCoding.encoder().encode(fresh))
        XCTAssertEqual(read.textBoxCounts["new"], 0, "a count from the four looks is kept")
    }

    /// Review C: a "stays" keeps its count; it never goes anyway.
    func testAStayKeepsItsCount() throws {
        let older = Data(#"{"schemaVersion":2,"verdicts":{"kept":"noPeople"},"decisions":{"kept":"stays"},"textBoxCounts":{"kept":0}}"#.utf8)
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: older)
        XCTAssertEqual(book.textBoxCounts["kept"], 0)
    }
}
