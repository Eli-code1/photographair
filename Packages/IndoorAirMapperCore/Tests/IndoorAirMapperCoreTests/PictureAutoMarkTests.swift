import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102 (Eli, build 97: "pictures should be automarked to be uploaded unless someone chooses to have them stay on
/// iPad"). A picture both checks found clean is marked to upload with no tap, and Done lets it go. One with a person or
/// writing, or one without an answer of the checks, stays unless the person taps it: the university approval rests on
/// that (docs/SYNC.md).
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

    func testACleanPictureIsMarkedToUploadWithNoTapAndTheOthersStay() {
        let tiles = ["clean", "person", "writing", "halfChecked", "unchecked"].map(picture)
        let marks = PictureReview.cachedMarks(for: tiles, book: book)
        XCTAssertEqual(marks["clean"], .send, "both checks found nothing: marked to upload")
        XCTAssertEqual(marks["person"], .stays)
        XCTAssertEqual(marks["writing"], .stays)
        XCTAssertNil(marks["halfChecked"], "an answer is missing, so the grid shows it as staying")
        XCTAssertNil(marks["unchecked"])
        XCTAssertEqual(PictureReview.markWithoutAnAnswer, .stays)
    }

    func testDoneWithNoTapLetsOnlyTheCleanPictureGo() {
        let shas = ["clean", "person", "writing", "halfChecked", "unchecked"]
        let marks = PictureReview.cachedMarks(for: shas.map(picture), book: book)
        let shown = Dictionary(uniqueKeysWithValues: shas.map { ($0, marks[$0] ?? PictureReview.markWithoutAnAnswer) })
        let done = PictureReview.done(tiles: shas, shown: shown, tapped: [], book: book)
        XCTAssertEqual(done.decisions, ["clean": .send, "person": .stays, "writing": .stays])
        XCTAssertEqual(done.leftWaiting, 2, "the two without an answer wait for their checks or a tap")
        var saved = book
        saved.decisions = done.decisions
        XCTAssertTrue(saved.lets(sha256: "clean"))
        XCTAssertFalse(saved.lets(sha256: "person"))
        XCTAssertFalse(saved.lets(sha256: "unchecked"))
    }
}
