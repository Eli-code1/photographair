import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102, Eli on 2026-11-25: "Select all should mark every one as stays on this iPad. Deselect all should remove marks
/// from everything making it available to upload." And: "No clearing one at a time. We have approval for this." One
/// button over the grid, as in Photos: "Deselect All" while any picture is marked to stay on this iPad, "Select All" when
/// none is. Both are the person's own choice for every picture, with no exceptions; single taps work as before.
final class PictureSelectAllTests: XCTestCase {
    private let tiles = ["clean", "person", "writing", "unchecked"]

    private var book: SyncPeopleBook {
        var book = SyncPeopleBook()
        book.verdicts = ["clean": .noPeople, "person": .showsPeople, "writing": .noPeople]
        book.textBoxCounts = ["clean": 0, "person": 0, "writing": 3]
        return book
    }

    /// The marks the grid opens with: the checks hold the person and the writing, the unchecked picture has no mark
    /// (task 107: shown as marked to upload), the clean one may upload.
    private var opening: [String: PictureDecision] { ["clean": .send, "person": .stays, "writing": .stays] }

    func testTheButtonSaysDeselectAllWhileAnyPictureIsMarkedToStay() {
        XCTAssertEqual(PictureReview.allButton(tiles: tiles, marks: opening), .deselectAll)
        XCTAssertEqual(PictureReview.allButton(tiles: ["clean"], marks: opening), .selectAll)
        XCTAssertEqual(PictureReview.allButton(tiles: ["clean", "unchecked"], marks: opening), .selectAll, "task 107: no mark shows as marked to upload")
        XCTAssertEqual(PictureReview.allButton(tiles: [], marks: [:]), .selectAll)
        XCTAssertEqual(PictureReviewText.allButtonTitle(.selectAll), "Select All")
        XCTAssertEqual(PictureReviewText.allButtonTitle(.deselectAll), "Deselect All")
    }

    func testDeselectAllMakesEveryPictureAvailableToUploadWithNoExceptions() {
        var grid = PictureReview.GridMarks(marks: opening)
        grid.setAll(by: .deselectAll, tiles: tiles, book: book)
        XCTAssertEqual(grid.marks, ["clean": .send, "person": .send, "writing": .send, "unchecked": .send])
        XCTAssertEqual(grid.tapped, Set(tiles), "the person's own choice for every picture")
        XCTAssertEqual(PictureReview.allButton(tiles: tiles, marks: grid.marks), .selectAll)
        let done = PictureReview.done(tiles: tiles, shown: grid.marks, tapped: grid.tapped, book: book)
        XCTAssertEqual(done.decisions, ["clean": .send, "person": .send, "writing": .send, "unchecked": .send])
        XCTAssertEqual(done.chosenByThePerson, Set(tiles))
        var saved = book
        saved.decisions = done.decisions
        saved.chosenByThePerson = done.chosenByThePerson
        XCTAssertTrue(tiles.allSatisfy { saved.lets(sha256: $0) }, "by the owner's decision of 2026-11-25")
    }

    func testSelectAllKeepsEveryPictureOnThisIPad() {
        var grid = PictureReview.GridMarks(marks: opening)
        grid.setAll(by: .selectAll, tiles: tiles, book: book)
        XCTAssertEqual(grid.marks, ["clean": .stays, "person": .stays, "writing": .stays, "unchecked": .stays])
        XCTAssertEqual(PictureReview.allButton(tiles: tiles, marks: grid.marks), .deselectAll)
        let done = PictureReview.done(tiles: tiles, shown: grid.marks, tapped: grid.tapped, book: book)
        XCTAssertEqual(Set(done.decisions.values), [.stays])
        XCTAssertEqual(done.decisions.count, 4)
    }

    func testASingleTapStillChangesOnePictureAfterwards() {
        var grid = PictureReview.GridMarks(marks: opening)
        grid.setAll(by: .selectAll, tiles: tiles, book: book)
        grid.tap("clean", to: .send, book: book)
        XCTAssertEqual(grid.marks["clean"], .send)
        XCTAssertEqual(grid.marks["person"], .stays)
    }

    func testTheButtonTextsAreInTheTable() {
        let table = Set(AppMessage.allCases.flatMap(\.texts))
        for text in [PictureReviewText.allButtonTitle(.selectAll), PictureReviewText.allButtonTitle(.deselectAll)] {
            XCTAssertTrue(table.contains(text), text)
        }
    }
}
