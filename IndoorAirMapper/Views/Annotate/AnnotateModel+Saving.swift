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
        let saved = await performPlacementSave {
            try await self.editor.addSampler(values: pending.values, transform: pending.hit.transform, surfaceNormal: pending.hit.normal, provenance: provenance, now: Date())
        }
        if saved { pendingSampler = nil }
        return saved
    }

    func saveHVAC() async -> Bool {
        guard let pending = pendingHVAC else { return false }
        let saved = await performPlacementSave {
            let added = try await self.editor.addManualHVAC(
                type: pending.type,
                transform: pending.placement.transform,
                surfaceNormal: pending.placement.surfaceNormal,
                widthMeters: pending.size?.widthMeters,
                heightMeters: pending.size?.heightMeters,
                trackingQuality: pending.trackingQuality,
                now: Date()
            )
            let trimmedNotes = pending.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let pattern: DischargePattern = pending.type == .supply ? pending.dischargePattern : .unknown
            if pattern != added.dischargePattern || !trimmedNotes.isEmpty {
                var details = added
                details.dischargePattern = pattern
                details.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
                try await self.editor.updateHVAC(details, now: Date())
            }
        }
        if saved { pendingHVAC = nil }
        return saved
    }

    func saveMeasurement() async {
        guard case .bothPoints(let a, let b) = measurement.stage, let quality = measurement.trackingQuality else { return }
        let saved = await performPlacementSave {
            try await self.editor.addMeasurement(pointA: a, pointB: b, label: nil, trackingQuality: quality, now: Date())
        }
        if saved {
            measurement.discard()
            mode = .idle
        }
    }

    func saveReferencePoint() async -> Bool {
        guard let pending = pendingReferencePoint else { return false }
        let saved = await performPlacementSave {
            try await self.editor.addReferencePoint(label: pending.label, transform: pending.hit.transform, trackingQuality: pending.hit.trackingQuality, now: Date())
        }
        if saved { pendingReferencePoint = nil }
        return saved
    }
}
