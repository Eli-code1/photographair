import Foundation

extension AnnotationEditor {
    /// Saves the sampler edit sheet (3D review and live AR) in ONE save: metadata if it changed
    /// and a typed position if one was edited, so a failure leaves both unchanged. A typed
    /// position is recorded as typed by hand, never as a LiDAR placement (spec §4, D8).
    public func applySamplerEdit(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm, locale: Locale = .current, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.samplers.firstIndex(where: { $0.id == id }) else { throw Self.notFound("sampler") }
            var sampler = annotations.samplers[index]
            let original = sampler
            if values != originalValues {
                let otherIDs = annotations.samplers.enumerated().filter { $0.offset != index }.map(\.element.samplerID)
                try Self.validateBlocking(values: values, existingSamplerIDs: otherIDs)
                sampler.samplerID = values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines)
                sampler.samplerType = SamplerTypeChoice.storedValue(forTyped: values.samplerType)
                sampler.cartridgeID = Self.nilIfBlank(values.cartridgeID)
                sampler.notes = Self.nilIfBlank(values.notes)
            }
            if let moved = try position.editedTransform(from: sampler.transform, locale: locale) {
                sampler.provenance = Self.leavingTheSuggestedSpot(sampler.provenance, from: sampler.transform.position, to: moved.position)
                sampler.transform = moved
                sampler.provenance.placementMethod = .manualEntry
                sampler.provenance.trackingQualityAtPlacement = .notAvailable
                sampler.provenance.placedAfterRelocalization = nil
                sampler.provenance.frameAlignment = nil
            }
            guard sampler != original else { return }
            sampler.updatedAt = now
            annotations.samplers[index] = sampler
            try await persist(annotations)
        }
    }

    /// Saves the vent edit sheet in ONE save.
    public func applyHVACEdit(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm, locale: Locale = .current, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == id }) else { throw Self.notFound("vent") }
            let original = annotations.hvac[index]
            var updated = form.applied(to: original)
            if let moved = try position.editedTransform(from: original.transform, locale: locale) {
                updated.transform = moved
                updated.provenance.placementMethod = .manualEntry
                updated.provenance.trackingQualityAtPlacement = .notAvailable
                updated.provenance.placedAfterRelocalization = nil
                updated.provenance.frameAlignment = nil
            }
            guard updated != original else { return }
            updated.createdAt = original.createdAt
            updated.updatedAt = now
            annotations.hvac[index] = updated
            try await persist(annotations)
        }
    }
}
