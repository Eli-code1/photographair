import Foundation
import simd
import IndoorAirMapperCore

/// Task 45: turning a sampler by hand in the review. Two fingers turned on the screen turn the
/// sampler being placed or moved, or the selected one, in steps of 5 degrees; the dial next to the
/// turn buttons sets the facing of the ghost directly.
extension RoomReviewModel {
    /// The ghost's facing (a sampler), or a selected sampler that stands on a surface.
    var canTurnByHand: Bool {
        if let session = placementSession {
            return !session.isSaving && session.placement?.facing != nil
        }
        return turnableSelectedSampler != nil
    }

    /// A sampler hung on a wall faces away from it; only a standing one is turned by hand.
    private var turnableSelectedSampler: SamplerAnnotation? {
        guard let sampler = selectedSampler else { return nil }
        guard let normal = sampler.surfaceNormal?.simd else { return sampler }
        return SamplerMount.mounting(forSurfaceNormal: normal) == .standing ? sampler : nil
    }

    func beginHandTurn() -> Bool {
        guard canTurnByHand else { return false }
        handTurnStartYaw = placementSession?.placement?.yawRadians ?? 0
        selectedTurnPreviewRadians = 0
        return true
    }

    /// `screenRotation`: the whole turn of the fingers so far, clockwise on the screen positive.
    func handTurn(screenRotation: Float) {
        guard let start = handTurnStartYaw else { return }
        if placementSession != nil {
            placementSession?.placement?.setYaw(SamplerTurnGesture.yaw(start: start, screenRotationRadians: screenRotation))
        } else {
            selectedTurnPreviewRadians = SamplerTurnGesture.turn(screenRotationRadians: screenRotation)
        }
    }

    /// A ghost keeps the new facing until "Place Here"; a selected sampler is saved now, in one
    /// save for the whole turn, as the turn buttons of the live view save theirs.
    func endHandTurn() async {
        handTurnStartYaw = nil
        let radians = selectedTurnPreviewRadians
        // Cleared before the save: the rebuilt scene shows the saved turn, and the preview would
        // turn it twice. A turn begun during the save keeps its own preview.
        selectedTurnPreviewRadians = 0
        guard placementSession == nil, radians != 0, let sampler = turnableSelectedSampler else { return }
        let geometry = geometry
        _ = await performEdit {
            // Audit REV-4: from the facing it is drawn with, so a sampler whose facing was not set doesn't jump.
            try await editor.moveSampler(
                id: sampler.id,
                to: SamplerDrawingPlanner.turned(sampler, geometry: geometry, radians: radians),
                placementMethod: sampler.provenance.placementMethod,
                trackingQuality: sampler.provenance.trackingQualityAtPlacement,
                now: Date()
            )
        }
    }

    /// Task 55: the fingers lifted without a clear turn (a zoom, a pan), or the touch was
    /// cancelled. Nothing is saved, and a ghost keeps the facing it had.
    func cancelHandTurn() {
        if let start = handTurnStartYaw, placementSession != nil {
            placementSession?.placement?.setYaw(start)
        }
        handTurnStartYaw = nil
        selectedTurnPreviewRadians = 0
    }

    // MARK: The dial

    /// On the dial, x right and y down, or nil when nothing is turned.
    var placementDialDirection: SIMD2<Float>? {
        guard let yaw = placementSession?.placement?.facing.map({ atan2($0.x, $0.z) }) else { return nil }
        return SamplerFacingDial.dialDirection(yawRadians: yaw, cameraAzimuthRadians: camera.azimuthRadians)
    }

    var placementDialValue: String? {
        guard let yaw = placementSession?.placement?.facing.map({ atan2($0.x, $0.z) }) else { return nil }
        return SamplerFacingDial.accessibilityValue(yawRadians: yaw, cameraAzimuthRadians: camera.azimuthRadians)
    }

    /// A finger on the dial, `vector` points from its middle, x right and y down.
    func setPlacementYaw(fromDial vector: SIMD2<Float>) {
        guard let session = placementSession, !session.isSaving,
              let yaw = SamplerFacingDial.yaw(dialVector: vector, cameraAzimuthRadians: camera.azimuthRadians) else { return }
        placementSession?.placement?.setYaw(yaw)
    }

    /// VoiceOver's swipe up and down on the dial: one step of 5 degrees.
    func stepPlacementYaw(by steps: Int) {
        guard let yaw = placementSession?.placement?.yawRadians else { return }
        placementSession?.placement?.setYaw(yaw + Float(steps) * SamplerTurnGesture.stepRadians)
    }
}
