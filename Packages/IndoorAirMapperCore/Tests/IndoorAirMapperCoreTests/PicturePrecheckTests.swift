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

    /// Task 88 (the owner, build 96: "before you click review pictures the tool should be READY!"): while a person waits
    /// at Review Pictures for its checks, only a camera screen holds them, as on the screen itself, which always looked in
    /// Low Power Mode and on a warm iPad.
    func testWhileSomeoneWaitsOnlyTheCameraHoldsTheLook() {
        XCTAssertTrue(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: true, heat: .nominal, someoneWaits: true))
        XCTAssertTrue(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: false, heat: .serious, someoneWaits: true))
        // Review G: a critical iPad still stops it, someone waiting or not.
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: true, heat: .critical, someoneWaits: true))
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: true, lowPowerMode: false, heat: .nominal, someoneWaits: true), "never while a camera screen shows")
        XCTAssertFalse(PicturePrecheckRule.mayLook(cameraRuns: false, lowPowerMode: true, heat: .nominal, someoneWaits: false))
    }

    func testAPassStartsWhenTheAppOpensAndWhenTheCameraStops() {
        for moment in PicturePrecheckRule.Moment.allCases {
            XCTAssertTrue(PicturePrecheckRule.startsAPass(at: moment, passRuns: false, secondsSinceLastStart: nil), "\(moment)")
            XCTAssertFalse(PicturePrecheckRule.startsAPass(at: moment, passRuns: true, secondsSinceLastStart: nil), "one pass at a time: \(moment)")
        }
        XCTAssertEqual(Set(PicturePrecheckRule.Moment.allCases), [.appOpened, .appCameBack, .cameraStopped, .someoneWaits, .peopleModelLoaded])
    }

    /// Task 88: the people model loaded, so every waiting picture gets its check now; a pass running then already waits
    /// for the model, so it asks for no other.
    func testThePeopleModelLoadingStartsAPassButNoSecond() {
        XCTAssertTrue(PicturePrecheckRule.startsAPass(at: .peopleModelLoaded, passRuns: false, secondsSinceLastStart: 2))
        XCTAssertFalse(PicturePrecheckRule.runsAgain(momentsDuringThePass: [.peopleModelLoaded]))
    }

    /// Task 88: a person at Review Pictures with pictures still unchecked asks for a pass, also during one (the pass may
    /// have stopped for Low Power Mode just before).
    func testSomeoneWaitingDuringAPassAsksForAnother() {
        XCTAssertTrue(PicturePrecheckRule.runsAgain(momentsDuringThePass: [.someoneWaits]))
        XCTAssertTrue(PicturePrecheckRule.startsAPass(at: .someoneWaits, passRuns: false, secondsSinceLastStart: 1))
    }

    /// Review A: a pass takes its next room from the rooms people wait for now, before each room, so a room asked for
    /// during a pass comes next.
    func testARoomAskedForDuringAPassComesNext() {
        let a = URL(fileURLWithPath: "/rooms/a"), b = URL(fileURLWithPath: "/rooms/b"), c = URL(fileURLWithPath: "/rooms/c")
        XCTAssertEqual(PicturePrecheckRule.nextRoom(left: [a, b, c], waitedFor: []), a)
        XCTAssertEqual(PicturePrecheckRule.nextRoom(left: [b, c], waitedFor: [c]), c, "asked for after the pass started")
        XCTAssertNil(PicturePrecheckRule.nextRoom(left: [], waitedFor: [c]))
    }

    /// Review A: a pass waits for the people model's first load at most 120 s, the same as a check. Task 102 (the owner, build
    /// 97: "It should check, not do a timeout until it's open"): after that wait the pictures are still being checked,
    /// never "couldn't check"; only a model the iPad gave up on counts as unavailable (`PeopleModelRetryTests`).
    func testTheLongestWaitForThePeopleModelIsTwoMinutes() {
        XCTAssertEqual(PicturePrecheckRule.longestModelWaitSeconds, 120)
    }

    /// Task 88: the rooms someone waits for come first in a pass, in the order they were asked for; the others follow in
    /// their own order.
    func testTheRoomsSomeoneWaitsForComeFirst() {
        let a = URL(fileURLWithPath: "/rooms/a"), b = URL(fileURLWithPath: "/rooms/b"), c = URL(fileURLWithPath: "/rooms/c")
        XCTAssertEqual(PicturePrecheckRule.order([a, b, c], waitedFor: [c]), [c, a, b])
        XCTAssertEqual(PicturePrecheckRule.order([a, b, c], waitedFor: [c, b]), [c, b, a])
        XCTAssertEqual(PicturePrecheckRule.order([a, b], waitedFor: []), [a, b])
        XCTAssertEqual(PicturePrecheckRule.order([a, b], waitedFor: [URL(fileURLWithPath: "/rooms/gone")]), [a, b], "a room no longer there is not added")
    }

    /// Task 88: a picture has its answer once it would get a mark when Review Pictures opens: a person decided, or a check
    /// found a person or text, or both checks found nothing.
    func testAPictureHasItsAnswerWhenTheScreenWouldMarkItAtOnce() {
        var book = SyncPeopleBook()
        XCTAssertFalse(PicturePrecheckRule.hasItsAnswer(sha256: "a", book: book))
        book.verdicts["a"] = .noPeople
        XCTAssertFalse(PicturePrecheckRule.hasItsAnswer(sha256: "a", book: book), "the text check is still missing")
        book.textBoxCounts["a"] = 0
        XCTAssertTrue(PicturePrecheckRule.hasItsAnswer(sha256: "a", book: book))
        book.verdicts["b"] = .showsPeople
        XCTAssertTrue(PicturePrecheckRule.hasItsAnswer(sha256: "b", book: book), "a person is enough to keep it here")
        book.textBoxCounts["c"] = 3
        XCTAssertTrue(PicturePrecheckRule.hasItsAnswer(sha256: "c", book: book), "text is enough to keep it here")
        book.textBoxCounts["d"] = 0
        XCTAssertFalse(PicturePrecheckRule.hasItsAnswer(sha256: "d", book: book), "the people check is still missing")
        book.decisions["e"] = .send
        XCTAssertTrue(PicturePrecheckRule.hasItsAnswer(sha256: "e", book: book))
        // Task 107: the screen opens with a mark on every picture, an answer or not (`PictureReview.defaultMark`).
        for sha in ["a", "b", "c", "d", "e"] {
            let picture = ReviewPicture(relativePath: sha, url: URL(fileURLWithPath: "/" + sha), sha256: sha, kind: .photo, turnDegrees: 0)
            XCTAssertNotNil(PictureReview.cachedMarks(for: [picture], book: book)[sha], sha)
        }
    }

    /// Fix round 1 (review I1): a moment during a pass asks for another pass only when it can bring new pictures, so a
    /// launch (opened, then the first return to the front) runs one pass, and a return moments after a pass started
    /// starts none.
    func testOnlyACameraClosingDuringAPassAsksForAnotherAndALaunchRunsOnePass() {
        XCTAssertTrue(PicturePrecheckRule.runsAgain(momentsDuringThePass: [.cameraStopped]))
        XCTAssertTrue(PicturePrecheckRule.runsAgain(momentsDuringThePass: [.appCameBack, .cameraStopped]))
        XCTAssertFalse(PicturePrecheckRule.runsAgain(momentsDuringThePass: [.appCameBack]), "the launch's two moments are one pass")
        XCTAssertFalse(PicturePrecheckRule.runsAgain(momentsDuringThePass: [.appOpened, .appCameBack]))
        XCTAssertFalse(PicturePrecheckRule.runsAgain(momentsDuringThePass: []))
        XCTAssertFalse(PicturePrecheckRule.startsAPass(at: .appCameBack, passRuns: false, secondsSinceLastStart: 4), "the same moment as the launch")
        XCTAssertTrue(PicturePrecheckRule.startsAPass(at: .appCameBack, passRuns: false, secondsSinceLastStart: 60))
        XCTAssertTrue(PicturePrecheckRule.startsAPass(at: .appCameBack, passRuns: false, secondsSinceLastStart: nil))
        XCTAssertTrue(PicturePrecheckRule.startsAPass(at: .cameraStopped, passRuns: false, secondsSinceLastStart: 1), "new pictures")
    }

    /// Task 88: the places that open Review Pictures now wait for the pass, and at the lowest priority a pass never ended
    /// in 3 minutes on the Mac Studio's busy simulator (the screen tests that wait for it failed), so it runs at
    /// `.utility`, as its Vision requests already did. The camera, Low Power Mode and heat gates keep it from the scan.
    func testItRunsAtUtilitySoAPersonWaitingIsNotStarved() {
        XCTAssertEqual(PicturePrecheckRule.priority, .utility)
        XCTAssertEqual(PicturePrecheckRule.visionPriority, .utility, "as on Check Pictures; the gates keep it from the scan")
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
        let looked = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }.looked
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
        XCTAssertEqual(marks[hash("broken", in: directory)], .send, "task 107: no check could read it, so it is marked to upload")
    }

    /// Task 88: the entries to Review Pictures count down while the look ahead works, so it says each picture it looked at.
    func testTheLookAheadSaysEachPictureItLookedAt() async throws {
        let directory = try makeRoom()
        let said = Said()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText(),
                                          onLooked: { sha, failed in said.add(sha, failed) }) { true }
        XCTAssertEqual(said.all.count, 4, "the copy is looked at once")
        XCTAssertEqual(said.all.filter(\.failed).map(\.sha), [hash("broken", in: directory)])
        XCTAssertEqual(Set(said.all.map(\.sha)), Set(["wall", "person", "sign", "broken"].map { hash($0, in: directory) }))
    }

    func testTheLookAheadStopsWhenItMayNotGoOn() async throws {
        let directory = try makeRoom()
        let people = CountingPeople()
        let looked = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText()) { false }.looked
        XCTAssertEqual(looked, 0)
        XCTAssertTrue(people.looks.isEmpty)

        let counter = Counter()
        // Asked before the room, then before each picture: the third ask is the second picture's.
        let some = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText()) { counter.next() <= 3 }.looked
        XCTAssertEqual(some, 2, "it stops before the third picture, and what it found is kept")
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertEqual(book.textBoxCounts.count, 2)
    }

    func testAPictureLookedAtBeforeIsNotLookedAtAgain() async throws {
        let directory = try makeRoom()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        let people = CountingPeople()
        let text = CountingText()
        let again = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: text) { true }.looked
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
            try? PictureReview.recordAsTapped([wall: .send, person: .stays], directory: directory)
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

    // MARK: Fix round 1 (review I1, M3, M4, M5): nothing heavy before the gates

    /// The room's other files: a world map, a model, its JSON. The look ahead never reads them.
    private func addTheRoomsOtherFiles(to directory: URL) throws {
        try Data(repeating: 7, count: 4096).write(to: directory.appendingPathComponent(RoomArtifact.worldMap.fileName))
        try Data(repeating: 8, count: 4096).write(to: directory.appendingPathComponent(RoomArtifact.usdz.fileName))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("room.json"))
    }

    func testNoFileIsReadWhenItMayNotGoOn() async throws {
        let directory = try makeRoom()
        let hashes = PictureHashCache()
        let result = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText(), hashes: hashes) { false }
        XCTAssertTrue(hashes.hashedPaths.isEmpty, "no hashing before the gate: \(hashes.hashedPaths)")
        XCTAssertTrue(result.stopped)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(SyncPeopleBook.fileName).path), "nothing written")
    }

    func testOnlyThePicturesAreHashedNeverTheWorldMapOrTheModel() async throws {
        let directory = try makeRoom()
        try addTheRoomsOtherFiles(to: directory)
        let hashes = PictureHashCache()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText(), hashes: hashes) { true }
        XCTAssertEqual(Set(hashes.hashedPaths.map { ($0 as NSString).lastPathComponent }), ["wall.jpg", "person.jpg", "sign.jpg", "broken.jpg", "wall-copy.jpg"])
    }

    func testTheLookAheadFindsTheSamePicturesAsTheScreen() async throws {
        let directory = try makeRoom()
        let frames = directory.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        let answered = directory.appendingPathComponent(HVACAnsweredPictures.folderName, isDirectory: true)
        for folder in [frames, answered] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("a scan picture".utf8).write(to: frames.appendingPathComponent("frame-0001.jpg"))
        try Data("{}".utf8).write(to: frames.appendingPathComponent("frame-0001.json"))
        try Data("a stopped save".utf8).write(to: frames.appendingPathComponent("frame-0002.jpg"))
        try Data("a vent".utf8).write(to: answered.appendingPathComponent("vent.jpg"))
        try Data("{}".utf8).write(to: answered.appendingPathComponent("vent.json"))
        let listed = PictureReview.pictureFiles(inRoomDirectory: directory).map(\.relativePath).sorted()
        XCTAssertEqual(listed, PictureReview.pictures(inRoomDirectory: directory).map(\.relativePath).sorted(), "a picture without its sidecar is left out, as on the screen")
    }

    func testARoomWithNothingNewCostsNoHashing() async throws {
        let directory = try makeRoom()
        let hashes = PictureHashCache()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText(), hashes: hashes) { true }
        hashes.forgetWhatWasHashed()
        let people = CountingPeople()
        let result = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText(), hashes: hashes, skipping: [hash("broken", in: directory)]) { true }
        XCTAssertTrue(hashes.hashedPaths.isEmpty, "unchanged pictures keep their hash: \(hashes.hashedPaths)")
        XCTAssertEqual(result.looked, 0)
        XCTAssertTrue(people.looks.isEmpty)
    }

    func testAPictureNoCheckCouldReadIsReportedSoTheNextPassSkipsIt() async throws {
        let directory = try makeRoom()
        let first = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        XCTAssertEqual(first.failed, [hash("broken", in: directory)])
        let people = CountingPeople()
        let second = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText(), skipping: first.failed) { true }
        XCTAssertEqual(second.looked, 0)
        XCTAssertTrue(people.looks.isEmpty)
        XCTAssertNil(SyncPeopleBook.load(fromDirectory: directory).verdicts[hash("broken", in: directory)], "the screen still looks at it and keeps it")
    }

    /// Task 102: a people check that waits for its model (still loading, or failed and to be tried again) is not a
    /// picture no check could read. Build 97 counted all 56 of the owner's pictures as "couldn't check" that way and never
    /// looked at them again this launch. The picture keeps no answer and the next pass looks again.
    func testAPeopleCheckWaitingForItsModelIsNotAPictureNoCheckCouldRead() async throws {
        let directory = try makeRoom()
        let first = await PictureReview.lookAhead(inRoomDirectory: directory, checker: ModelNotReady(), textChecker: CountingText()) { true }
        XCTAssertEqual(first.failed, [hash("broken", in: directory)], "only the picture that can't be read")
        XCTAssertEqual(first.waitingForTheModel, Set(["wall", "person", "sign"].map { hash($0, in: directory) }))
        XCTAssertNil(SyncPeopleBook.load(fromDirectory: directory).verdicts[hash("wall", in: directory)])
        let people = CountingPeople()
        let second = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText(), skipping: first.failed) { true }
        // The wall and its copy are the same bytes, so either one is looked at, once.
        XCTAssertEqual(people.looks.count, 3, "\(people.looks)")
        XCTAssertTrue(Set(people.looks).isSuperset(of: ["person.jpg", "sign.jpg"]), "looked at again once the model is there: \(people.looks)")
        XCTAssertTrue(second.waitingForTheModel.isEmpty)
        XCTAssertTrue(PicturePrecheckRule.hasItsAnswer(sha256: hash("wall", in: directory), book: SyncPeopleBook.load(fromDirectory: directory)))
    }

    /// Task 102: what the look ahead says for each picture: a picture waiting for the model is not one no check could read.
    func testTheLookAheadSaysAPictureWaitingForTheModelIsNotAFailure() async throws {
        let directory = try makeRoom()
        let heard = Heard()
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: ModelNotReady(), textChecker: CountingText(),
                                          onLooked: { sha, failed in heard.add(sha, failed) }) { true }
        XCTAssertEqual(heard.failedOnes, [hash("broken", in: directory)])
    }

    struct ModelNotReady: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool {
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            if text.contains("broken") { throw CocoaError(.fileReadCorruptFile) }
            throw PeopleCheckNotReady()
        }
    }

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var failed: Set<String> = []
        func add(_ sha: String, _ didFail: Bool) { lock.withLock { if didFail { failed.insert(sha) } } }
        var failedOnes: Set<String> { lock.withLock { failed } }
    }

    func testAPictureChangedDuringItsLookKeepsNoAnswer() async throws {
        let directory = try makeRoom()
        let people = CountingPeople()
        let sign = directory.appendingPathComponent("photos/sign.jpg")
        let signHash = hash("sign", in: directory)
        people.onLook = { url in
            guard url.lastPathComponent == "sign.jpg" else { return }
            try? Data("a different sign, longer than before".utf8).write(to: sign)
        }
        _ = await PictureReview.lookAhead(inRoomDirectory: directory, checker: people, textChecker: CountingText()) { true }
        let book = SyncPeopleBook.load(fromDirectory: directory)
        XCTAssertNil(book.verdicts[signHash], "the answer would describe other bytes")
        XCTAssertNil(book.textBoxCounts[signHash])
    }

    func testAnUnreadableBookIsNeverReplacedByTheLookAhead() async throws {
        let directory = try makeRoom()
        let file = directory.appendingPathComponent(SyncPeopleBook.fileName)
        try Data("not json".utf8).write(to: file)
        let result = await PictureReview.lookAhead(inRoomDirectory: directory, checker: CountingPeople(), textChecker: CountingText()) { true }
        XCTAssertEqual(result.looked, 0)
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8), "the person's earlier work isn't overwritten")
        XCTAssertThrowsError(try SyncPeopleBook.update(inDirectory: directory) { $0.verdicts["x"] = .noPeople })
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8))
    }

    private final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var said: [(sha: String, failed: Bool)] = []
        var all: [(sha: String, failed: Bool)] { lock.withLock { said } }
        func add(_ sha: String, _ failed: Bool) { lock.withLock { said.append((sha, failed)) } }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }
}
