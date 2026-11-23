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
    /// Fix round 1 (review M5): pictures no check could read this launch; Check Pictures still looks at them.
    @ObservationIgnored private var failed: Set<String> = []

    init(store: any ProjectStoring, hashes: PictureHashCache = PictureHashCache()) {
        self.store = store
        self.hashes = hashes
    }

    func nudge(_ moment: PicturePrecheckRule.Moment) {
        if passRuns { momentsDuringThePass.insert(moment) }
        guard PicturePrecheckRule.startsAPass(at: moment, passRuns: passRuns, secondsSinceLastStart: lastStart.map { Date().timeIntervalSince($0) }) else { return }
        startAPass(after: moment)
    }

    private func startAPass(after moment: PicturePrecheckRule.Moment) {
        passRuns = true
        lastStart = Date()
        momentsDuringThePass = []
        let store = store
        let hashes = hashes
        let skipping = failed
        Task.detached(priority: PicturePrecheckRule.priority) { [weak self] in
            guard let precheck = self else { return }
            var looked = 0
            var failed: Set<String> = []
            // Asked before the store is even listed, then before each room and each picture (inside `lookAhead`).
            if await precheck.mayLook() {
                for room in await Self.roomsWithPictures(store: store) {
                    let result = await PictureReview.lookAhead(inRoomDirectory: room.directory, checker: room.peopleCheck,
                                                               textChecker: room.textCheck,
                                                               hashes: hashes, skipping: skipping) {
                        await precheck.mayLook()
                    }
                    looked += result.looked
                    failed.formUnion(result.failed)
                    if result.stopped { break }
                }
            }
            await precheck.passEnded(after: moment, looked: looked, failed: failed)
        }
    }

    private func passEnded(after moment: PicturePrecheckRule.Moment, looked: Int, failed newlyFailed: Set<String>) {
        passRuns = false
        passesDone += 1
        failed.formUnion(newlyFailed)
        if looked > 0 { AppLog.record("sync", "looked ahead at \(looked) pictures for Check Pictures (\(moment.rawValue))") }
        if PicturePrecheckRule.runsAgain(momentsDuringThePass: momentsDuringThePass) {
            startAPass(after: .cameraStopped)
        }
    }

    private func mayLook() -> Bool {
        PicturePrecheckRule.mayLook(cameraRuns: cameraRuns(), lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled, heat: Self.heat)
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
    }

    /// Every room folder of the store (the in-memory store of the UI tests has none).
    private static func roomsWithPictures(store: any ProjectStoring) async -> [Room] {
        var rooms: [Room] = []
        #if DEBUG
        // UI tests: the made-up room of Check Pictures, with the people check standing aside as on its screen.
        if let seeded = PictureReviewSeeder.directory {
            rooms.append(Room(directory: seeded, peopleCheck: PictureReviewSeeder.peopleCheck, textCheck: PictureReviewSeeder.TextCheck()))
        }
        #endif
        guard let projects = try? await store.listProjects() else { return rooms }
        for summary in projects {
            let projectID = summary.project.id
            guard let summaries = try? await store.roomSummaries(projectID: projectID) else { continue }
            for room in summaries {
                if let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.room.id) {
                    let priority = PicturePrecheckRule.visionPriority
                    rooms.append(Room(directory: directory, peopleCheck: SyncVisionPeopleCheck(priority: priority),
                                      textCheck: SyncVisionTextCheck(priority: priority)))
                }
            }
        }
        return rooms
    }
}
