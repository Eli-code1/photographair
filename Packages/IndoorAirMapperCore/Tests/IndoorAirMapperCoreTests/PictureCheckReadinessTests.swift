import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88. The owner, on build 96 from TestFlight: "before you click review pictures the tool should be READY!" Every
/// place that opens Review Pictures waits, with a small line, until every picture it would show has its answer from the
/// people and text checks; then it opens at once with every mark on. Nothing here lets a picture go: a person still looks
/// at each one and taps Done.
final class PictureCheckReadinessTests: XCTestCase {
    private typealias Count = PictureCheckReadiness.Count

    // MARK: When the entry opens

    /// Task 102 (the owner, build 97: "It should check, not do a timeout until it's open, and then if it doesn't load in 5
    /// seconds then timeout and fail"): while the check runs, the place says the pictures are being checked, and it
    /// opens; Review Pictures then gives the checks 5 more seconds.
    func testWhileTheCheckRunsThePlaceSaysSoAndStillOpens() {
        let state = PictureCheckReadiness.state(Count(waiting: 37, unchecked: 12, couldNotCheck: 0), checkRuns: true, modelUnavailable: false)
        XCTAssertEqual(state, .checking(pictures: 12))
        XCTAssertTrue(state.opens, "opening starts the 5 seconds")
        XCTAssertEqual(PictureReviewText.automaticCheckLimit, .seconds(5))
    }

    func testItIsReadyAtOnceWhenEveryPictureHasItsAnswer() {
        let state = PictureCheckReadiness.state(Count(waiting: 37, unchecked: 0, couldNotCheck: 0), checkRuns: true, modelUnavailable: false)
        XCTAssertEqual(state, .ready)
        XCTAssertTrue(state.opens)
        XCTAssertEqual(PictureCheckReadiness.state(Count(waiting: 0, unchecked: 0, couldNotCheck: 0), checkRuns: false, modelUnavailable: true), .ready,
                       "nothing waits, so nothing to say")
    }

    /// When the people model can't load at all, the entry says so calmly and opens: the screen keeps every picture without
    /// an answer on the iPad, as before, and the person can allow one after looking.
    func testAModelThatCantLoadOpensTheEntryAndSaysSo() {
        let state = PictureCheckReadiness.state(Count(waiting: 37, unchecked: 30, couldNotCheck: 7), checkRuns: true, modelUnavailable: true)
        XCTAssertEqual(state, .couldNotCheck(pictures: 37))
        XCTAssertTrue(state.opens)
    }

    /// A picture no check could read this launch keeps no answer and stays on the iPad; the entry doesn't wait for it.
    func testAPictureNoCheckCouldReadDoesNotHoldTheEntry() {
        XCTAssertEqual(PictureCheckReadiness.state(Count(waiting: 5, unchecked: 0, couldNotCheck: 1), checkRuns: true, modelUnavailable: false),
                       .couldNotCheck(pictures: 1))
        XCTAssertEqual(PictureCheckReadiness.state(Count(waiting: 5, unchecked: 2, couldNotCheck: 1), checkRuns: true, modelUnavailable: false),
                       .checking(pictures: 2), "the others are still being checked")
    }

    /// No check runs (one that can't start would leave the entry waiting forever): the entry opens, and the screen looks
    /// at what is left as it always has, keeping anything it doesn't finish on the iPad.
    func testWithNoCheckRunningTheEntryOpensAndTheScreenLooks() {
        XCTAssertEqual(PictureCheckReadiness.state(Count(waiting: 5, unchecked: 2, couldNotCheck: 0), checkRuns: false, modelUnavailable: false), .ready)
    }

    // MARK: The texts

    func testTheProgressLineSaysHowManyPicturesAreLeft() {
        XCTAssertEqual(PictureCheckReadiness.checkingLine(pictures: 12), "Checking 12 pictures")
        XCTAssertEqual(PictureCheckReadiness.checkingLine(pictures: 1), "Checking 1 picture")
        XCTAssertEqual(PictureCheckReadiness.State.checking(pictures: 12).line, "Checking 12 pictures")
        XCTAssertNil(PictureCheckReadiness.State.ready.line)
    }

    func testTheLineForPicturesNobodyCouldCheckIsCalm() {
        // Task 107: they're marked to upload like every picture no check flagged, so the line asks for a close look.
        XCTAssertEqual(PictureCheckReadiness.couldNotCheckLine(pictures: 3), "The iPad couldn't check 3 pictures, so look at them closely before you tap Done.")
        XCTAssertEqual(PictureCheckReadiness.couldNotCheckLine(pictures: 1), "The iPad couldn't check 1 picture, so look at it closely before you tap Done.")
        XCTAssertEqual(PictureCheckReadiness.State.couldNotCheck(pictures: 3).line, PictureCheckReadiness.couldNotCheckLine(pictures: 3))
    }

    func testTheTextsAreMessagesWithTheirKinds() {
        XCTAssertEqual(AppMessage.picturesBeingChecked.kind, .information)
        XCTAssertEqual(AppMessage.picturesNotChecked.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.picturesBeingChecked.texts, [PictureCheckReadiness.checkingLine(pictures: 1), PictureCheckReadiness.checkingLine(pictures: 12)])
        XCTAssertEqual(PictureCheckReadiness.State.checking(pictures: 2).kind, .information)
        XCTAssertEqual(PictureCheckReadiness.State.couldNotCheck(pictures: 2).kind, .shouldKnow)
        XCTAssertNil(PictureCheckReadiness.State.ready.kind)
        for text in PictureCheckReadiness.allTexts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
            for word in ["text", "vision", "detect", "model", "confidence"] {
                XCTAssertFalse(text.lowercased().contains(word), "the screens never say how the marks are made: \(word) in \(text)")
            }
        }
    }

    // MARK: Counting a room

    /// A room folder with five photos: an empty wall, a person, a sign, one that can't be read, and a copy of the wall.
    private func makeRoom() throws -> URL {
        let directory = try SyncTestFixtures.temporaryDirectory("readiness")
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for (name, content) in [("wall", "an empty wall"), ("person", "a person by the door"), ("sign", "a sign on the door"), ("broken", "broken bytes"), ("wall-copy", "an empty wall")] {
            try Data(content.utf8).write(to: photos.appendingPathComponent(name + ".jpg"))
        }
        return directory
    }

    private func hash(_ name: String, in directory: URL) -> String {
        PictureReview.pictures(inRoomDirectory: directory).first { $0.relativePath.hasSuffix("/" + name + ".jpg") }!.sha256
    }

    func testARoomCountsThePicturesTheScreenWouldShowWithoutAnAnswer() async throws {
        let directory = try makeRoom()
        XCTAssertEqual(PictureReview.readinessCount(inRoomDirectory: directory), Count(waiting: 4, unchecked: 4, couldNotCheck: 0), "the copy counts once")

        let result = await PictureReview.lookAhead(inRoomDirectory: directory, checker: PicturePrecheckTests.CountingPeople(),
                                                   textChecker: PicturePrecheckTests.CountingText()) { true }
        XCTAssertEqual(PictureReview.readinessCount(inRoomDirectory: directory), Count(waiting: 4, unchecked: 1, couldNotCheck: 0),
                       "only the picture no check could read has no answer")
        XCTAssertEqual(PictureReview.readinessCount(inRoomDirectory: directory, couldNotCheck: result.failed), Count(waiting: 4, unchecked: 0, couldNotCheck: 1))

        try PictureReview.recordAsTapped([hash("broken", in: directory): .stays, hash("wall", in: directory): .send], directory: directory)
        XCTAssertEqual(PictureReview.readinessCount(inRoomDirectory: directory, couldNotCheck: result.failed), Count(waiting: 2, unchecked: 0, couldNotCheck: 0),
                       "a decided picture no longer waits")
    }

    func testAPictureWithAPersonFoundHasItsAnswerBeforeTheTextCheck() throws {
        let directory = try makeRoom()
        try SyncPeopleBook.update(inDirectory: directory) { $0.verdicts[hash("person", in: directory)] = .showsPeople }
        XCTAssertEqual(PictureReview.readinessCount(inRoomDirectory: directory).unchecked, 3)
    }

    // MARK: The screen never lets a picture without an answer go

    /// Task 102: once Review Pictures has looked, the pictures still without an answer show as not checked (the notice
    /// over the grid), also when the screen's own check ended before the 5 seconds (the model wasn't there).
    func testTheScreenKnowsWhichPicturesStillHaveNoAnswer() throws {
        let directory = try makeRoom()
        var book = SyncPeopleBook()
        let wall = hash("wall", in: directory), person = hash("person", in: directory), sign = hash("sign", in: directory)
        book.verdicts[wall] = .noPeople
        book.textBoxCounts[wall] = 0
        book.verdicts[person] = .showsPeople
        book.verdicts[sign] = .noPeople
        XCTAssertEqual(PictureReview.withoutAnAnswer(tiles: [wall, person, sign], book: book), [sign])
        book.textBoxCounts[sign] = 4
        XCTAssertEqual(PictureReview.withoutAnAnswer(tiles: [wall, person, sign], book: book), [])
    }

    /// Task 107, the owner's decision of 2026-11-25: a picture that reaches the grid without an answer (no check could read
    /// it, or it came in just then) is marked to upload, and the notice says so and how to keep one on this iPad.
    func testAPictureWithoutAnAnswerIsMarkedToUpload() {
        XCTAssertEqual(PictureReview.markWithoutAnAnswer, .send)
        let sending = PictureReviewText.incompleteChecks(sendingToLab: true)
        XCTAssertTrue(sending.contains("marked for upload to LabKey"), sending)
        XCTAssertTrue(sending.contains("keep them on this iPad"), sending)
        let sharing = PictureReviewText.incompleteChecks(sendingToLab: false)
        XCTAssertTrue(sharing.contains("allowed to share"), sharing)
        XCTAssertFalse(sharing.contains("LabKey"), sharing)
    }

    /// Task 88: a picture no check could read this launch gets its mark on the screen at once, with no second try, so the
    /// screen opens ready. Task 107: marked to upload, as no check flagged it.
    func testTheScreenDoesNotLookAgainAtAPictureNoCheckCouldRead() async throws {
        let directory = try makeRoom()
        let result = await PictureReview.lookAhead(inRoomDirectory: directory, checker: PicturePrecheckTests.CountingPeople(),
                                                   textChecker: PicturePrecheckTests.CountingText()) { true }
        let people = PicturePrecheckTests.CountingPeople()
        let marks = await PictureReview.firstMarks(for: PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: directory)), directory: directory,
                                                   checker: people, textChecker: PicturePrecheckTests.CountingText(), skipping: result.failed)
        XCTAssertTrue(people.looks.isEmpty, "\(people.looks)")
        XCTAssertEqual(marks[hash("broken", in: directory)], .send)
        XCTAssertEqual(marks[hash("wall", in: directory)], .send)
    }

    /// Task 107: when the people check can't answer (its model didn't load), the picture is marked to upload unless the
    /// text check finds writing, so the screen still runs the text check on it.
    func testThePeopleCheckFailingStillLooksForWriting() async throws {
        let directory = try makeRoom()
        let text = PicturePrecheckTests.CountingText()
        let marks = await PictureReview.firstMarks(for: PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: directory)), directory: directory,
                                                   checker: NoModel(), textChecker: text)
        XCTAssertEqual(text.looks, 4)
        XCTAssertEqual(marks.count, 4)
        XCTAssertEqual(marks[hash("sign", in: directory)], .stays, "the text check found writing")
        XCTAssertEqual(marks[hash("wall", in: directory)], .send)
        XCTAssertEqual(marks[hash("person", in: directory)], .send, "no check flagged it")
        XCTAssertEqual(marks[hash("broken", in: directory)], .send)
    }

    private struct NoModel: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool { throw CocoaError(.featureUnsupported) }
    }
}
