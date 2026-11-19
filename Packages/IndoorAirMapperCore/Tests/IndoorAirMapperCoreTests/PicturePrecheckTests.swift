import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b110, ruling 2. The owner, 2026-11-18: "when I click on it, it has to look through the pictures. If you can do
/// that beforehand, that would be very helpful." The iPad's people and text check looks at new pictures in the
/// background, at a low priority, and keeps what it found, so Check Pictures opens with the marks on. A person still
/// decides about every picture: the look ahead never makes a decision, so nothing can go to the lab because of it.
final class PicturePrecheckTests: XCTestCase {
    /// Counts its looks. Says a picture shows people when its bytes say "person"; can't read "broken".
    final class CountingPeople: SyncPeopleChecking, @unchecked Sendable {
        private let lock = NSLock()
        private var looked: [String] = []
        var looks: [String] { lock.withLock { looked } }
        var onLook: (@Sendable (URL) -> Void)?

        func showsPeople(imageAt url: URL) async throws -> Bool {
            lock.withLock { looked.append(url.lastPathComponent) }
            onLook?(url)
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            if text.contains("broken") { throw CocoaError(.fileReadCorruptFile) }
            return text.contains("person")
        }
    }

    /// Counts its looks; a picture whose bytes say "sign" has 4 word boxes.
    final class CountingText: SyncTextChecking, @unchecked Sendable {
        private let lock = NSLock()
        private var looked = 0
        var looks: Int { lock.withLock { looked } }

        func textBoxCount(imageAt url: URL) async throws -> Int {
            lock.withLock { looked += 1 }
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            return text.contains("sign") ? 4 : 0
        }
    }

    /// A room folder with five photos: an empty wall, a person, a sign, one that can't be read, and a copy of the wall.
    private func makeRoom() throws -> URL {
        let directory = try SyncTestFixtures.temporaryDirectory("precheck")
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

    // MARK: The schedule

    func testItLooksOnlyWhileTheCameraIsOffAndTheIPadHasPowerAndCoolToSpare() {
        XCTAssertTrue(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: false, heat: .nominal))
        XCTAssertTrue(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: false, heat: .fair))
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: true, lowPowerMode: false, heat: .nominal), "never while a camera screen shows")
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: true, heat: .nominal), "Low Power Mode waits")
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: false, heat: .serious))
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: false, heat: .critical))
    }

    func testAPassStartsWhenTheAppOpensAndWhenTheCameraStops() {
        for moment in PicturePrecheckRule.Moment.allCases {
            XCTAssertTrue(PicturePrecheckRule.startsAPass(at: moment, passRuns: false), "\(moment)")
            XCTAssertFalse(PicturePrecheckRule.startsAPass(at: moment, passRuns: true), "one pass at a time: \(moment)")
        }
        XCTAssertEqual(Set(PicturePrecheckRule.Moment.allCases), [.appOpened, .appCameBack, .cameraStopped])
        XCTAssertTrue(PicturePrecheckRule.runsAgain(momentCameDuringThePass: true), "the pass may be past the room with the new pictures")
        XCTAssertFalse(PicturePrecheckRule.runsAgain(momentCameDuringThePass: false))
    }

    func testItRunsAtTheLowestPriority() {
        XCTAssertEqual(PicturePrecheckRule.priority, .background)
    }

    func testAPictureNeedsALookUntilBothChecksHaveAnAnswerAndNeverOnceDecided() {
        var book = SyncPeopleBook()
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "a", book: book))
        book.verdicts["a"] = .noPeople
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: "a", book: book), "the text check is still missing")
        book.textBoxCounts["a"] = 0
        XCTAssertFalse(PicturePrecheckRule.needsALook(sha256: "a", book: book))
        book.decisions["b"] = .stays
        XCTAssertFalse(PicturePrecheckRule.needsALook(sha256: "b", book: book), "a person already decided")
    }

    // MARK: The look ahead

    func testTheLookAheadKeepsWhatTheChecksFoundAndDecidesNothing() async throws {
        let directory = try makeRoom()
        let looked = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        XCTAssertEqual(looked, 4, "the copy has the same bytes, so it's looked at once")
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.verdicts[hash("wall", in: directory)], .noPeople)
        XCTAssertEqual(book.verdicts[hash("person", in: directory)], .showsPeople)
        XCTAssertNil(book.verdicts[hash("broken", in: directory)], "a picture it couldn't read is looked at again on the screen")
        XCTAssertEqual(book.textBoxCounts[hash("sign", in: directory)], 4)
        XCTAssertTrue(book.decisions.isEmpty, "only a person decides")
        for picture in PictureReview.pictures(inRoomDirectory: directory) {
            XCTAssertFalse(book.lets(sha256: picture.sha256), "nothing can go to the lab because of the look ahead: \(picture.relativePath)")
        }
        XCTAssertEqual(PictureReview.waiting(inRoomDirectory: directory).count, 5, "every picture still waits for a person")
    }

    func testNothingGoesToTheLabAfterTheLookAhead() async throws {
        let directory = try makeRoom()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        let manifest = SyncManifest.files(forRoomDirectory: directory, deviceID: "D", projectID: UUID(), roomID: UUID())
        let filtered = SyncPeopleFilter.apply(manifest, directory: directory)
        XCTAssertFalse(filtered.manifest.contains { $0.kind.pictureKind != nil }, "\(filtered.manifest.map(\.relativePath))")
        XCTAssertEqual(filtered.keptBack, 5)
    }

    func testTheScreenOpensWithTheMarksWithoutLookingAgain() async throws {
        let directory = try makeRoom()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        let people = CountingPeople()
        let text = CountingText()
        let pictures = PictureReview.waiting(inRoomDirectory: directory)
        let marks = await PictureReview.firstMarks(for: pictures, directory: directory, checker: people, textChecker: text)
        XCTAssertEqual(people.looks, ["broken.jpg"], "only the picture the look ahead couldn't read is looked at again")
        XCTAssertEqual(text.looks, 0, "the text check counted every picture already")
        XCTAssertEqual(marks[hash("wall", in: directory)], .send)
        XCTAssertEqual(marks[hash("person", in: directory)], .stays)
        XCTAssertEqual(marks[hash("sign", in: directory)], .stays)
        XCTAssertEqual(marks[hash("broken", in: directory)], .stays)
    }

    func testTheLookAheadStopsWhenItMayNotGoOn() async throws {
        let directory = try makeRoom()
        let people = CountingPeople()
        let looked = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText()) { false }
        XCTAssertEqual(looked, 0)
        XCTAssertTrue(people.looks.isEmpty)

        let counter = Counter()
        let some = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText()) { counter.next() <= 2 }
        XCTAssertEqual(some, 2, "it stops before the third picture, and what it found is kept")
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.textBoxCounts.count, 2)
    }

    func testAPictureLookedAtBeforeIsNotLookedAtAgain() async throws {
        let directory = try makeRoom()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        let people = CountingPeople()
        let text = CountingText()
        let again = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: text) { true }
        XCTAssertEqual(again, 1, "only the picture it couldn't read")
        XCTAssertEqual(people.looks, ["broken.jpg"])
        XCTAssertEqual(text.looks, 0)
    }

    func testAPersonsDecisionDuringTheLookAheadIsKept() async throws {
        let directory = try makeRoom()
        let wall = hash("wall", in: directory)
        let person = hash("person", in: directory)
        let people = CountingPeople()
        // Done on the screen while the look ahead is busy with another picture.
        people.onLook = { url in
            guard url.lastPathComponent == "sign.jpg" else { return }
            try? PictureReview.record([wall: .send, person: .stays], directory: directory)
        }
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText()) { true }
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.decisions[wall], .send, "the person's decision survives the look ahead's save")
        XCTAssertEqual(book.decisions[person], .stays)
        XCTAssertNotNil(book.textBoxCounts[hash("sign", in: directory)])
    }

    func testTheScreensMarksKeepALookAheadsFindings() async throws {
        let directory = try makeRoom()
        let sign = hash("sign", in: directory)
        let pictures = PictureReview.waiting(inRoomDirectory: directory).filter { $0.sha256 != sign }
        let people = CountingPeople()
        // The look ahead saves the sign's look while the screen is busy with the others.
        people.onLook = { url in
            guard url.lastPathComponent == "person.jpg" else { return }
            try? SyncPeopleBook.update(inDirectory: directory) { book in
                book.verdicts[sign] = .noPeople
                book.textBoxCounts[sign] = 4
            }
        }
        _ = await PictureReview.firstMarks(for: pictures, directory: directory, checker: people, textChecker: CountingText())
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.textBoxCounts[sign], 4, "the screen's save didn't drop it")
        XCTAssertTrue(book.decisions.isEmpty)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }
}
