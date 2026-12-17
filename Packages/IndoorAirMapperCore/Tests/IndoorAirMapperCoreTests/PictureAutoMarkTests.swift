import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102 (the owner, build 97: "pictures should be automarked to be uploaded unless someone chooses to have them stay on
/// iPad"). A picture both checks found clean is marked to upload with no tap, and Done lets it go. Task 107 (the owner's
/// decision of 2026-11-25): so is one without an answer of the checks; only one with a person or writing stays unless the
/// person taps it (docs/SYNC.md).
final class PictureAutoMarkTests: XCTestCase {
    private func picture(_ sha: String) -> ReviewPicture {
        ReviewPicture(relativePath: "photos/\(sha).jpg", url: URL(fileURLWithPath: "/tmp/\(sha).jpg"), sha256: sha, kind: .photo, turnDegrees: 0)
    }

    private var book: SyncPeopleBook {
        var book = SyncPeopleBook()
        book.verdicts = ["clean": .noPeople, "person": .showsPeople, "writing": .noPeople, "halfChecked": .noPeople]
        book.textBoxCounts = ["clean": 0, "person": 0, "writing": 3]
        return book
    }

    func testACleanOrUncheckedPictureIsMarkedToUploadWithNoTapAndAFlaggedOneStays() {
        let tiles = ["clean", "person", "writing", "halfChecked", "unchecked"].map(picture)
        let marks = PictureReview.cachedMarks(for: tiles, book: book)
        XCTAssertEqual(marks["clean"], .send, "both checks found nothing: marked to upload")
        XCTAssertEqual(marks["person"], .stays)
        XCTAssertEqual(marks["writing"], .stays)
        XCTAssertEqual(marks["halfChecked"], .send, "an answer is missing, and nothing flagged it")
        XCTAssertEqual(marks["unchecked"], .send)
        XCTAssertEqual(PictureReview.markWithoutAnAnswer, .send)
    }

    func testDoneWithNoTapLetsEveryPictureButTheFlaggedOnesGo() {
        let shas = ["clean", "person", "writing", "halfChecked", "unchecked"]
        let marks = PictureReview.cachedMarks(for: shas.map(picture), book: book)
        let shown = Dictionary(uniqueKeysWithValues: shas.map { ($0, marks[$0] ?? PictureReview.markWithoutAnAnswer) })
        let done = PictureReview.done(tiles: shas, shown: shown, tapped: [], book: book)
        XCTAssertEqual(done.decisions, ["clean": .send, "person": .stays, "writing": .stays, "halfChecked": .send, "unchecked": .send])
        XCTAssertEqual(done.sentBeforeTheirChecks, 2, "the two without an answer go as marked")
        var saved = book
        saved.decisions = done.decisions
        XCTAssertTrue(saved.lets(sha256: "clean"))
        XCTAssertFalse(saved.lets(sha256: "person"))
        XCTAssertTrue(saved.lets(sha256: "unchecked"))
    }
}
