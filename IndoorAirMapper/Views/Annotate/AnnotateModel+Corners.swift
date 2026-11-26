import Foundation
import IndoorAirMapperCore
import simd
import UIKit

/// Task 110: the state of lining the room up by two corners on this screen.
struct CornerLineUpState: Equatable {
    var phase: CornerLineUpPhase = .gettingReady
    /// The first corner tapped, in the numbers of the session without the map.
    var first: CornerTap?
    /// Depth samples taken while the person taps, in the same numbers.
    var samples: [ScanAlignmentSample] = []

    static func == (lhs: CornerLineUpState, rhs: CornerLineUpState) -> Bool {
        lhs.phase == rhs.phase && lhs.first?.position == rhs.first?.position && lhs.samples.count == rhs.samples.count
    }
}

/// Task 110: when the saved map hasn't found the room about 15 s into a come back, the person can
/// line it up by tapping two of its corners (docs/AR-SESSION-RULES.md, "Lining the room up by two
/// corners"). The camera starts afresh without the map only after the person asks for it; the two
/// taps set the room, and the usual position check runs before anything can be placed.
extension AnnotateModel {
    /// The quiet question with its button: shown from 15 s into a come back while the room isn't found.
    var offersCornerLineUp: Bool {
        guard comesBack, isFindingRoom, cornerLineUp == nil,
              let reading = frameSource.roomFindingReading(for: roomID) else { return false }
        return CornerLineUpTexts.isOffered(secondsSinceStart: reading.secondsSinceStart, roomFound: reading.isFound)
    }

    /// "Line Up by Corners", and "Tap Corners Again".
    func lineUpByCorners() {
        guard frameSource.beginLineUpByCorners(roomID: roomID) else {
            logFrame("corner line up: the camera could not start afresh")
            return
        }
        cornerLineUp = CornerLineUpState()
        roomFinding = RoomFinding()
        frameSource.noteCornerUse(.used)
        logFrame("corner line up: started, the person tapped the button")
    }

    /// "Find the Room": a new come back with the saved map.
    func findTheRoomAgain() async {
        cornerLineUp = nil
        logFrame("corner line up: the person went back to finding the room")
        await startComingBack()
    }

    /// Called on every refresh while lining up: samples of the walls while the person taps.
    func watchCornerLineUp() {
        if offersCornerLineUp, frameSource.comeBackMeasures.corners == .notOffered {
            frameSource.noteCornerUse(.offered)
            logFrame("corner line up: offered")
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
        guard var state = cornerLineUp, state.phase.takesATap else { return }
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
        cornerLineUp = state
        Task { [weak self] in await self?.lineUp(first: first, second: tap, samples: state.samples) }
    }

    private func lineUp(first: CornerTap, second: CornerTap, samples: [ScanAlignmentSample]) async {
        let store = environment.projectStore
        guard let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID) else {
            refuseCorners(.roomHasTooFewCorners, line: "corner line up: the room model could not be read")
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
            guard cornerLineUp?.phase == .liningUp else { return }
            if !frameSource.applyCornerLineUp(correction, roomID: roomID) {
                refuseCorners(.doesNotFit, line: "corner line up: the origin could not be moved")
            }
        case .refused(let refusal):
            refuseCorners(refusal, line: "corner line up: refused \(refusal.rawValue)")
        }
    }

    private func refuseCorners(_ refusal: CornerLineUp.Refusal, line: String) {
        guard var state = cornerLineUp else { return }
        state.phase = .refused(refusal)
        state.first = nil
        cornerLineUp = state
        logFrame(line)
    }

    /// After the position check that followed the corners: placing opened, or the check didn't confirm the room.
    func cornerLineUpCheckEnded() {
        guard let state = cornerLineUp, state.phase == .liningUp, !isFindingRoom else { return }
        if isFrameVerified {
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
