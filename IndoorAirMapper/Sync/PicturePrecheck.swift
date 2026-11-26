import Foundation
import Observation
import IndoorAirMapperCore

/// Task b110, ruling 2 (the owner, 2026-11-18: "If you can do that beforehand, that would be very helpful"): the iPad's
/// people and text check looks at new pictures in the background, so Check Pictures opens with the marks on. When it
/// runs is `PicturePrecheckRule`; the looking and what is kept is `PictureReview.lookAhead`. It never decides: a person
/// still looks at every picture and taps Done before any goes to the lab, and the screen still looks at whatever the
/// look ahead didn't get to.
@MainActor @Observable final class PicturePrecheck {
    @ObservationIgnored private let store: any ProjectStoring
    /// True while a camera screen shows (the scan, placing): no look then.
    @ObservationIgnored var cameraRuns: () -> Bool = { false }
    /// True while a pass looks.
    private(set) var passRuns = false
    /// How many passes ended this launch (the UI test of Check Pictures waits for the first).
    private(set) var passesDone = 0
    @ObservationIgnored private var momentsDuringThePass: Set<PicturePrecheckRule.Moment> = []
    @ObservationIgnored private var lastStart: Date?
    /// Fix round 1 (review I1): each picture's hash by its size and change date, for the launch. Task b114: shared with
    /// the count of pictures that wait (`PicturesWaiting`).
    @ObservationIgnored private let hashes: PictureHashCache
    /// Fix round 1 (review M5): pictures no check could read this launch. Review Pictures marks them at once with no
    /// second try (`PictureReview.firstMarks(skipping:)`; task 107: marked to upload, like every picture no check flagged).
    private(set) var failed: Set<String> = []
    /// Task 88: goes up after each picture looked at and at the end of each pass, so the places that open Review Pictures
    /// count again.
    private(set) var revision = 0
    /// Task 88: someone waits at a place that opens Review Pictures, so only a camera screen holds this pass.
    @ObservationIgnored private var someoneWaits = false
    /// Task 88: the rooms someone waits for, looked at first by the next pass.
    @ObservationIgnored private var waitedFor: [URL] = []

    init(store: any ProjectStoring, hashes: PictureHashCache = PictureHashCache()) {
        self.store = store
        self.hashes = hashes
    }

    /// Task 88 (the owner, build 96: "before you click review pictures the tool should be READY!"): a place that opens
    /// Review Pictures for this room shows while some of its pictures have no answer yet.
    func someoneWaits(forRoomAt directory: URL) {
        if !waitedFor.contains(directory) { waitedFor.append(directory) }
        someoneWaits = true
        nudge(.someoneWaits)
    }

    /// Task 88: the people model finished loading (or couldn't load), so the places that open Review Pictures look again.
    /// Task 102: only a load that worked starts a pass; a failed one is tried again at a later moment (the camera
    /// stopping, a pass, Review Pictures opening), so the three loads don't all go at once.
    func peopleModelSettled() {
        revision += 1
        if PersonDetectorModel.shared.isLoaded { nudge(.peopleModelLoaded) }
    }

    /// Task 88: the people model could not load at all, so the places say the iPad couldn't check pictures without an
    /// answer (task 107: they're marked to upload, and the line asks for a close look). Not in the UI
    /// tests of `-seedPictureReview`, whose made-up room has its own check. Task 102: only once the iPad gave up on it
    /// (`PicturePrecheckRule.peopleModelGaveUp`: Review Pictures' latest try failed too), never while it loads or will be
    /// tried again. Not for the whole launch: after 5 minutes away the loads start again (`cameBackToTheFront`).
    var peopleModelUnavailable: Bool {
        #if DEBUG
        if PictureReviewSeeder.isRequested { return false }
        #endif
        return PersonDetectorModel.shared.gaveUp
    }

    /// Task 102: a check is going on: a pass runs, or the people model loads (a pass follows when it's there), or (review
    /// minor 2) it failed and will be tried again.
    private var checkGoesOn: Bool {
        #if DEBUG
        if PictureReviewSeeder.isRequested { return passRuns }
        #endif
        let model = PersonDetectorModel.shared
        // Review minor 2: a failed model that will be tried again still counts as checking.
        return PicturePrecheckRule.checkGoesOn(passRuns: passRuns, modelLoads: model.isLoading, modelFailed: model.hasFailed, gaveUp: model.gaveUp)
    }

    /// Task 88: where the room's place to open Review Pictures stands. Off the main thread: it may hash new pictures.
    /// `someoneWaits`: the place just showed, so a picture without an answer asks for a pass (once per showing, so a
    /// picture no pass can answer never starts pass after pass).
    func readiness(ofRoomAt directory: URL, someoneWaits asks: Bool) async -> PictureCheckReadiness.State {
        let hashes = hashes
        let failed = failed
        let count = await Task.detached(priority: .userInitiated) {
            PictureReview.readinessCount(inRoomDirectory: directory, hashes: hashes, couldNotCheck: failed)
        }.value
        if asks, count.unchecked > 0, !peopleModelUnavailable { someoneWaits(forRoomAt: directory) }
        return PictureCheckReadiness.state(count, checkRuns: checkGoesOn, modelUnavailable: peopleModelUnavailable)
    }

    func nudge(_ moment: PicturePrecheckRule.Moment) {
        if passRuns { momentsDuringThePass.insert(moment) }
        guard PicturePrecheckRule.startsAPass(at: moment, passRuns: passRuns, secondsSinceLastStart: lastStart.map { Date().timeIntervalSince($0) }) else { return }
        startAPass(after: moment)
    }

    private func startAPass(after moment: PicturePrecheckRule.Moment) {
        // Task 102: a people model load that failed is tried again as a pass starts.
        PersonDetectorModel.shared.tryAgain(at: .passStarts, cameraRuns: cameraRuns())
        passRuns = true
        lastStart = Date()
        momentsDuringThePass = []
        revision += 1
        let store = store
        let hashes = hashes
        let skipping = failed
        Task.detached(priority: PicturePrecheckRule.priority) { [weak self] in
            guard let precheck = self else { return }
            var looked = 0
            var failed: Set<String> = []
            // Task 102: pictures whose people check found the model not there yet.
            var waitedForTheModel = 0
            // Asked before the store is even listed, then before each room and each picture (inside `lookAhead`).
            if await precheck.mayLook() {
                let rooms = await Self.roomsWithPictures(store: store)
                // Task 88: the pass waits for the people model (below, before the first room that needs it), so a slow
                // first load after an install never counts as a picture no check could read.
                // Review A: the next room is picked before each room, from the rooms people wait for now.
                var left = rooms.map(\.directory)
                var waitedForTheModelLoad = false
                while let directory = await precheck.nextRoom(left: left) {
                    left.removeAll { $0 == directory }
                    guard let room = rooms.first(where: { $0.directory == directory }) else { continue }
                    // Task 94: the wait for the people model comes before the first room that needs it, so a room that
                    // doesn't (the UI tests' made-up room) isn't held behind it.
                    if room.usesThePeopleModel, !waitedForTheModelLoad {
                        waitedForTheModelLoad = true
                        await PersonDetectorModel.shared.waitUntilSettled()
                        // Review A: after the longest wait the places count again. Task 102: the pictures are still being
                        // checked; the checks answer at once that the model isn't ready, and none counts as unreadable.
                        await precheck.modelWaitEnded()
                    }
                    let result = await PictureReview.lookAhead(inRoomDirectory: room.directory, checker: room.peopleCheck,
                                                               textChecker: room.textCheck,
                                                               hashes: hashes, skipping: skipping,
                                                               onLooked: { sha, failed in await precheck.looked(sha: sha, failed: failed) }) {
                        await precheck.mayLook()
                    }
                    looked += result.looked
                    failed.formUnion(result.failed)
                    waitedForTheModel += result.waitingForTheModel.count
                    if result.stopped { break }
                }
            }
            await precheck.passEnded(after: moment, looked: looked, failed: failed, waitedForTheModel: waitedForTheModel)
        }
    }

    private func modelWaitEnded() {
        revision += 1
    }

    /// Review A: the pass's next room, with the rooms people wait for now first.
    private func nextRoom(left: [URL]) -> URL? {
        PicturePrecheckRule.nextRoom(left: left, waitedFor: waitedFor)
    }

    private func looked(sha: String, failed didFail: Bool) {
        if didFail { failed.insert(sha) }
        revision += 1
    }

    private func passEnded(after moment: PicturePrecheckRule.Moment, looked: Int, failed newlyFailed: Set<String>, waitedForTheModel: Int) {
        failed.formUnion(newlyFailed)
        if looked > 0 { AppLog.record("sync", "looked ahead at \(looked) pictures for Check Pictures (\(moment.rawValue))") }
        if waitedForTheModel > 0 {
            AppLog.record("sync", "\(waitedForTheModel) pictures wait for the people check model, so they are looked at again once it is there")
        }
        // Task 102: the model came while this pass found it missing, so the pictures it left get their look now.
        if waitedForTheModel > 0, PersonDetectorModel.shared.isLoaded { momentsDuringThePass.insert(.cameraStopped) }
        if PicturePrecheckRule.runsAgain(momentsDuringThePass: momentsDuringThePass) {
            // Task 88: a person who came to wait during the pass keeps the next one free of the power and heat holds.
            let next: PicturePrecheckRule.Moment = momentsDuringThePass.contains(.someoneWaits) ? .someoneWaits : .cameraStopped
            passesDone += 1
            startAPass(after: next)
        } else {
            passRuns = false
            passesDone += 1
            someoneWaits = false
            waitedFor = []
        }
        revision += 1
    }

    private func mayLook() -> Bool {
        PicturePrecheckRule.mayLook(cameraRuns: cameraRuns(), lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled, heat: Self.heat,
                                    someoneWaits: someoneWaits)
    }

    private static var heat: PicturePrecheckRule.Heat {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    private struct Room: Sendable {
        let directory: URL
        let peopleCheck: any SyncPeopleChecking
        let textCheck: any SyncTextChecking
        var usesThePeopleModel = true
    }

    /// Every room folder of the store (the in-memory store of the UI tests has none).
    private static func roomsWithPictures(store: any ProjectStoring) async -> [Room] {
        var rooms: [Room] = []
        #if DEBUG
        // UI tests: the made-up room of Check Pictures, with the people check standing aside as on its screen.
        if let seeded = PictureReviewSeeder.directory {
            rooms.append(Room(directory: seeded, peopleCheck: PictureReviewSeeder.peopleCheck, textCheck: PictureReviewSeeder.TextCheck(),
                              usesThePeopleModel: false))
        }
        #endif
        guard let projects = try? await store.listProjects() else { return rooms }
        for summary in projects {
            let projectID = summary.project.id
            guard let summaries = try? await store.roomSummaries(projectID: projectID) else { continue }
            for room in summaries {
                if let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.room.id) {
                    let priority = PicturePrecheckRule.visionPriority
                    rooms.append(Room(directory: directory, peopleCheck: SyncRFDETRPeopleCheck(priority: priority),
                                      textCheck: SyncVisionTextCheck(priority: priority)))
                }
            }
        }
        return rooms
    }
}
