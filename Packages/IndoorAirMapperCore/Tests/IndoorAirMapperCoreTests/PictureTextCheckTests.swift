import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// The owner, 2026-10-31: private information in pictures, not only people. A picture with readable
/// text is held back for the person to look at, the same way as one with people. Only a count of
/// word boxes is ever kept, never the words.
final class PictureTextCheckTests: XCTestCase {
    private struct NoPeople: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool { false }
    }

    private struct People: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool { true }
    }

    /// Answers with a fixed count, or throws as a Vision request that can't run does.
    private final class StubText: SyncTextChecking, @unchecked Sendable {
        private let lock = NSLock()
        private var asked = 0
        let answer: Int?
        var questions: Int { lock.withLock { asked } }

        init(answer: Int?) { self.answer = answer }

        func textBoxCount(imageAt url: URL) async throws -> Int {
            lock.withLock { asked += 1 }
            guard let answer else { throw CocoaError(.fileReadCorruptFile) }
            return answer
        }
    }

    private func makeRoomWithOnePicture() async throws -> (directory: URL, pictures: [ReviewPicture]) {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("text"))
        let project = try await store.createProject(ProjectDraft(name: "P", date: SyncTestFixtures.day))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(found)
        let frames = directory.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        try Data("a room".utf8).write(to: frames.appendingPathComponent("frame-0001.jpg"))
        try JSONCoding.encoder().encode(SyncTestFixtures.scanSidecar()).write(to: frames.appendingPathComponent("frame-0001.json"))
        let pictures = PictureReview.pictures(inRoomDirectory: directory)
        XCTAssertEqual(pictures.count, 1)
        return (directory, pictures)
    }

    // MARK: - The rule

    func testAWordOfThreeLettersOrDigitsCounts() {
        XCTAssertTrue(PictureTextRule.counts(PictureTextBox(confidence: 1, recognized: "Ab1")))
        XCTAssertTrue(PictureTextRule.counts(PictureTextBox(confidence: 1, recognized: "J. Doe")))
    }

    func testMarksAndTwoLettersAreNotText() {
        XCTAssertFalse(PictureTextRule.counts(PictureTextBox(confidence: 1, recognized: "||")))
        XCTAssertFalse(PictureTextRule.counts(PictureTextBox(confidence: 1, recognized: "I-1")))
        XCTAssertFalse(PictureTextRule.counts(PictureTextBox(confidence: 1, recognized: "::-_")))
    }

    func testTheConfidenceIsLowOnPurpose() {
        XCTAssertTrue(PictureTextRule.counts(PictureTextBox(confidence: 0.3, recognized: "abc")))
        XCTAssertFalse(PictureTextRule.counts(PictureTextBox(confidence: 0.29, recognized: "abc")))
    }

    func testTheCountIsTheFullestOfTheThreeLooks() {
        let word = PictureTextBox(confidence: 1, recognized: "word")
        let noise = PictureTextBox(confidence: 1, recognized: "|")
        XCTAssertEqual(PictureTextRule.wordBoxCount(inLooks: [[noise], [word, word, noise], [word]]), 2)
        XCTAssertEqual(PictureTextRule.wordBoxCount(inLooks: [[], [noise], []]), 0)
        XCTAssertEqual(PictureTextRule.wordBoxCount(inLooks: []), 0)
    }

    func testABoxKeepsNoWords() {
        let box = PictureTextBox(confidence: 1, recognized: "private")
        let shown = String(describing: box) + String(reflecting: box)
        XCTAssertFalse(shown.contains("private"), "only the count of letters and digits stays")
        XCTAssertEqual(box.lettersAndDigits, 7)
    }

    // MARK: - The first marks

    func testAPictureWithTextStaysThoughItHasNoPeople() async throws {
        let room = try await makeRoomWithOnePicture()
        let marks = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: StubText(answer: 1))
        XCTAssertEqual(marks[room.pictures[0].sha256], .stays)
    }

    func testAPictureWithNeitherCanGo() async throws {
        let room = try await makeRoomWithOnePicture()
        let marks = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: StubText(answer: 0))
        XCTAssertEqual(marks[room.pictures[0].sha256], .send)
    }

    func testAPictureWithPeopleStaysWithoutWaitingForText() async throws {
        let room = try await makeRoomWithOnePicture()
        let text = StubText(answer: 0)
        let marks = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: People(), textChecker: text)
        XCTAssertEqual(marks[room.pictures[0].sha256], .stays)
        XCTAssertEqual(text.questions, 0)
        XCTAssertEqual(PictureReview.cachedMarks(for: room.pictures, directory: room.directory), marks)
    }

    /// Task 107: a text check that can't run flags nothing, so the picture is marked to upload, and it is asked again.
    func testATextCheckThatCannotRunMarksThePictureToUploadAndIsAskedAgain() async throws {
        let room = try await makeRoomWithOnePicture()
        let refused = StubText(answer: nil)
        let first = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: refused)
        XCTAssertEqual(first[room.pictures[0].sha256], .send)
        let second = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: refused)
        XCTAssertEqual(second[room.pictures[0].sha256], .send)
        XCTAssertEqual(refused.questions, 2)
    }

    func testTheCountIsKeptSoEachPictureIsReadOnce() async throws {
        let room = try await makeRoomWithOnePicture()
        let text = StubText(answer: 4)
        _ = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: text)
        _ = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: text)
        XCTAssertEqual(text.questions, 1)
        XCTAssertEqual(SyncPeopleBook.load(fromDirectory: room.directory).textBoxCounts[room.pictures[0].sha256], 4)
    }

    /// A book from before this check says "no people" for a picture nobody decided on: that verdict
    /// alone must not let it go.
    func testAnOlderBookStillGetsTheTextCheck() async throws {
        let room = try await makeRoomWithOnePicture()
        let sha = room.pictures[0].sha256
        let old = #"{"schemaVersion":1,"verdicts":{"\#(sha)":"noPeople"},"decisions":{}}"#
        try Data(old.utf8).write(to: room.directory.appendingPathComponent(SyncPeopleBook.fileName))
        let marks = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: StubText(answer: 2))
        XCTAssertEqual(marks[sha], .stays)
    }

    func testADecisionAlreadyMadeIsKeptAndNotReadAgain() async throws {
        let room = try await makeRoomWithOnePicture()
        try PictureReview.recordAsTapped([room.pictures[0].sha256: .send], directory: room.directory)
        let text = StubText(answer: 9)
        let marks = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: text)
        XCTAssertEqual(marks[room.pictures[0].sha256], .send)
        XCTAssertEqual(text.questions, 0)
    }

    func testTheBookWithItsCountsNeverGoesToTheLab() async throws {
        let room = try await makeRoomWithOnePicture()
        _ = await PictureReview.firstMarks(for: room.pictures, directory: room.directory, checker: NoPeople(), textChecker: StubText(answer: 3))
        XCTAssertTrue(FileManager.default.fileExists(atPath: room.directory.appendingPathComponent(SyncPeopleBook.fileName).path))
        let manifest = SyncManifest.files(forRoomDirectory: room.directory, deviceID: "D", projectID: UUID(), roomID: UUID())
        XCTAssertFalse(manifest.contains { $0.relativePath.contains(SyncPeopleBook.fileName) })
    }

    // MARK: - The words on the screen

    func testTheScreenAsksForMoreThanPeople() {
        for thing in ["papers", "screen", "whiteboard", "badge", "someone's information"] {
            XCTAssertTrue(PictureReviewText.screenHint.contains(thing), thing)
        }
        XCTAssertTrue(PictureReviewText.cardDetail(waiting: 2).contains("information"))
    }

    /// What VoiceOver says for a tile. The lab is named only when the iPad really sends; with sending
    /// off the picture can still go in a shared file, and the words match the line over the grid.
    func testATileSaysWhatItsMarkMeansWhetherSendingIsOnOrOff() {
        XCTAssertEqual(PictureReviewText.tileLabel(stays: false, sendingToLab: true), "Will upload to LabKey")
        XCTAssertEqual(PictureReviewText.tileLabel(stays: false, sendingToLab: false), "Allowed to share")
        XCTAssertEqual(PictureReviewText.tileLabel(stays: true, sendingToLab: true), "Stays on this iPad")
        XCTAssertEqual(PictureReviewText.tileLabel(stays: true, sendingToLab: false), "Stays on this iPad")
        XCTAssertFalse(PictureReviewText.tileLabel(stays: false, sendingToLab: false).lowercased().contains("lab"))
    }

    /// The owner, 2026-11-20: "instead of 'can go' say 'will be uploaded'". Only true while the iPad sends.
    func testTheLineOverTheGridSaysWhatWillBeUploaded() {
        XCTAssertEqual(PictureReviewText.tally(stays: 4, approved: 32, sendingToLab: true), "4 stay on this iPad, 32 will upload to LabKey.")
        XCTAssertEqual(PictureReviewText.tally(stays: 1, approved: 1, sendingToLab: true), "1 stays on this iPad, 1 will upload to LabKey.")
        XCTAssertEqual(PictureReviewText.tally(stays: 1, approved: 2, sendingToLab: false), "1 stays on this iPad, 2 allowed to share.")
    }

    func testRoutineCopyDoesNotSayHowTheMarksWereMade() {
        for text in PictureReviewText.allTexts where !PictureReviewText.incompleteChecksTexts.contains(text) {
            for word in ["text", "vision", "word", "confidence", "detect", "recogni", "looking for"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in: \(text)")
            }
        }
    }

    func testTheTimeoutExplainsWhichChecksMayBeIncomplete() {
        for text in PictureReviewText.incompleteChecksTexts { XCTAssertTrue(text.contains("people or text"), text) }
        XCTAssertTrue(PictureReviewText.confirmUpload.contains("Done approves every picture marked for upload to LabKey"))
    }
}
