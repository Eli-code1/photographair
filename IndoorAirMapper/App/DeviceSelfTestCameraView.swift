#if DEBUG
// The camera view of the annotation screen (task 38, part 4), for the device self test.
//
//   blackScreen   scans rooms one after the other the way a person does (scan, annotate,
//                 Done, annotate again, leave the room). Every opening of the annotation
//                 screen must show a picture, and the camera must keep delivering frames
//                 after every closing. Two rounds, three with -threeRounds.
//                 With -selfTestPauseSeconds 60 the test waits that long between two rounds,
//                 for a person to lock the iPad and unlock it again (the owner's black camera
//                 of 2026-09-29 came after the iPad had slept between two rooms).
//
// `keepSession` uses the same steps after its wait on the room screen.

import ARKit
import IndoorAirMapperCore
import SwiftUI

extension DeviceSelfTest {
    static let threeRoundsArgument = "-threeRounds"
    static let pauseSecondsKey = "selfTestPauseSeconds"
    /// A picture that is darker than this is black. A lit room reads 0.3 to 0.5.
    static let blackBrightness = CameraPictureWatch.blackBelow
    static let secondsOfAnnotation = 5.0
    static let secondsAfterClosing = 5.0

    func runBlackScreen() async throws {
        let project = try await makeProject()
        let rounds = ProcessInfo.processInfo.arguments.contains(Self.threeRoundsArgument) ? 3 : 2
        let manager = environment.arSessionManager
        emit("blackScreen rounds=\(rounds)")
        var failures: [String] = []
        for round in 1...rounds {
            let scan = try await scanRoom(named: "Black Screen Check \(round)", in: project, captureSeconds: 13)
            guard case .complete(let completion) = scan.model.phase else {
                throw SelfTestFailure("round \(round): scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
            }
            if completion.placementBlockMessage != nil {
                // The alignment check is not what this mode is about.
                _ = await scan.model.recordChoiceToContinue()
            }
            // A person needs a moment to read the result and tap Continue.
            try await Task.sleep(for: .seconds(3))
            failures += try await openAndCloseAnnotation(
                twice: true, projectID: project.id, roomID: scan.model.roomID, title: "blackScreen round=\(round)"
            )
            scan.model.closeAfterCompletion()
            dismissScanFlow()
            try await Task.sleep(for: .seconds(1))
            // What leaving the room screen does.
            environment.hvacPipeline.stop()
            manager.endRoom()
            try await Task.sleep(for: .seconds(3))
            let pause = UserDefaults.standard.integer(forKey: Self.pauseSecondsKey)
            if pause > 0, round < rounds {
                instruction = "Lock the iPad now. Unlock it again before the time is over."
                emit("blackScreen pause seconds=\(pause) after round=\(round) \(manager.sessionDescription)")
                for left in stride(from: pause, to: 0, by: -1) {
                    countdown = left
                    try await Task.sleep(for: .seconds(1))
                }
                countdown = nil
                instruction = nil
                let state = UIApplication.shared.applicationState == .active ? "active" : "notActive"
                emit("blackScreen pause over app=\(state) \(manager.sessionDescription)")
            }
        }
        if !failures.isEmpty {
            throw SelfTestFailure(failures.joined(separator: "; "))
        }
    }

    /// Opens the annotation screen, reads how bright its picture is, closes it, and watches
    /// whether the camera keeps delivering frames. Returns what went wrong, in words.
    func openAndCloseAnnotation(twice: Bool, projectID: UUID, roomID: UUID, title: String) async throws -> [String] {
        let manager = environment.arSessionManager
        var failures: [String] = []
        var madeAtFirstOpening: Int?
        for opening in 1...(twice ? 2 : 1) {
            AnnotateARView.Coordinator.debugLastBrightness = nil
            AnnotateARView.Coordinator.debugLastSeenBrightness = nil
            let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment)
            annotation = model
            try await Task.sleep(for: .seconds(Self.secondsOfAnnotation))
            let brightness = AnnotateARView.Coordinator.debugLastBrightness
            // While the app draws its own picture, what the user sees is not in the snapshot of the view.
            let seen = AnnotateARView.Coordinator.debugLastSeenBrightness
            let picture = AnnotateARView.Coordinator.debugCurrent?.pictureSwitch.recordName ?? "none"
            let isBlack = (seen ?? brightness ?? 0) < Self.blackBrightness
            // The second opening of a room shows the view of the first.
            let sameView = madeAtFirstOpening.map { $0 == manager.cameraViewsMade }
            madeAtFirstOpening = madeAtFirstOpening ?? manager.cameraViewsMade
            emit("\(title) opening=\(opening) brightness=\(brightness.map { String(format: "%.3f", $0) } ?? "none") "
                + "picture=\(picture) seen=\(seen.map { String(format: "%.3f", $0) } ?? "none") "
                + "black=\(isBlack) viewsMade=\(manager.cameraViewsMade) sameViewAsBefore=\(sameView.map { "\($0)" } ?? "first") "
                + "frameVerified=\(manager.isFrameVerified) \(manager.sessionDescription)")
            if isBlack {
                failures.append("\(title) opening \(opening): the camera view was black")
            }
            if sameView == false {
                failures.append("\(title) opening \(opening): a new camera view was made for the same room")
            }

            // "Done" on the annotation screen.
            model.close()
            annotation = nil
            manager.suspendForScreenClose()
            let frames = await newFrames(during: Self.secondsAfterClosing)
            let stalled = !manager.isCameraLive
            emit("\(title) opening=\(opening) afterClose newFrames=\(frames) stalled=\(stalled) "
                + "worldFrameState=\(manager.worldFrameState.rawValue) \(manager.sessionDescription)")
            if stalled || frames < 10 {
                failures.append("\(title) opening \(opening): the camera stopped after the annotation screen was closed")
            }
        }
        return failures
    }

    /// How many different camera frames were seen, looking ten times a second.
    private func newFrames(during seconds: Double) async -> Int {
        let session = environment.arSessionManager.session
        var seen = Set<TimeInterval>()
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < end {
            if let timestamp = session.currentFrame?.timestamp {
                seen.insert(timestamp)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // The frame that was there before the wait is not a new one.
        return max(seen.count - 1, 0)
    }
}
#endif
