import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88, the bug hunt of 2026-11-24 (bughunt-pictures-sync.md, item 1): on build 96 Review Pictures turned every
/// picture its checks hadn't finished into "Will upload" after 5 seconds, read the look ahead's answers only at opening,
/// and Done wrote every tile's mark as the person's decision, defaults included. Six pictures that had to stay (two with
/// Eli's arm, four with text) went to the lab. Now an unchecked picture never becomes send, answers that come while the
/// screen is open are picked up, Done records only a finished check's mark or the person's own tap, and the checks'
/// answers hold a picture even under a send decision unless the person tapped that picture.
final class PictureDoneTests: XCTestCase {
    private func book(_ build: (inout SyncPeopleBook) -> Void) -> SyncPeopleBook {
        var book = SyncPeopleBook()
        build(&book)
        return book
    }

    // MARK: What goes to the lab

    func testASendDecisionOnAPictureWithAPersonIsHeldUnlessThePersonTappedIt() {
        var held = book { $0.decisions["arm"] = .send; $0.verdicts["arm"] = .showsPeople; $0.textBoxCounts["arm"] = 0 }
        XCTAssertFalse(held.lets(sha256: "arm"), "the check found a person, and nobody chose to let it go")
        held.chosenByThePerson.insert("arm")
        XCTAssertTrue(held.lets(sha256: "arm"), "the person tapped this picture and allowed it")
    }

    func testASendDecisionOnAPictureWithTextIsHeldUnlessThePersonTappedIt() {
        var held = book { $0.decisions["sign"] = .send; $0.verdicts["sign"] = .noPeople; $0.textBoxCounts["sign"] = 1 }
        XCTAssertFalse(held.lets(sha256: "sign"))
        held.chosenByThePerson.insert("sign")
        XCTAssertTrue(held.lets(sha256: "sign"))
    }

    func testASendDecisionWithoutAFinishedCheckIsHeldUntilTheChecksFindNothing() {
        var unchecked = book { $0.decisions["new"] = .send }
        XCTAssertFalse(unchecked.lets(sha256: "new"), "build 96's defaults: send without a check")
        unchecked.verdicts["new"] = .noPeople
        XCTAssertFalse(unchecked.lets(sha256: "new"), "the text check is still missing")
        unchecked.textBoxCounts["new"] = 0
        XCTAssertTrue(unchecked.lets(sha256: "new"), "both checks found nothing, and Done said send")
    }

    func testAStaysDecisionNeverGoesWhateverTheChecksSay() {
        let kept = book { $0.decisions["wall"] = .stays; $0.verdicts["wall"] = .noPeople; $0.textBoxCounts["wall"] = 0; $0.chosenByThePerson.insert("wall") }
        XCTAssertFalse(kept.lets(sha256: "wall"))
        XCTAssertTrue(kept.keepsOnThisIPad(sha256: "wall"))
    }

    /// The look ahead checks a picture whose send decision isn't trusted yet, so it goes once both checks find nothing,
    /// and stays when one finds something.
    func testAnUntrustedSendDecisionNeedsALookAndATrustedOneDoesNot() {
        var book = book { $0.decisions["new"] = .send }
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "new", book: book))
        book.chosenByThePerson.insert("new")
        XCTAssertFalse(PicturePrecheckRule.needsALook(sha256: "new", book: book), "the person chose; nothing to wait for")
        book.chosenByThePerson = []
        book.verdicts["new"] = .noPeople
        book.textBoxCounts["new"] = 0
        XCTAssertFalse(PicturePrecheckRule.needsALook(sha256: "new", book: book))
    }

    func testTheBookKeepsWhoChoseAndAnOlderBookReadsAsNobody() throws {
        var book = SyncPeopleBook()
        book.decisions["a"] = .send
        book.chosenByThePerson = ["a"]
        let data = try JSONCoding.encoder().encode(book)
        XCTAssertEqual(try JSONCoding.decoder().decode(SyncPeopleBook.self, from: data), book)
        let older = Data(#"{"schemaVersion":2,"verdicts":{},"decisions":{"a":"send"},"textBoxCounts":{}}"#.utf8)
        let read = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: older)
        XCTAssertEqual(read.chosenByThePerson, [], "build 96 couldn't tell a tap from a default")
        XCTAssertFalse(read.lets(sha256: "a"), "so its send decisions wait for the checks")
    }

    // MARK: What Done records

    func testDoneRecordsAFinishedChecksMarkAndThePersonsTapsOnly() {
        let book = book {
            $0.verdicts["wall"] = .noPeople; $0.textBoxCounts["wall"] = 0
            $0.verdicts["arm"] = .showsPeople
            $0.verdicts["sign"] = .noPeople; $0.textBoxCounts["sign"] = 2
        }
        let shown: [String: PictureDecision] = ["wall": .send, "arm": .stays, "sign": .stays, "slow": .stays, "tapped": .send]
        let done = PictureReview.done(tiles: ["wall", "arm", "sign", "slow", "tapped"], shown: shown, tapped: ["tapped"], book: book)
        XCTAssertEqual(done.decisions, ["wall": .send, "arm": .stays, "sign": .stays, "tapped": .send])
        XCTAssertNil(done.decisions["slow"], "no check finished and nobody tapped it: it stays undecided and waits")
        XCTAssertEqual(done.chosenByThePerson, ["tapped"])
        XCTAssertEqual(done.leftWaiting, 1)
    }

    /// A check that finished after the screen last drew its mark still counts: the book's answer is newest.
    func testDoneUsesTheNewestAnswerOverAnOldMarkOnTheScreen() {
        let book = book { $0.verdicts["late"] = .showsPeople; $0.textBoxCounts["late"] = 0 }
        let done = PictureReview.done(tiles: ["late"], shown: ["late": .send], tapped: [], book: book)
        XCTAssertEqual(done.decisions["late"], .stays)
    }

    /// Review D: a tile the grid showed as "Stays" is never saved as "send" by a check that finished just before Done; it
    /// waits. A check that holds a picture shown as "send" still saves "stays".
    func testDoneNeverSavesSendForATileShownAsStays() {
        let clean = book { $0.verdicts["late"] = .noPeople; $0.textBoxCounts["late"] = 0 }
        let done = PictureReview.done(tiles: ["late"], shown: ["late": .stays], tapped: [], book: clean)
        XCTAssertNil(done.decisions["late"], "it waits for the next look")
        XCTAssertEqual(done.leftWaiting, 1)
        XCTAssertEqual(PictureReview.done(tiles: ["late"], shown: ["late": .send], tapped: [], book: clean).decisions["late"], .send)
    }

    func testATapAlwaysWinsAndIsRemembered() {
        let book = book { $0.verdicts["arm"] = .showsPeople; $0.textBoxCounts["arm"] = 0 }
        let done = PictureReview.done(tiles: ["arm"], shown: ["arm": .send], tapped: ["arm"], book: book)
        XCTAssertEqual(done.decisions["arm"], .send)
        XCTAssertEqual(done.chosenByThePerson, ["arm"])
    }

    func testRecordingDoneKeepsTheTapsAndLeavesTheRestWaiting() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("done")
        try SyncPeopleBook.update(inDirectory: directory) { $0.verdicts["arm"] = .showsPeople; $0.textBoxCounts["arm"] = 0 }
        let done = PictureReview.done(tiles: ["arm", "slow"], shown: ["arm": .send, "slow": .stays], tapped: ["arm"], book: SyncPeopleBook.load(fromDirectory: directory))
        try PictureReview.record(done, directory: directory)
        let saved = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertTrue(saved.lets(sha256: "arm"))
        XCTAssertNil(saved.decisions["slow"])
        XCTAssertEqual(saved.chosenByThePerson, ["arm"])
        XCTAssertEqual(PictureReview.doneLine(done), "picture marks saved: stays=0 send=1 chosenByThePerson=1 leftWaiting=1")
    }

    // MARK: What the screen shows while it is open

    /// Answers the look ahead writes while the screen is open replace the marks of pictures nobody tapped; a tap stays.
    func testAnswersThatArriveWhileTheScreenIsOpenArePickedUp() {
        let book = book {
            $0.verdicts["late"] = .showsPeople
            $0.verdicts["clean"] = .noPeople; $0.textBoxCounts["clean"] = 0
            $0.verdicts["tapped"] = .showsPeople
        }
        let tiles = ["late", "clean", "tapped", "slow"].map { ReviewPicture(relativePath: $0, url: URL(fileURLWithPath: "/" + $0), sha256: $0, kind: .photo, turnDegrees: 0) }
        var grid = PictureReview.GridMarks(marks: ["late": .send, "tapped": .send])
        grid.tapped = ["tapped"]
        let marks = PictureReview.marksWithNewAnswers(grid, tiles: tiles, book: book).marks
        XCTAssertEqual(marks["late"], .stays)
        XCTAssertEqual(marks["clean"], .send)
        XCTAssertEqual(marks["tapped"], .send, "the person's tap stays")
        XCTAssertNil(marks["slow"], "still no answer: the screen shows it as staying")
        XCTAssertEqual(PictureReview.markWithoutAnAnswer, .stays)
    }

    /// Review E: a tap to send made before the picture's answer came. When the answer then says "stays" (a person or text),
    /// the grid shows the lock again and forgets that tap once, so the person sees the check's mark before Done and taps
    /// again if they still want it to go. A tap made with the answer already in view decides, whatever comes later.
    func testALateHoldShowsOnATileTappedBeforeItsAnswer() {
        let tile = ReviewPicture(relativePath: "arm", url: URL(fileURLWithPath: "/arm"), sha256: "arm", kind: .photo, turnDegrees: 0)
        var grid = PictureReview.GridMarks(marks: ["arm": .stays])
        grid.tap("arm", to: .send, book: SyncPeopleBook())
        XCTAssertEqual(grid.marks["arm"], .send)
        let held = book { $0.verdicts["arm"] = .showsPeople }
        grid = PictureReview.marksWithNewAnswers(grid, tiles: [tile], book: held)
        XCTAssertEqual(grid.marks["arm"], .stays, "the lock shows again")
        XCTAssertFalse(grid.tapped.contains("arm"), "the tap made before the answer is forgotten once")

        grid.tap("arm", to: .send, book: held)
        grid = PictureReview.marksWithNewAnswers(grid, tiles: [tile], book: held)
        XCTAssertEqual(grid.marks["arm"], .send, "a tap made with the mark in view decides")
        XCTAssertTrue(grid.tapped.contains("arm"))
    }

    func testATapToKeepIsNeverUndoneByALateAnswer() {
        let tile = ReviewPicture(relativePath: "wall", url: URL(fileURLWithPath: "/wall"), sha256: "wall", kind: .photo, turnDegrees: 0)
        var grid = PictureReview.GridMarks(marks: [:])
        grid.tap("wall", to: .stays, book: SyncPeopleBook())
        grid = PictureReview.marksWithNewAnswers(grid, tiles: [tile], book: book { $0.verdicts["wall"] = .noPeople; $0.textBoxCounts["wall"] = 0 })
        XCTAssertEqual(grid.marks["wall"], .stays)
        XCTAssertTrue(grid.tapped.contains("wall"))
    }

    /// Review F: the decisions a person made one by one are recorded under a name that says so.
    func testRecordingDecisionsAsTappedSaysSo() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("as-tapped")
        try PictureReview.recordAsTapped(["a": .send], directory: directory)
        XCTAssertEqual(SyncPeopleBook.load(fromDirectory: directory).chosenByThePerson, ["a"])
    }

    /// The screen's own check writes each answer as it finds it, so a Done while it still checks sees every answer found.
    func testTheScreensOwnCheckKeepsEachAnswerAsItGoes() async throws {
        let directory = try SyncTestFixtures.temporaryDirectory("each-answer")
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for name in ["a", "b", "c"] { try Data("picture \(name)".utf8).write(to: photos.appendingPathComponent(name + ".jpg")) }
        let pictures = PictureReview.waiting(inRoomDirectory: directory)
        let people = PicturePrecheckTests.CountingPeople()
        let seen = Counter()
        people.onLook = { url in
            guard url.lastPathComponent == "c.jpg" else { return }
            // Done comes now, while the last picture is looked at.
            seen.set(SyncPeopleBook.load(fromDirectory: directory).verdicts.count)
        }
        _ = await PictureReview.firstMarks(for: pictures, directory: directory, checker: people, textChecker: PicturePrecheckTests.CountingText())
        XCTAssertEqual(seen.value, 2, "the first two answers were in the book before the third look")
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
        func set(_ value: Int) { lock.withLock { count = value } }
        var value: Int { lock.withLock { count } }
    }

    // MARK: The camera and the people model (bughunt-scan-ar.md, bug 3)

    /// Loading the people model while a camera screen runs can stall the camera, so its load starts only with the camera
    /// off; when a camera screen shows at launch, it starts when the camera stops.
    func testThePeopleModelLoadsOnlyWithTheCameraOff() {
        XCTAssertTrue(PicturePrecheckRule.startsThePeopleModelLoad(cameraRuns: false))
        XCTAssertFalse(PicturePrecheckRule.startsThePeopleModelLoad(cameraRuns: true))
    }
}

/// Task 88, Eli's choice for older decisions ("Ask again"): builds up to 96 couldn't tell a tap from a default, so an
/// older "send" the checks don't back up becomes undecided. The picture shows again in Review Pictures with its check
/// marks on, and the person decides once more.
final class OlderSendDecisionsTests: XCTestCase {
    private let older = #"""
    {"schemaVersion":2,
     "verdicts":{"clean":"noPeople","arm":"showsPeople","sign":"noPeople","kept":"showsPeople"},
     "textBoxCounts":{"clean":0,"arm":0,"sign":1,"kept":0},
     "decisions":{"clean":"send","arm":"send","sign":"send","unchecked":"send","kept":"stays"}}
    """#

    func testAnOlderSendTheChecksDontBackUpIsAskedAgain() throws {
        let book = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: Data(older.utf8))
        XCTAssertEqual(book.decisions["clean"], .send, "both checks found nothing: it stands")
        XCTAssertNil(book.decisions["arm"], "a person found: asked again")
        XCTAssertNil(book.decisions["sign"], "text found: asked again")
        XCTAssertNil(book.decisions["unchecked"], "no check: asked again")
        XCTAssertEqual(book.decisions["kept"], .stays, "a stay is never undone")
        // Task 94 (SYNC-10): an answer of build 96 or before is read again by today's check, and Review Pictures waits for it.
        XCTAssertNil(book.verdicts["arm"], "today's check looks again before the person decides")
        XCTAssertEqual(book.textBoxCounts["sign"], 1, "text found stays found")
    }

    func testThePicturesShowAgainInReviewPicturesWithTheirMarks() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("ask-again")
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("an arm at the edge".utf8).write(to: photos.appendingPathComponent("arm.jpg"))
        try Data("an empty wall".utf8).write(to: photos.appendingPathComponent("wall.jpg"))
        let arm = PictureReview.pictures(inRoomDirectory: directory).first { $0.relativePath.hasSuffix("arm.jpg") }!.sha256
        let wall = PictureReview.pictures(inRoomDirectory: directory).first { $0.relativePath.hasSuffix("wall.jpg") }!.sha256
        let text = #"{"schemaVersion":2,"verdicts":{"\#(arm)":"showsPeople","\#(wall)":"noPeople"},"textBoxCounts":{"\#(arm)":0,"\#(wall)":0},"decisions":{"\#(arm)":"send","\#(wall)":"send"}}"#
        try Data(text.utf8).write(to: directory.appendingPathComponent(SyncPeopleBook.fileName))
        let waiting = PictureReview.waiting(inRoomDirectory: directory)
        XCTAssertEqual(waiting.map(\.sha256), [arm], "only the picture the checks don't back up")
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: arm, book: SyncPeopleBook.load(fromDirectory: directory)),
                      "today's check looks again (task 94, SYNC-10), then Review Pictures opens with its mark on")
        XCTAssertFalse(SyncPeopleBook.load(fromDirectory: directory).lets(sha256: arm), "and it doesn't go meanwhile")
    }

    /// A book this build wrote keeps its decisions as they are: Done records only taps and finished checks now.
    func testABookOfThisBuildIsLeftAsItIs() throws {
        var book = SyncPeopleBook()
        book.decisions["arm"] = .send
        book.verdicts["arm"] = .showsPeople
        book.chosenByThePerson = ["arm"]
        let read = try JSONCoding.decoder().decode(SyncPeopleBook.self, from: JSONCoding.encoder().encode(book))
        XCTAssertEqual(read.decisions["arm"], .send, "the person tapped it in this build")
        XCTAssertTrue(read.lets(sha256: "arm"))
    }
}
