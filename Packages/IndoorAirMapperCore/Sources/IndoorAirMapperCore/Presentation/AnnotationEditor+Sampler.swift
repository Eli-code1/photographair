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
                samplerType: Self.nilIfBlank(values.samplerType),
                transform: transform,
                surfaceNormal: surfaceNormal.map(CodableVector3.init),
                intakeHeightMeters: LocalizedNumberParser.parseMeters(values.intakeHeightText),
                cartridgeID: Self.nilIfBlank(values.cartridgeID),
                notes: Self.nilIfBlank(values.notes),
                createdAt: now,
                updatedAt: now,
                provenance: provenance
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
            sampler.samplerType = Self.nilIfBlank(values.samplerType)
            sampler.intakeHeightMeters = LocalizedNumberParser.parseMeters(values.intakeHeightText)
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
            sampler.transform = transform
            sampler.provenance.placementMethod = placementMethod
            sampler.provenance.trackingQualityAtPlacement = trackingQuality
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
    private static func validateBlocking(values: SamplerFormValues, existingSamplerIDs: [String]) throws {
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
        case .intakeHeightNotANumber:
            return "the intake height is not a number."
        case .intakeHeightOutOfRange:
            return "the intake height must be between 0 and 10 meters."
        }
    }
}
