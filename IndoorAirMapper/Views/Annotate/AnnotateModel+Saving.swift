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
        let saved = await performPlacementSave(token: aimToken, feedback: item) {
            try await self.editor.addSampler(values: pending.values, transform: pending.hit.transform, surfaceNormal: pending.hit.normal, provenance: provenance, now: Date())
        }
        if saved { pendingSampler = nil }
        return saved
    }

    /// One save: with a measured rectangle the vent gets that pose and size, which agree;
    /// without one it keeps the plane-aligned pose and no size.
    func saveHVAC() async -> Bool {
        guard let pending = pendingHVAC else { return false }
        let blowing = pending.direction.storedValues.forType(pending.type)
        let saved = await performPlacementSave(token: aimToken, feedback: .hvac(pending.type)) {
            try await self.editor.addManualHVAC(
                type: pending.type,
                transform: pending.savedTransform,
                surfaceNormal: pending.placement.surfaceNormal,
                widthMeters: pending.rectangle?.widthMeters,
                heightMeters: pending.rectangle?.heightMeters,
                trackingQuality: pending.trackingQuality,
                now: Date(),
                dischargePattern: blowing.dischargePattern,
                direction: blowing.direction,
                blowsBothWays: blowing.blowsBothWays,
                notes: pending.notes
            )
        }
        if saved {
            pendingHVAC = nil
            // Task 33: a vent placed by hand is a vent the detection missed or did not offer.
            if let vent = await editor.current.hvac.last(where: { $0.transform == pending.savedTransform }) {
                await answerRecorder.recordAddedByHand(vent, projectID: projectID, roomID: roomID)
            }
        }
        return saved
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

    func saveReferencePoint() async -> Bool {
        guard let pending = pendingReferencePoint else { return false }
        let item = AnnotateSaveFeedback.Item.referencePoint(label: pending.label.trimmingCharacters(in: .whitespacesAndNewlines))
        let saved = await performPlacementSave(token: aimToken, feedback: item) {
            try await self.editor.addReferencePoint(label: pending.label, transform: pending.hit.transform, trackingQuality: pending.hit.trackingQuality, now: Date())
        }
        if saved { pendingReferencePoint = nil }
        return saved
    }
}
