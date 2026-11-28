import Foundation
import IndoorAirMapperCore
import simd
import UIKit

/// Task 110: the state of lining the room up by two corners on this screen.
struct CornerLineUpState: Equatable {
    var phase: CornerLineUpPhase = .gettingReady
    /// The first corner tapped, in the numbers of the session without the map.
    var first: CornerTap?
    /// Task 120 (audit S8): the second, kept for its mark while the room is lined up.
    var second: CornerTap?
    /// Review m1 of task 120: the corners moved the origin, so the taps' numbers no longer hold and the rings go.
    var cornersMovedTheOrigin = false
    /// Depth samples taken while the person taps, in the same numbers.
    var samples: [ScanAlignmentSample] = []

    static func == (lhs: CornerLineUpState, rhs: CornerLineUpState) -> Bool {
        lhs.phase == rhs.phase && lhs.first?.position == rhs.first?.position && lhs.second?.position == rhs.second?.position
            && lhs.cornersMovedTheOrigin == rhs.cornersMovedTheOrigin && lhs.samples.count == rhs.samples.count
    }
}

/// Task 110: when the saved map hasn't found the room about 15 s into a come back, the person can
/// line it up by tapping two of its corners (docs/AR-SESSION-RULES.md, "Lining the room up by two
/// corners"). The camera starts afresh without the map only after the person asks for it; the two
/// taps set the room, and the usual position check runs before anything can be placed.
extension AnnotateModel {
    /// The quiet question with its button: shown from 15 s into a come back while the room isn't found.
    var offersCornerLineUp: Bool {
        // Only while the screen finds the room after a come back started (`roomFinding`). Task 120 (audit M3): also
        // after 180 s, beside the ways out, as the search goes on.
        guard isFindingRoom, cornerLineUp == nil, let reading = frameSource.roomFindingReading(for: roomID) else { return false }
        return CornerLineUpTexts.isOffered(
            secondsSinceStart: reading.secondsSinceStart, roomFound: reading.isFound, mapIsBeingRead: isStartingTheSearchAgain
        )
    }

    /// "Line Up by Corners", and "Tap Corners Again".
    func lineUpByCorners() {
        // Never under Find the Room's map read: the map's run would start on top of the corners' (second review, minor 2).
        guard CornerLineUpTexts.mayStartTheCorners(mapIsBeingRead: isStartingTheSearchAgain) else {
            logFrame("corner line up: not started, the saved map is being read")
            return
        }
        guard frameSource.beginLineUpByCorners(roomID: roomID) else {
            logFrame("corner line up: the camera could not start afresh")
            return
        }
        cornerLineUp = CornerLineUpState()
        roomFinding = RoomFinding()
        frameSource.noteCornerUse(.used)
        logFrame("corner line up: started, the person tapped the button")
    }

    /// "Find the Room": the same visit starts from the saved map once more.
    func findTheRoomAgain() async {
        guard !isStartingTheSearchAgain else { return }
        logFrame("corner line up: the person went back to finding the room")
        // Busy until the session runs from the map, so no check starts by itself during the read (review should-fix 1).
        // The corner banner stays meanwhile (its taps are ignored), so the search's offer and its clock don't flash
        // up, and it goes only once the map's run has started (second review, minor 2).
        isStartingTheSearchAgain = true
        let started = await frameSource.findTheRoomAgain(projectID: projectID, roomID: roomID)
        isStartingTheSearchAgain = false
        logFrame("come back started again=\(started)")
        guard started else { return }
        cornerLineUp = nil
        roomFinding = RoomFinding()
    }

    /// Task 120 (audit S8): where a small ring marks each tapped corner on the floor, in the numbers of the session
    /// without the map, until the room is set or the taps are refused.
    var cornerTapMarks: [SIMD3<Float>] {
        guard isFindingRoom, let state = cornerLineUp else { return [] }
        // On the floor under the tap, where the walls meet it.
        func onTheFloor(_ tap: CornerTap?) -> SIMD3<Float>? {
            tap.map { SIMD3($0.position.x, $0.floorHeight ?? $0.position.y, $0.position.z) }
        }
        return CornerTapMarks.shown(phase: state.phase, first: onTheFloor(state.first), second: onTheFloor(state.second),
                                    cornersMovedTheOrigin: state.cornersMovedTheOrigin)
    }

    /// While the room is lined up by corners the banner of the corners shows, so the search's own 60 s and 180 s
    /// steps (with their buttons) don't apply: the room is found when the corners set it.
    var isLiningUpTheRoom: Bool {
        cornerLineUp != nil
    }

    /// The corner banner shows from Line Up by Corners until the corners set the room, and again when the check
    /// after them didn't confirm it. While that check runs, the usual line says what it needs.
    var showsCornerBanner: Bool {
        guard let phase = cornerLineUp?.phase else { return false }
        switch phase {
        case .liningUp: return isFindingRoom
        // A check that starts again by itself shows its own line.
        case .checkFailed: return !sessionManager.isConfirmingPosition
        case .gettingReady, .firstCorner, .secondCorner, .refused: return true
        }
    }

    /// Called on every refresh while lining up: samples of the walls while the person taps.
    func watchCornerLineUp() {
        if offersCornerLineUp, frameSource.comeBackMeasures.corners == .notOffered {
            frameSource.noteCornerUse(.offered)
            logFrame("corner line up: offered")
        }
        // A later check (Try Again, or one that starts by itself) may confirm the room after the corners.
        if let phase = cornerLineUp?.phase, phase == .liningUp || phase == .checkFailed, !isFindingRoom, frameSource.isFrameVerified(for: roomID) {
            cornerLineUp = nil
            frameSource.noteCornerUse(.linedUp)
            logFrame("corner line up: placing opened after the corners")
            return
        }
        guard var state = cornerLineUp, state.phase == .gettingReady || state.phase.takesATap else { return }
        let batch = frameSource.lineUpSamples()
        guard batch.hadDepth else { return }
        state.samples = FrameVerificationRules.limited(state.samples + batch.samples)
        if state.phase == .gettingReady { state.phase = .firstCorner }
        cornerLineUp = state
    }

    /// A tap on the camera view while lining up. `viewPoint` is in the view's points.
    func tapCorner(viewPoint: CGPoint, viewportSize: CGSize, orientation: UIInterfaceOrientation) {
        guard var state = cornerLineUp, state.phase.takesATap, !isStartingTheSearchAgain else { return }
        guard let tap = frameSource.cornerTap(viewPoint: viewPoint, viewportSize: viewportSize, orientation: orientation),
              tap.floorHeight != nil else {
            state.phase = .refused(.noFloorReading)
            cornerLineUp = state
            logFrame("corner line up: a tap found no floor at the corner")
            return
        }
        guard let first = state.first, state.phase == .secondCorner else {
            state.first = tap
            state.phase = .secondCorner
            cornerLineUp = state
            logFrame("corner line up: first corner tapped")
            return
        }
        state.phase = .liningUp
        state.second = tap
        cornerLineUp = state
        Task { [weak self] in await self?.lineUp(first: first, second: tap, samples: state.samples) }
    }

    private func lineUp(first: CornerTap, second: CornerTap, samples: [ScanAlignmentSample]) async {
        let store = environment.projectStore
        // Task 133: the corners line the live room up with the model in the scan's frame, the frame the position check
        // that follows judges and every stored position is in.
        guard let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID) else {
            refuseCorners(.roomModelUnreadable, line: "corner line up: the room model could not be read")
            return
        }
        let gate = ScanAlignmentGate(store: store, sessionManager: sessionManager, sampler: DepthSampler(sessionManager: sessionManager))
        let scan = await gate.storedDocument(projectID: projectID, roomID: roomID)?.result
        let floors = [first.floorHeight, second.floorHeight].compactMap { $0 }
        let outcome = CornerLineUp.lineUp(
            taps: (first.position, second.position), floorHeight: floors.isEmpty ? nil : floors.reduce(0, +) / Float(floors.count),
            geometry: geometry, scan: scan, liveSamples: samples
        )
        let apart = simd_distance(SIMD2(first.position.x, first.position.z), SIMD2(second.position.x, second.position.z))
        AppLog.record("annotate", CornerLineUp.recordLine(outcome, tapsApartMeters: apart, wallSamples: samples.filter { $0.isOnVerticalSurface == true }.count))
        switch outcome {
        case .linedUp(let correction, _, _, _, _):
            // Find the Room tapped meanwhile: the map's run replaces the corners' run.
            guard cornerLineUp?.phase == .liningUp, !isStartingTheSearchAgain else { return }
            // The corners fit; the session wasn't ready to move the origin at that moment (review minor 5).
            if frameSource.applyCornerLineUp(correction, roomID: roomID) {
                cornerLineUp?.cornersMovedTheOrigin = true
            } else {
                refuseCorners(CornerLineUp.refusalWhenTheSessionIsNotReady, line: "corner line up: the corners fit, the session was not ready to move the origin")
            }
        case .refused(let refusal):
            refuseCorners(refusal, line: "corner line up: refused \(refusal.rawValue)")
        }
    }

    private func refuseCorners(_ refusal: CornerLineUp.Refusal, line: String) {
        guard var state = cornerLineUp else { return }
        state.phase = .refused(refusal)
        state.first = nil
        state.second = nil
        cornerLineUp = state
        logFrame(line)
    }

    /// After the position check that followed the corners: placing opened, or the check didn't confirm the room.
    func cornerLineUpCheckEnded() {
        guard let state = cornerLineUp, state.phase == .liningUp, !isFindingRoom else { return }
        if frameSource.isFrameVerified(for: roomID) {
            cornerLineUp = nil
            frameSource.noteCornerUse(.linedUp)
            logFrame("corner line up: placing opened after the corners")
        } else if !frameSource.isVerifyingFrame {
            cornerLineUp?.phase = .checkFailed
            frameSource.noteCornerUse(.checkFailed)
            logFrame("corner line up: the position check after the corners did not confirm the room")
        }
    }
}
