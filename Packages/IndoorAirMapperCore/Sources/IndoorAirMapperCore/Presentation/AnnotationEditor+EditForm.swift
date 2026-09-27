import Foundation

extension AnnotationEditor {
    /// Saves the sampler edit sheet (3D review and live AR): metadata if it changed, then a typed
    /// position if one was edited. A typed position is recorded as typed by hand, never as a
    /// LiDAR placement (spec §4, D8).
    public func applySamplerEdit(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm, locale: Locale = .current, now: Date) async throws {
        guard let sampler = current.samplers.first(where: { $0.id == id }) else { throw Self.notFound("sampler") }
        if values != originalValues {
            try await updateSampler(id: id, values: values, now: now)
        }
        if let moved = position.movedTransform(from: sampler.transform, locale: locale) {
            try await moveSampler(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: now)
        }
    }

    /// Saves the vent edit sheet. Throws without saving when a size in the form is invalid.
    public func applyHVACEdit(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm, locale: Locale = .current, now: Date) async throws {
        guard let hvac = current.hvac.first(where: { $0.id == id }) else { throw Self.notFound("HVAC feature") }
        guard let updated = form.applied(to: hvac, locale: locale) else {
            throw PersistenceError.invalidData(reason: "a size in the form is not a valid number of meters.")
        }
        if updated != hvac {
            try await updateHVAC(updated, now: now)
        }
        if let moved = position.movedTransform(from: hvac.transform, locale: locale) {
            try await moveHVAC(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: now)
        }
    }
}
