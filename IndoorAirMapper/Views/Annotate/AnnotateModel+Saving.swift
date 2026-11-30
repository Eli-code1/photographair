import Foundation
import IndoorAirMapperCore

/// Saving what was just placed. Each save goes through `performPlacementSave`, which checks again
/// that placing is allowed in this room before anything is stored (rule 4).
extension AnnotateModel {

    func saveSampler() async -> Bool {
        guard let pending = pendingSampler else { return false }
        let provenance = AnnotationProvenance(
            placementMethod: .lidarRaycast,
            classificationMethod: .userEntered,
            detectionMethod: .manual,
            estimated: false,
            trackingQualityAtPlacement: pending.hit.trackingQuality
        )
        let item = AnnotateSaveFeedback.Item.sampler(samplerID: pending.values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines), samplerType: pending.values.samplerType)
        // Task 147: the aimed point exactly, upright, its front the way the aimed intake faces (`SamplerAimPose`), not
        // the raycast's own rotation, whose axes across the surface are ARKit's.
        let transform: SpatialTransform
        do {
            transform = try SamplerAimPose.transform(at: pending.hit.position, surfaceNormal: pending.hit.normal)
        } catch {
            message = PlacementError.invalidTransform.errorDescription
            return false
        }
        let saved = await performPlacementSave(token: pending.aimToken, feedback: item) {
            try await self.editor.addSampler(values: pending.values, transform: transform, surfaceNormal: pending.hit.normal, provenance: provenance, now: Date())
        }
        if saved { pendingSampler = nil }
        return saved
    }

    /// One save: with a measured rectangle the vent gets that pose and size, which agree;
    /// without one it keeps the plane-aligned pose and no size.
    func saveHVAC() async -> Bool {
        guard let pending = pendingHVAC else { return false }
        AppLog.step("vent saved")
        let blowing = pending.direction.storedValues.forType(pending.type)
        let size = pending.sizeToSave
        // Audit ANNO-3: the vent saved here is found by its id afterwards, since the save can move it into the room.
        let ventsBefore = Set(await editor.current.hvac.map(\.id))
        let saved = await performPlacementSave(token: pending.aimToken, feedback: .hvac(pending.type)) {
            try await self.editor.addManualHVAC(
                type: pending.type,
                transform: pending.savedTransform,
                surfaceNormal: pending.placement.surfaceNormal,
                widthMeters: size.widthMeters,
                heightMeters: size.heightMeters,
                trackingQuality: pending.trackingQuality,
                now: Date(),
                dischargePattern: blowing.dischargePattern,
                direction: blowing.direction,
                blowsBothWays: blowing.blowsBothWays,
                notes: pending.notes,
                referencePhoto: pending.usesSeen ? pending.seen?.referencePhoto : nil,
                sizeSource: size.source,
                airAnswer: pending.airAnswerToSave
            )
        }
        if saved {
            pendingHVAC = nil
            if pending.usesSeen, let seen = pending.seen {
                await answerRecorder.recordUsedSeenCandidate(seen.candidate, type: pending.type, projectID: projectID, roomID: roomID)
            } else {
                let savedVent = await editor.current.hvac.first { !ventsBefore.contains($0.id) }
                await answerRecorder.recordAddedByHand(savedVent.map { .id($0.id) } ?? .transform(pending.savedTransform), projectID: projectID, roomID: roomID)
            }
        }
        return saved
    }

    /// Task 36: offers what the app saw where the vent was just placed. Only for the vent still
    /// open at that place: a later aim has its own lookup.
    func lookUpSeenCandidate(at position: SIMD3<Float>) async {
        guard let seen = await answerRecorder.seenCandidate(near: position, projectID: projectID, roomID: roomID),
              pendingHVAC?.placement.transform.position == position, pendingHVAC?.seen == nil else { return }
        pendingHVAC?.seen = seen
    }

    func saveMeasurement() async {
        guard case .bothPoints(let a, let b) = measurement.stage, let quality = measurement.trackingQuality else { return }
        let saved = await performPlacementSave(token: aimToken, feedback: .measurement(meters: Double(SpatialMath.distance(a, b)))) {
            try await self.editor.addMeasurement(pointA: a, pointB: b, label: nil, trackingQuality: quality, now: Date())
        }
        if saved {
            measurement.discard()
            mode = .idle
        }
    }
}
