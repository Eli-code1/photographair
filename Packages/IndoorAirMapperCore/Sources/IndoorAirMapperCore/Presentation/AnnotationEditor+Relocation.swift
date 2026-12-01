import Foundation
import simd

extension AnnotationEditor {
    /// Move in live AR (spec §25): the sampler is placed again by LiDAR raycast (or, in the 3D
    /// review, by a tap on the room model: `placementMethod`). Unlike
    /// `moveSampler`, the surface normal is replaced too, because the normal of the first
    /// placement belongs to a surface the sampler is no longer on.
    public func relocateSampler(id: UUID, to transform: SpatialTransform, surfaceNormal: SIMD3<Float>?, trackingQuality: TrackingQuality, now: Date, placementMethod: PlacementMethod = .lidarRaycast) async throws {
        try await relocateSampler(id: id, surfaceNormal: surfaceNormal, trackingQuality: trackingQuality, now: now, placementMethod: placementMethod) { _ in transform }
    }

    /// Task 147: Move with the camera. `raycast` is the raycast's result as it comes; only its point is kept, and the
    /// pose is `SamplerAimPose`'s for a move, worked out from the sampler as it is when the move is saved.
    public func relocateSampler(id: UUID, aimedAt raycast: SpatialTransform, surfaceNormal: SIMD3<Float>?, trackingQuality: TrackingQuality, now: Date) async throws {
        try await relocateSampler(id: id, surfaceNormal: surfaceNormal, trackingQuality: trackingQuality, now: now, placementMethod: .lidarRaycast) { sampler in
            try SamplerAimPose.transform(at: raycast.position, surfaceNormal: surfaceNormal, movingFrom: sampler)
        }
    }

    private func relocateSampler(id: UUID, surfaceNormal: SIMD3<Float>?, trackingQuality: TrackingQuality, now: Date, placementMethod: PlacementMethod,
                                 transform makeTransform: (SamplerAnnotation) throws -> SpatialTransform) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.samplers.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("sampler")
            }
            var sampler = annotations.samplers[index]
            let transform = try makeTransform(sampler)
            sampler.provenance = Self.leavingTheSuggestedSpot(sampler.provenance, from: sampler.transform.position, to: transform.position)
            sampler.transform = transform
            sampler.surfaceNormal = surfaceNormal.map(CodableVector3.init)
            sampler.provenance.placementMethod = placementMethod
            sampler.provenance.trackingQualityAtPlacement = trackingQuality
            sampler.provenance = markedForTheVisit(sampler.provenance)
            sampler.updatedAt = now
            annotations.samplers[index] = sampler
            try await persist(annotations)
        }
    }

    /// Audit REV-5: a sampler moved by hand more than `PlacementSuggestionAcceptance`'s 10 cm from where it was no longer
    /// stands at the app's suggested spot, so the record of the suggestion and its suggested facing go. A smaller
    /// nudge keeps them, as the first save does. Review of task 96, L7: the moves add up (`offsetFromSuggestedSpot`),
    /// so ten moves of 9 cm in one direction leave the suggested spot too.
    static func leavingTheSuggestedSpot(_ provenance: AnnotationProvenance, from old: SIMD3<Float>, to new: SIMD3<Float>) -> AnnotationProvenance {
        guard provenance.suggestion != nil || provenance.facing == .suggested || provenance.facing == .suggestedThenTurnedByUser,
              new != old, SpatialMath.isFinite(new), SpatialMath.isFinite(old) else { return provenance }
        let offset = (provenance.suggestion?.offsetFromSuggestedSpot?.simd ?? .zero) + (new - old)
        guard simd_length(offset) > PlacementSuggestionAcceptance.maximumAdjustmentMeters else {
            var nudged = provenance
            nudged.suggestion?.offsetFromSuggestedSpot = CodableVector3(offset)
            return nudged
        }
        var changed = provenance
        changed.suggestion = nil
        if changed.facing == .suggested || changed.facing == .suggestedThenTurnedByUser { changed.facing = nil }
        return changed
    }

    /// Review 2, L2: the turn that takes `old` onto `new`. Between level facings it turns about world up, so out and down
    /// stays down (between exactly opposite walls the shortest turn's axis is arbitrary); between exactly opposite
    /// vertical facings (floor and ceiling) only the vertical part flips. Review 3, N5: the camera's facings carry a
    /// little vertical noise, so "level" is within `levelFacingDegrees` (30) of level: the turn about up by the angle
    /// between their level parts, then the small remaining shortest turn onto the new facing.
    static func turned(_ direction: SIMD3<Float>, from old: SIMD3<Float>, to new: SIMD3<Float>) -> SIMD3<Float> {
        let levelOld = SIMD3<Float>(old.x, 0, old.z), levelNew = SIMD3<Float>(new.x, 0, new.z)
        let nearlyLevel = sin(levelFacingDegrees * .pi / 180)
        if abs(old.y) < nearlyLevel, abs(new.y) < nearlyLevel, simd_length(levelOld) > .ulpOfOne, simd_length(levelNew) > .ulpOfOne {
            let a = simd_normalize(levelOld), b = simd_normalize(levelNew)
            let angle = atan2(simd_cross(a, b).y, simd_dot(a, b))
            let yaw = simd_quatf(angle: angle, axis: SIMD3(0, 1, 0))
            let rest = simd_quatf(from: simd_normalize(yaw.act(old)), to: simd_normalize(new))
            return rest.act(yaw.act(direction))
        }
        if simd_dot(old, new) < -0.999, abs(old.y) > 0.999 {
            return SIMD3(direction.x, -direction.y, direction.z)
        }
        return simd_quatf(from: old, to: new).act(direction)
    }

    /// Within this many degrees of level a facing counts as a wall's for `turned`.
    static let levelFacingDegrees: Float = 30

    /// Move in live AR for a vent. Same reasoning as `relocateSampler`. `clearsSize` removes a
    /// size that no longer matches the pose (`VentRelocation`), in the same save.
    public func relocateHVAC(id: UUID, to transform: SpatialTransform, surfaceNormal: SIMD3<Float>?, trackingQuality: TrackingQuality, clearsSize: Bool = false, now: Date, placementMethod: PlacementMethod = .lidarRaycast) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("vent")
            }
            var hvac = annotations.hvac[index]
            // Audit REV-6: on another surface a chosen direction turns with the vent, as it was to its old surface.
            if let old = VentDirectionFrame.unit(hvac.surfaceNormal?.simd), let new = VentDirectionFrame.unit(surfaceNormal),
               simd_dot(old, new) < cos(VentRelocation.maximumNormalChangeDegrees * .pi / 180),
               let direction = VentDirectionFrame.unit(hvac.direction?.simd) {
                hvac.direction = CodableVector3(Self.turned(direction, from: old, to: new))
            }
            hvac.transform = transform
            hvac.surfaceNormal = surfaceNormal.map(CodableVector3.init)
            // Task b111: moved by hand, so its facing is no longer the scan's measurement.
            hvac.plateTiltDegrees = nil
            if clearsSize {
                hvac.widthMeters = nil
                hvac.heightMeters = nil
                hvac.sizeSource = nil
            }
            hvac.provenance.placementMethod = placementMethod
            hvac.provenance.trackingQualityAtPlacement = trackingQuality
            hvac.provenance = markedForTheVisit(hvac.provenance)
            hvac.updatedAt = now
            // Task b85: saved inside the room model.
            let (placed, move) = await intoRoom(hvac)
            annotations.hvac[index] = placed
            try await persist(annotations)
            if let move { await recordMoves([move], source: placementMethod == .roomModelTap ? .reviewMove : .cameraMove, now: now) }
        }
    }
}
