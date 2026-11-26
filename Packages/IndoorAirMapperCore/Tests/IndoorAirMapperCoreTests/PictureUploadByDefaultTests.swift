import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 107, the owner's decision of 2026-11-25: "the default for a picture is uploaded to LabKey, and only if the model
/// flags it is it marked to not be uploaded." Every picture starts marked to upload, also one whose checks haven't
/// finished and one no check could read; only a picture the people check or the text check flagged (a person or writing)
/// starts marked to stay on this iPad. The person's own tap, Select All and Deselect All still win, and nothing uploads
/// before the person taps Done in Review Pictures.
final class PictureUploadByDefaultTests: XCTestCase {
    private func picture(_ sha: String) -> ReviewPicture {
        ReviewPicture(relativePath: "photos/\(sha).jpg", url: URL(fileURLWithPath: "/tmp/\(sha).jpg"), sha256: sha, kind: .photo, turnDegrees: 0)
    }

    /// A clean picture, one with a person, one with writing, one with only the people check's answer, one with no answer.
    private var book: SyncPeopleBook {
        var book = SyncPeopleBook()
        book.verdicts = ["clean": .noPeople, "person": .showsPeople, "writing": .noPeople, "halfChecked": .noPeople]
        book.textBoxCounts = ["clean": 0, "writing": 3]
        return book
    }

    private let all = ["clean", "person", "writing", "halfChecked", "unchecked"]

    // MARK: The one rule

    func testOnlyAFlagMarksAPictureToStay() {
        XCTAssertEqual(PictureReview.defaultMark(sha256: "clean", book: book), .send)
        XCTAssertEqual(PictureReview.defaultMark(sha256: "halfChecked", book: book), .send, "a check still missing")
        XCTAssertEqual(PictureReview.defaultMark(sha256: "unchecked", book: book), .send, "no check finished")
        XCTAssertEqual(PictureReview.defaultMark(sha256: "person", book: book), .stays, "the people check found a person")
        XCTAssertEqual(PictureReview.defaultMark(sha256: "writing", book: book), .stays, "the text check found writing")
        XCTAssertEqual(PictureReview.markWithoutAnAnswer, .send, "a picture without an answer is marked to upload")
        XCTAssertEqual(PictureReview.markWithoutAnAnswer, PictureReview.defaultMark(sha256: "new", book: SyncPeopleBook()))
    }

    func testReviewPicturesOpensWithEveryPictureMarked() {
        let marks = PictureReview.cachedMarks(for: all.map(picture), book: book)
        XCTAssertEqual(marks, ["clean": .send, "person": .stays, "writing": .stays, "halfChecked": .send, "unchecked": .send])
    }

    func testADecisionAlreadyMadeIsKept() {
        var decided = book
        decided.decisions = ["clean": .stays, "person": .send]
        decided.chosenByThePerson = ["clean", "person"]
        let marks = PictureReview.cachedMarks(for: ["clean", "person"].map(picture), book: decided)
        XCTAssertEqual(marks, ["clean": .stays, "person": .send])
    }

    // MARK: The screen's own check

    /// A picture no check could read this launch (`skipping`) is marked to upload at once, with no second try.
    func testAPictureNoCheckCouldReadIsMarkedToUpload() async throws {
        let directory = try SyncTestFixtures.temporaryDirectory("default-skipped")
        let marks = await PictureReview.firstMarks(for: [picture("broken")], directory: directory, checker: Throws(),
                                                   textChecker: Throws(), skipping: ["broken"])
        XCTAssertEqual(marks["broken"], .send)
    }

    /// Both checks throw (the file can't be read): marked to upload. The people check throws and the text check finds
    /// writing: it stays, so the text check still runs when the people check couldn't answer.
    func testTheScreensCheckMarksAPictureItCouldNotReadToUploadAndStillLooksForWriting() async throws {
        let directory = try SyncTestFixtures.temporaryDirectory("default-throws")
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("plain".utf8).write(to: photos.appendingPathComponent("plain.jpg"))
        try Data("a sign".utf8).write(to: photos.appendingPathComponent("sign.jpg"))
        let pictures = PictureReview.waiting(inRoomDirectory: directory)
        let marks = await PictureReview.firstMarks(for: pictures, directory: directory, checker: Throws(), textChecker: SignText())
        let plain = try XCTUnwrap(pictures.first { $0.relativePath.hasSuffix("plain.jpg") }).sha256
        let sign = try XCTUnwrap(pictures.first { $0.relativePath.hasSuffix("sign.jpg") }).sha256
        XCTAssertEqual(marks[plain], .send, "the people check couldn't answer and there is no writing")
        XCTAssertEqual(marks[sign], .stays, "the text check found writing")
    }

    // MARK: Done

    func testDoneWithNoTapUploadsEveryPictureButTheFlaggedOnes() {
        let marks = PictureReview.cachedMarks(for: all.map(picture), book: book)
        let shown = Dictionary(uniqueKeysWithValues: all.map { ($0, marks[$0] ?? PictureReview.markWithoutAnAnswer) })
        let done = PictureReview.done(tiles: all, shown: shown, tapped: [], book: book)
        XCTAssertEqual(done.decisions, ["clean": .send, "person": .stays, "writing": .stays, "halfChecked": .send, "unchecked": .send])
        XCTAssertEqual(done.chosenByThePerson, [])
        XCTAssertEqual(done.sentBeforeTheirChecks, 2, "for the flight recorder: two went before both checks answered")
        var saved = book
        saved.decisions = done.decisions
        XCTAssertTrue(saved.lets(sha256: "clean"))
        XCTAssertTrue(saved.lets(sha256: "halfChecked"))
        XCTAssertTrue(saved.lets(sha256: "unchecked"))
        XCTAssertFalse(saved.lets(sha256: "person"))
        XCTAssertFalse(saved.lets(sha256: "writing"))
    }

    func testTheFlightRecorderLineCountsThePicturesSentBeforeTheirChecks() {
        let done = PictureReview.done(tiles: ["unchecked"], shown: ["unchecked": .send], tapped: [], book: SyncPeopleBook())
        XCTAssertEqual(PictureReview.doneLine(done), "picture marks saved: stays=0 send=1 chosenByThePerson=0 sentBeforeTheirChecks=1")
    }

    // MARK: The person's own choices win

    func testATapWinsOverTheDefault() {
        var grid = PictureReview.GridMarks(marks: PictureReview.cachedMarks(for: all.map(picture), book: book))
        grid.tap("unchecked", to: .stays, book: book)
        grid.tap("person", to: .send, book: book)
        let done = PictureReview.done(tiles: all, shown: grid.marks, tapped: grid.tapped, book: book)
        XCTAssertEqual(done.decisions["unchecked"], .stays, "the person kept it on this iPad")
        XCTAssertEqual(done.decisions["person"], .send, "the person allowed it")
        var saved = book
        saved.decisions = done.decisions
        saved.chosenByThePerson = done.chosenByThePerson
        XCTAssertTrue(saved.lets(sha256: "person"))
        XCTAssertFalse(saved.lets(sha256: "unchecked"))
    }

    func testSelectAllKeepsEveryPictureAndDeselectAllUploadsEveryPicture() {
        let marks = PictureReview.cachedMarks(for: all.map(picture), book: book)
        XCTAssertEqual(PictureReview.allButton(tiles: all, marks: marks), .deselectAll, "the flagged ones are marked to stay")
        var grid = PictureReview.GridMarks(marks: marks)
        grid.setAll(by: .deselectAll, tiles: all, book: book)
        XCTAssertEqual(Set(grid.marks.values), [.send])
        var done = PictureReview.done(tiles: all, shown: grid.marks, tapped: grid.tapped, book: book)
        XCTAssertEqual(Set(done.decisions.values), [.send])
        XCTAssertEqual(done.chosenByThePerson, Set(all))

        XCTAssertEqual(PictureReview.allButton(tiles: all, marks: grid.marks), .selectAll)
        grid.setAll(by: .selectAll, tiles: all, book: book)
        done = PictureReview.done(tiles: all, shown: grid.marks, tapped: grid.tapped, book: book)
        XCTAssertEqual(Set(done.decisions.values), [.stays], "every picture kept on this iPad, the clean and unchecked ones too")
    }

    func testWithNoPictureFlaggedTheButtonIsSelectAll() {
        let marks = PictureReview.cachedMarks(for: ["clean", "unchecked"].map(picture), book: book)
        XCTAssertEqual(PictureReview.allButton(tiles: ["clean", "unchecked"], marks: marks), .selectAll)
        XCTAssertEqual(PictureReview.allButton(tiles: ["unchecked"], marks: [:]), .selectAll, "a picture without a mark is marked to upload")
    }

    // MARK: A late flag

    /// The grid: a picture nobody tapped that a check flags while the screen is open shows as staying.
    func testALateFlagOnAPictureNobodyTappedSwitchesItToStayOnTheGrid() {
        let tile = picture("unchecked")
        let grid = PictureReview.GridMarks(marks: PictureReview.cachedMarks(for: [tile], book: book))
        XCTAssertEqual(grid.marks["unchecked"], .send)
        var flagged = book
        flagged.verdicts["unchecked"] = .showsPeople
        XCTAssertEqual(PictureReview.marksWithNewAnswers(grid, tiles: [tile], book: flagged).marks["unchecked"], .stays)
        var tapped = grid
        tapped.tap("unchecked", to: .send, book: flagged)
        XCTAssertEqual(PictureReview.marksWithNewAnswers(tapped, tiles: [tile], book: flagged).marks["unchecked"], .send,
                       "a tap with the flag in view still wins")
    }

    /// After Done: a picture saved for upload by default, before its checks answered, is still looked at, and a flag that
    /// comes before it uploads switches it to stay on this iPad. A picture the person tapped keeps their choice.
    func testALateFlagAfterDoneSwitchesAnUntappedPictureToStay() throws {
        var saved = SyncPeopleBook()
        saved.decisions = ["unchecked": .send, "tapped": .send]
        saved.chosenByThePerson = ["tapped"]
        XCTAssertTrue(saved.lets(sha256: "unchecked"))
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "unchecked", book: saved), "the look ahead still checks it")
        XCTAssertFalse(PicturePrecheckRule.needsALook(sha256: "tapped", book: saved), "the person chose")

        saved.add(PictureLook(verdict: .noPeople, textBoxes: 2), sha256: "unchecked")
        saved.add(PictureLook(verdict: .showsPeople, textBoxes: 0), sha256: "tapped")
        XCTAssertEqual(saved.decisions["unchecked"], .stays, "the late flag switches it to stay on this iPad")
        XCTAssertFalse(saved.lets(sha256: "unchecked"))
        XCTAssertTrue(saved.keepsOnThisIPad(sha256: "unchecked"), "and an export leaves it out")
        XCTAssertEqual(saved.decisions["tapped"], .send, "the person's tap wins")
        XCTAssertTrue(saved.lets(sha256: "tapped"))
    }

    /// The same through the look ahead in the background, on the files.
    func testTheLookAheadFlagsAPictureSavedForUploadBeforeItsChecks() async throws {
        let directory = try SyncTestFixtures.temporaryDirectory("default-late-flag")
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("a person by the door".utf8).write(to: photos.appendingPathComponent("door.jpg"))
        let sha = try XCTUnwrap(PictureReview.waiting(inRoomDirectory: directory).first).sha256
        let done = PictureReview.done(tiles: [sha], shown: [sha: .send], tapped: [], book: SyncPeopleBook.load(fromDirectory: directory))
        try PictureReview.record(done, directory: directory)
        XCTAssertTrue(SyncPeopleBook.load(fromDirectory: directory).lets(sha256: sha), "Done saved it for upload")

        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: PicturePrecheckTests.CountingPeople(),
                                          textChecker: PicturePrecheckTests.CountingText()) { true }
        let after = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(after.decisions[sha], .stays)
        XCTAssertFalse(after.lets(sha256: sha))
    }

    // MARK: Nothing uploads before Done

    func testNothingUploadsBeforeDoneAndTheDefaultUploadsAfterIt() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("default-before-done"))
        let manifest = SyncTestFixtures.roomFiles(in: room)
        let frame = try XCTUnwrap(manifest.first { $0.kind == .scanPicture })
        func pictures() -> [String] {
            SyncPeopleFilter.apply(manifest, directory: room).manifest.filter { $0.kind.pictureKind != nil }.map(\.relativePath)
        }
        XCTAssertEqual(pictures(), [], "no check and no Done: nothing goes")
        try SyncPeopleBook.update(inDirectory: room) { $0.verdicts[frame.sha256] = .noPeople; $0.textBoxCounts[frame.sha256] = 0 }
        XCTAssertEqual(pictures(), [], "both checks found nothing, and still nothing goes before Done")

        try SyncPeopleBook.update(inDirectory: room) { $0.verdicts = [:]; $0.textBoxCounts = [:] }
        let done = PictureReview.done(tiles: [frame.sha256], shown: [frame.sha256: .send], tapped: [], book: SyncPeopleBook.load(fromDirectory: room))
        try PictureReview.record(done, directory: room)
        XCTAssertEqual(pictures(), [frame.relativePath], "after Done the unchecked picture uploads, as marked")
        try SyncPeopleBook.update(inDirectory: room) { $0.add(PictureLook(verdict: .showsPeople, textBoxes: nil), sha256: frame.sha256) }
        XCTAssertEqual(pictures(), [], "a late flag holds it before it uploads")
    }

    // MARK: Fakes

    private struct Throws: SyncPeopleChecking, SyncTextChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool { throw CocoaError(.fileReadCorruptFile) }
        func textBoxCount(imageAt url: URL) async throws -> Int { throw CocoaError(.fileReadCorruptFile) }
    }

    private struct SignText: SyncTextChecking {
        func textBoxCount(imageAt url: URL) async throws -> Int {
            String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("sign") ? 4 : 0
        }
    }
}
