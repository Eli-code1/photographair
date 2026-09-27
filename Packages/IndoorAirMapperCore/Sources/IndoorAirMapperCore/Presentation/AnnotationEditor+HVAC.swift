import Foundation
import simd

extension AnnotationEditor {
    /// A researcher pointing and placing an HVAC feature by hand (spec §36): the position comes
    /// from an AR raycast, and the type was typed in, not detected.
    @discardableResult
    public func addManualHVAC(
        type: HVACType,
        transform: SpatialTransform,
        surfaceNormal: SIMD3<Float>?,
        widthMeters: Double?,
        heightMeters: Double?,
        trackingQuality: TrackingQuality,
        now: Date
    ) async throws -> HVACAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let provenance = AnnotationProvenance(
                placementMethod: .lidarRaycast,
                classificationMethod: .userEntered,
                detectionMethod: .manual,
                estimated: false,
                trackingQualityAtPlacement: trackingQuality
            )
            let hvac = HVACAnnotation(
                type: type,
                transform: transform,
                widthMeters: widthMeters,
                heightMeters: heightMeters,
                surfaceNormal: surfaceNormal.map(CodableVector3.init),
                detectionMethod: .manual,
                detectionScore: nil,
                userConfirmed: true,
                createdAt: now,
                updatedAt: now,
                provenance: provenance
            )
            annotations.hvac.append(hvac)
            try await persist(annotations)
            return hvac
        }
    }

    /// A stable auto-detected candidate the user confirmed is really an HVAC feature (spec §34, §35).
    /// The position is the candidate's own running-mean center, and the orientation is built from
    /// the candidate's observed plane normal via `SpatialTransform.planeAligned`, matching the
    /// Room geometry convention that a rectangle lies in the local XY plane of its transform with
    /// the normal as local Z (see that helper's doc comment: the in-plane rotation is a rendering
    /// convention, not something the detector observed).
    @discardableResult
    /// `dischargePattern` is set before the one save, so a confirm is never half stored (a second
    /// save that failed would leave an annotation behind that a retry would duplicate).
    /// `typeSuggestion` is the suggestion shown in the confirm sheet. Its `acceptedByUser` is
    /// recomputed from `type`, so the stored record and the classification method always agree
    /// with the type that was actually saved.
    public func confirmCandidate(
        _ candidate: HVACCandidate,
        score: HVACCandidateScore,
        type: HVACType,
        dischargePattern: DischargePattern = .unknown,
        typeSuggestion: VentTypeSuggestionRecord? = nil,
        now: Date
    ) async throws -> HVACAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let transform: SpatialTransform
            do {
                transform = try SpatialTransform.planeAligned(center: candidate.center.simd, normal: candidate.normal.simd)
            } catch {
                // Review Focus 3 (degenerate geometry): a candidate with a non-finite or
                // zero-length center/normal is rejected with a handled error instead of ever
                // reaching storage.
                throw PersistenceError.invalidData(reason: "the candidate's position or orientation is invalid.")
            }
            var record = typeSuggestion
            record?.acceptedByUser = typeSuggestion?.suggestedType == type
            let provenance = AnnotationProvenance(
                placementMethod: .visionProjection,
                classificationMethod: record?.classificationMethod ?? .userConfirmed,
                detectionMethod: .visionRectangle,
                estimated: true
            )
            let hvac = HVACAnnotation(
                type: type,
                transform: transform,
                widthMeters: Double(candidate.widthMeters),
                heightMeters: Double(candidate.heightMeters),
                surfaceNormal: candidate.normal,
                dischargePattern: dischargePattern,
                detectionMethod: .visionAutomatic,
                detectionScore: Double(score.total),
                userConfirmed: true,
                createdAt: now,
                updatedAt: now,
                provenance: provenance,
                typeSuggestion: record
            )
            annotations.hvac.append(hvac)
            try await persist(annotations)
            return hvac
        }
    }

    /// Stored with the candidate's center, width, and height (spec §33) so the same spot is not
    /// suggested again.
    public func rejectCandidate(_ candidate: HVACCandidate, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let rejected = RejectedHVACCandidate(
                center: candidate.center,
                widthMeters: Double(candidate.widthMeters),
                heightMeters: Double(candidate.heightMeters),
                rejectedAt: now
            )
            annotations.rejectedHVACCandidates.append(rejected)
            try await persist(annotations)
        }
    }

    /// Replaces the stored HVAC feature by id. `createdAt` always comes from what is already
    /// stored, never from the caller, so a stale copy cannot rewrite history.
    public func updateHVAC(_ annotation: HVACAnnotation, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == annotation.id }) else {
                throw Self.notFound("HVAC feature")
            }
            var updated = annotation
            updated.createdAt = annotations.hvac[index].createdAt
            updated.updatedAt = now
            annotations.hvac[index] = updated
            try await persist(annotations)
        }
    }

    /// Replaces `placementMethod` and `trackingQualityAtPlacement`; every other field is kept.
    public func moveHVAC(id: UUID, to transform: SpatialTransform, placementMethod: PlacementMethod, trackingQuality: TrackingQuality, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("HVAC feature")
            }
            var hvac = annotations.hvac[index]
            hvac.transform = transform
            hvac.provenance.placementMethod = placementMethod
            hvac.provenance.trackingQualityAtPlacement = trackingQuality
            hvac.updatedAt = now
            annotations.hvac[index] = hvac
            try await persist(annotations)
        }
    }

    public func deleteHVAC(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("HVAC feature")
            }
            annotations.hvac.remove(at: index)
            try await persist(annotations)
        }
    }
}
