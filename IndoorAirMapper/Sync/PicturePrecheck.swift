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
    /// True while a pass looks (the UI test of Check Pictures waits for it to end).
    private(set) var passRuns = false
    @ObservationIgnored private var momentCameDuringThePass = false

    init(store: any ProjectStoring) {
        self.store = store
    }

    func nudge(_ moment: PicturePrecheckRule.Moment) {
        guard PicturePrecheckRule.startsAPass(at: moment, passRuns: passRuns) else {
            momentCameDuringThePass = true
            return
        }
        startAPass(after: moment)
    }

    private func startAPass(after moment: PicturePrecheckRule.Moment) {
        passRuns = true
        momentCameDuringThePass = false
        let store = store
        Task.detached(priority: PicturePrecheckRule.priority) { [weak self] in
            guard let precheck = self else { return }
            var looked = 0
            for room in await Self.roomsWithPictures(store: store) {
                looked += await PictureReview.lookAhead(inRoomDirectory: room.directory, checker: room.peopleCheck, textChecker: SyncVisionTextCheck()) {
                    await precheck.mayLook()
                }
            }
            await precheck.passEnded(after: moment, looked: looked)
        }
    }

    private func passEnded(after moment: PicturePrecheckRule.Moment, looked: Int) {
        passRuns = false
        if looked > 0 { AppLog.record("sync", "looked ahead at \(looked) pictures for Check Pictures (\(moment.rawValue))") }
        if PicturePrecheckRule.runsAgain(momentCameDuringThePass: momentCameDuringThePass) {
            startAPass(after: moment)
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
    }

    /// Every room folder of the store (the in-memory store of the UI tests has none).
    private static func roomsWithPictures(store: any ProjectStoring) async -> [Room] {
        var rooms: [Room] = []
        #if DEBUG
        // UI tests: the made-up room of Check Pictures, with the people check standing aside as on its screen.
        if let seeded = PictureReviewSeeder.directory {
            rooms.append(Room(directory: seeded, peopleCheck: PictureReviewSeeder.NoPeople()))
        }
        #endif
        guard let projects = try? await store.listProjects() else { return rooms }
        for summary in projects {
            let projectID = summary.project.id
            guard let summaries = try? await store.roomSummaries(projectID: projectID) else { continue }
            for room in summaries {
                if let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.room.id) {
                    rooms.append(Room(directory: directory, peopleCheck: SyncVisionPeopleCheck()))
                }
            }
        }
        return rooms
    }
}
