import Foundation
import simd

extension AnnotationEditor {
    @discardableResult
    public func addSampler(
        values: SamplerFormValues,
        transform: SpatialTransform,
        surfaceNormal: SIMD3<Float>?,
        provenance: AnnotationProvenance,
        now: Date
    ) async throws -> SamplerAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let existingIDs = annotations.samplers.map(\.samplerID)
            try Self.validateBlocking(values: values, existingSamplerIDs: existingIDs)

            let sampler = SamplerAnnotation(
                samplerID: values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines),
                samplerType: SamplerTypeChoice.storedValue(forTyped: values.samplerType),
                transform: transform,
                surfaceNormal: surfaceNormal.map(CodableVector3.init),
                cartridgeID: Self.nilIfBlank(values.cartridgeID),
                notes: Self.nilIfBlank(values.notes),
                createdAt: now,
                updatedAt: now,
                provenance: markedForTheVisit(provenance)
            )
            annotations.samplers.append(sampler)
            try await persist(annotations)
            return sampler
        }
    }

    public func updateSampler(id: UUID, values: SamplerFormValues, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.samplers.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("sampler")
            }
            let otherIDs = annotations.samplers.enumerated()
                .filter { $0.offset != index }
                .map(\.element.samplerID)
            try Self.validateBlocking(values: values, existingSamplerIDs: otherIDs)

            var sampler = annotations.samplers[index]
            sampler.samplerID = values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines)
            sampler.samplerType = SamplerTypeChoice.storedValue(forTyped: values.samplerType)
            sampler.cartridgeID = Self.nilIfBlank(values.cartridgeID)
            sampler.notes = Self.nilIfBlank(values.notes)
            sampler.updatedAt = now
            annotations.samplers[index] = sampler
            try await persist(annotations)
        }
    }

    /// Replaces `placementMethod` and `trackingQualityAtPlacement`; every other field, including
    /// `createdAt`, is kept as it was.
    public func moveSampler(id: UUID, to transform: SpatialTransform, placementMethod: PlacementMethod, trackingQuality: TrackingQuality, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.samplers.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("sampler")
            }
            var sampler = annotations.samplers[index]
            // Audit PRES-5: only turned (the same place), nothing was placed, so the visit mark stays as it was.
            let onlyTurned = simd_distance(sampler.transform.position, transform.position) <= 0.001
            let visitMark = sampler.provenance.placedAfterRelocalization
            let frameMark = sampler.provenance.frameAlignment
            sampler.provenance = Self.leavingTheSuggestedSpot(sampler.provenance, from: sampler.transform.position, to: transform.position)
            sampler.transform = transform
            sampler.provenance.placementMethod = placementMethod
            sampler.provenance.trackingQualityAtPlacement = trackingQuality
            sampler.provenance = markedForTheVisit(sampler.provenance)
            if onlyTurned {
                sampler.provenance.placedAfterRelocalization = visitMark
                sampler.provenance.frameAlignment = frameMark
            }
            // Audit REV-4: a turn in place is the person choosing the facing, which also makes a turn to exactly 0
            // radians read as set. A suggested facing turned says so.
            if onlyTurned, sampler.transform.simdMatrix != annotations.samplers[index].transform.simdMatrix {
                sampler.provenance.facing = sampler.provenance.facing == nil || sampler.provenance.facing == .setByUser ? .setByUser : .suggestedThenTurnedByUser
            }
            sampler.updatedAt = now
            annotations.samplers[index] = sampler
            try await persist(annotations)
        }
    }

    public func deleteSampler(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.samplers.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("sampler")
            }
            annotations.samplers.remove(at: index)
            try await persist(annotations)
        }
    }

    /// Throws `PersistenceError.invalidData` when the form has a blocking issue (spec §140).
    /// A non-blocking duplicate ID warning is not an error here: the caller shows it, the save proceeds.
    static func validateBlocking(values: SamplerFormValues, existingSamplerIDs: [String]) throws {
        let issues = SamplerFormValidator.issues(for: values, existingSamplerIDs: existingSamplerIDs)
        let blocking = issues.filter(SamplerFormValidator.isBlocking)
        guard !blocking.isEmpty else { return }
        let reason = blocking.map(Self.describe).joined(separator: " ")
        throw PersistenceError.invalidData(reason: reason)
    }

    private static func describe(_ issue: SamplerFormIssue) -> String {
        switch issue {
        case .samplerIDRequired:
            return "the sampler ID is required."
        case .duplicateSamplerID(let id):
            return "the sampler ID \"\(id)\" is already used."
        }
    }
}

extension AnnotationEditor {
    /// Task 147: a sampler marked with the camera (Place Sampler). `raycast` is the raycast's result as it comes; only
    /// its point is kept, and the pose stored is `SamplerAimPose`'s: upright, facing the way the aimed intake faces.
    public func addSampler(values: SamplerFormValues, aimedAt raycast: SpatialTransform, surfaceNormal: SIMD3<Float>?,
                           provenance: AnnotationProvenance, now: Date) async throws -> SamplerAnnotation {
        let transform = try SamplerAimPose.transform(at: raycast.position, surfaceNormal: surfaceNormal)
        return try await addSampler(values: values, transform: transform, surfaceNormal: surfaceNormal, provenance: provenance, now: now)
    }
}
