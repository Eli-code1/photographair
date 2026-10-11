import Foundation
import simd

extension AnnotationEditor {
    /// A generic AR measurement between two raycast points (spec §39). Provenance has no
    /// meaningful "type" to classify, so `classificationMethod` is `.unclassified` and
    /// `detectionMethod` is `.notApplicable`: this feature was placed, not detected or typed.
    @discardableResult
    public func addMeasurement(pointA: SIMD3<Float>, pointB: SIMD3<Float>, label: String?, trackingQuality: TrackingQuality, now: Date) async throws -> MeasurementAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            // Review Focus 3 (degenerate geometry): a non-finite point, or two identical points
            // (a zero-length "measurement"), is rejected instead of ever reaching storage.
            guard SpatialMath.isFinite(pointA), SpatialMath.isFinite(pointB) else {
                throw PersistenceError.invalidData(reason: "the measurement points are invalid.")
            }
            guard pointA != pointB else {
                throw PersistenceError.invalidData(reason: "the two measurement points are the same location.")
            }
            let provenance = AnnotationProvenance(
                placementMethod: .lidarRaycast,
                classificationMethod: .unclassified,
                detectionMethod: .notApplicable,
                estimated: false,
                trackingQualityAtPlacement: trackingQuality
            )
            let measurement = MeasurementAnnotation(
                label: Self.nilIfBlank(label),
                pointA: CodableVector3(pointA),
                pointB: CodableVector3(pointB),
                createdAt: now,
                provenance: markedForTheVisit(provenance)
            )
            annotations.measurements.append(measurement)
            try await persist(annotations)
            return measurement
        }
    }

    public func deleteMeasurement(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.measurements.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("measurement")
            }
            annotations.measurements.remove(at: index)
            try await persist(annotations)
        }
    }

    /// A named landmark for lining the saved model up with the real room later (spec §76).
    @discardableResult
    public func addReferencePoint(label: String, transform: SpatialTransform, trackingQuality: TrackingQuality, now: Date, placementMethod: PlacementMethod = .lidarRaycast) async throws -> ReferencePointAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLabel.isEmpty else {
                throw PersistenceError.invalidData(reason: "a label is required.")
            }
            let provenance = AnnotationProvenance(
                placementMethod: placementMethod,
                classificationMethod: .unclassified,
                detectionMethod: .notApplicable,
                estimated: false,
                trackingQualityAtPlacement: trackingQuality
            )
            let referencePoint = ReferencePointAnnotation(
                label: trimmedLabel,
                transform: transform,
                createdAt: now,
                provenance: markedForTheVisit(provenance)
            )
            annotations.referencePoints.append(referencePoint)
            try await persist(annotations)
            return referencePoint
        }
    }

    public func deleteReferencePoint(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.referencePoints.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("reference point")
            }
            annotations.referencePoints.remove(at: index)
            try await persist(annotations)
        }
    }
}
