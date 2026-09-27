import Foundation
import IndoorAirMapperCore

/// Spec §25: Move, Rotate, Edit, and Delete for a tapped marker.
extension AnnotateModel {

    var selected: Selected? {
        guard let selectedID else { return nil }
        if let item = annotations.samplers.first(where: { $0.id == selectedID }) { return .sampler(item) }
        if let item = annotations.hvac.first(where: { $0.id == selectedID }) { return .hvac(item) }
        if let item = annotations.measurements.first(where: { $0.id == selectedID }) { return .measurement(item) }
        if let item = annotations.referencePoints.first(where: { $0.id == selectedID }) { return .referencePoint(item) }
        return nil
    }

    func select(annotationID: UUID?) {
        guard mode == .idle, sheet == nil else { return }
        selectedID = annotationID
    }

    func beginMove() {
        guard let selectedID else { return }
        mode = .moving(selectedID)
        self.selectedID = nil
    }

    /// Spec §25 Rotate: one 15 degree yaw step about world up. Rotating is not a new placement,
    /// so the placement method and tracking quality stay as they were.
    func rotate(steps: Int) async {
        let radians = Float(steps) * AnnotateConstants.rotationStepRadians
        switch selected {
        case .sampler(let sampler):
            await performSave(what: "annotations") {
                try await self.editor.moveSampler(
                    id: sampler.id,
                    to: sampler.transform.rotatedAboutWorldY(radians: radians),
                    placementMethod: sampler.provenance.placementMethod,
                    trackingQuality: sampler.provenance.trackingQualityAtPlacement,
                    now: Date()
                )
            }
        case .hvac(let hvac):
            await performSave(what: "annotations") {
                try await self.editor.moveHVAC(
                    id: hvac.id,
                    to: hvac.transform.rotatedAboutWorldY(radians: radians),
                    placementMethod: hvac.provenance.placementMethod,
                    trackingQuality: hvac.provenance.trackingQualityAtPlacement,
                    now: Date()
                )
            }
        case .measurement, .referencePoint, nil:
            return
        }
    }

    func beginEdit() {
        switch selected {
        case .sampler: sheet = .editSampler
        case .hvac: sheet = .editHVAC
        case .measurement, .referencePoint, nil: return
        }
    }

    func deleteSelected() async {
        guard let selected else { return }
        let deleted = await performSave(what: "annotations") {
            switch selected {
            case .sampler(let item): try await self.editor.deleteSampler(id: item.id)
            case .hvac(let item): try await self.editor.deleteHVAC(id: item.id)
            case .measurement(let item): try await self.editor.deleteMeasurement(id: item.id)
            case .referencePoint(let item): try await self.editor.deleteReferencePoint(id: item.id)
            }
        }
        if deleted { selectedID = nil }
    }

    /// The same two steps as the review's edit sheet: metadata, then a typed position saved as
    /// typed by hand (D8).
    func saveSamplerEdit(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm) async -> Bool {
        guard let sampler = annotations.samplers.first(where: { $0.id == id }) else { return false }
        return await performSave(what: "annotations") {
            if values != originalValues {
                try await self.editor.updateSampler(id: id, values: values, now: Date())
            }
            if let moved = position.movedTransform(from: sampler.transform) {
                try await self.editor.moveSampler(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: Date())
            }
        }
    }

    func saveHVACEdit(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm) async -> Bool {
        guard let hvac = annotations.hvac.first(where: { $0.id == id }), let updated = form.applied(to: hvac) else { return false }
        return await performSave(what: "annotations") {
            if updated != hvac {
                try await self.editor.updateHVAC(updated, now: Date())
            }
            if let moved = position.movedTransform(from: hvac.transform) {
                try await self.editor.moveHVAC(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: Date())
            }
        }
    }

    func relocate(id: UUID, to hit: RaycastHit) async {
        if annotations.samplers.contains(where: { $0.id == id }) {
            await performPlacementSave {
                try await self.editor.relocateSampler(id: id, to: hit.transform, surfaceNormal: hit.normal, trackingQuality: hit.trackingQuality, now: Date())
            }
        } else if annotations.hvac.contains(where: { $0.id == id }) {
            guard let placement = ManualHVACPlacement.make(position: hit.position, normal: hit.normal) else {
                message = PlacementError.invalidTransform.errorDescription
                return
            }
            await performPlacementSave {
                try await self.editor.relocateHVAC(id: id, to: placement.transform, surfaceNormal: placement.surfaceNormal, trackingQuality: hit.trackingQuality, now: Date())
            }
        }
        selectedID = id
    }
}
