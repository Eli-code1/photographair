import Foundation
import simd

/// The image a confirmed candidate brings along as the vent's reference picture.
public struct HVACReferencePhoto: Sendable {
    public var data: Data
    public var fileExtension: String

    public init(data: Data, fileExtension: String) {
        self.data = data
        self.fileExtension = fileExtension
    }
}

extension AnnotationEditor {
    /// A researcher pointing and placing an HVAC feature by hand (spec §36): the position comes
    /// from an AR raycast (or a tap on the room model, `placementMethod`), and the type was typed
    /// in, not detected.
    @discardableResult
    public func addManualHVAC(
        type: HVACType,
        transform: SpatialTransform,
        surfaceNormal: SIMD3<Float>?,
        widthMeters: Double?,
        heightMeters: Double?,
        trackingQuality: TrackingQuality,
        now: Date,
        dischargePattern: DischargePattern = .unknown,
        direction: CodableVector3? = nil,
        blowsBothWays: Bool = false,
        notes: String? = nil,
        placementMethod: PlacementMethod = .lidarRaycast,
        referencePhoto: HVACReferencePhoto? = nil,
        sizeSource: VentSizeSource? = nil,
        airAnswer: VentAirAnswer? = nil
    ) async throws -> HVACAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            // Task 36: the picture of a candidate the app saw here, when the user took it. Written
            // first, like any room photo, and removed again if the annotations save fails.
            var photo: PhotoAnnotation?
            if let referencePhoto {
                let path = try await store.savePhoto(referencePhoto.data, fileExtension: referencePhoto.fileExtension, projectID: projectID, roomID: roomID)
                photo = PhotoAnnotation(roomID: roomID, relativePath: path, category: .hvac, note: nil, capturedAt: now, cameraTransform: nil)
            }
            let provenance = AnnotationProvenance(
                placementMethod: placementMethod,
                classificationMethod: .userEntered,
                detectionMethod: .manual,
                estimated: false,
                trackingQualityAtPlacement: trackingQuality
            )
            // Pattern, direction, and notes go into the same single save as the vent itself.
            let blowing = VentDirectionStoredValues(dischargePattern: dischargePattern, direction: direction, blowsBothWays: blowsBothWays).forType(type)
            let hvac = HVACAnnotation(
                type: type,
                transform: transform,
                widthMeters: widthMeters,
                heightMeters: heightMeters,
                surfaceNormal: surfaceNormal.map(CodableVector3.init),
                direction: blowing.direction,
                dischargePattern: blowing.dischargePattern,
                detectionMethod: .manual,
                detectionScore: nil,
                userConfirmed: true,
                notes: Self.nilIfBlank(notes),
                createdAt: now,
                updatedAt: now,
                provenance: markedForTheVisit(provenance),
                referencePhotoID: photo?.id,
                // Without a stated source, a size of a vent placed by hand came from the app's own
                // measuring: the corner taps, the outline (task 37), or the candidate the app saw
                // there (task 36). A size set by the user says so. No size has no source.
                sizeSource: widthMeters != nil || heightMeters != nil ? (sizeSource ?? .measuredByApp) : nil,
                blowsBothWays: blowing.blowsBothWays ? true : nil,
                airAnswer: airAnswer
            )
            // Task b85: saved inside the room model.
            let (placed, move) = await intoRoom(hvac)
            annotations.hvac.append(placed)
            if let photo { annotations.photos.append(photo) }
            do {
                try await persist(annotations)
            } catch {
                if let photo {
                    try? await store.deletePhoto(relativePath: photo.relativePath, projectID: projectID, roomID: roomID)
                }
                throw error
            }
            if let move { await recordMoves([move], source: placementMethod == .roomModelTap ? .reviewPlacement : .cameraPlacement, now: now) }
            return placed
        }
    }

    /// A stable auto-detected candidate the user confirmed is really an HVAC feature (spec §34, §35).
    /// The position is the candidate's own running-mean center, and the orientation is built from
    /// the candidate's observed plane normal via `SpatialTransform.planeAligned`, matching the
    /// Room geometry convention that a rectangle lies in the local XY plane of its transform with
    /// the normal as local Z. The turn in the plane comes from the candidate's measured width
    /// direction. A candidate without one (an older file) is posed by that helper's convention.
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
        direction: CodableVector3? = nil,
        blowsBothWays: Bool = false,
        referencePhoto: HVACReferencePhoto? = nil,
        typeSuggestion: VentTypeSuggestionRecord? = nil,
        airAnswer: VentAirAnswer? = nil,
        markedDuringScan: Bool = false,
        now: Date
    ) async throws -> HVACAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let transform: SpatialTransform
            do {
                transform = try candidate.confirmedTransform()
            } catch {
                throw PersistenceError.invalidData(reason: "the candidate's position or orientation is invalid.")
            }

            // The picture is written first, like any room photo, and becomes part of the same
            // annotations save as the vent. If that save fails, the picture is removed again.
            var photo: PhotoAnnotation?
            if let referencePhoto {
                let path = try await store.savePhoto(referencePhoto.data, fileExtension: referencePhoto.fileExtension, projectID: projectID, roomID: roomID)
                photo = PhotoAnnotation(roomID: roomID, relativePath: path, category: .hvac, note: nil, capturedAt: now, cameraTransform: nil)
            }
            var record = typeSuggestion
            record?.acceptedByUser = typeSuggestion?.suggestedType == type
            let blowing = VentDirectionStoredValues(dischargePattern: dischargePattern, direction: direction, blowsBothWays: blowsBothWays).forType(type)
            let provenance = AnnotationProvenance(
                placementMethod: .visionProjection,
                classificationMethod: record?.classificationMethod ?? .userConfirmed,
                detectionMethod: .visionRectangle,
                estimated: true,
                markedDuringScan: markedDuringScan ? true : nil,
                // Bug hunt 7: which search found it, and the candidate.
                detectedBy: VentDetectionRecord(
                    source: candidate.source, boxSource: candidate.boxSource, candidateID: candidate.id, broughtUpByTaps: candidate.broughtUpByTaps
                )
            )
            let hvac = HVACAnnotation(
                type: type,
                transform: transform,
                widthMeters: Double(candidate.widthMeters),
                heightMeters: Double(candidate.heightMeters),
                surfaceNormal: candidate.normal,
                direction: blowing.direction,
                dischargePattern: blowing.dischargePattern,
                detectionMethod: .visionAutomatic,
                detectionScore: Double(score.total),
                userConfirmed: true,
                createdAt: now,
                updatedAt: now,
                provenance: provenance,
                referencePhotoID: photo?.id,
                typeSuggestion: record,
                sizeSource: .measuredByApp,
                blowsBothWays: blowing.blowsBothWays ? true : nil,
                airAnswer: airAnswer
            )
            // Task b85: saved inside the room model.
            let (inRoom, move) = await intoRoom(hvac)
            var placed = inRoom
            // Task b111: the lean the scan measured from the surface it lies on, when it is more than 15 degrees.
            // Fix round 1: only from a plane fit through four corners, never a detector box's single center hit.
            // Task b115, fix round 1: or from its four-corner sightings' own facing (`HVACCandidate.trustedFacing`), center
            // hits ignored. Fix round 2 (review finding 2): only when that is the facing being saved, so a candidate whose
            // normal is the mean of every sighting never gets a tilt from it.
            placed.plateTiltDegrees = candidate.facesItsTrustedFacing ? await measuredTilt(of: placed) : nil
            // Bug hunt 6: a flat vent is saved where Review in 3D draws it, on its surface, so the airflow, the export
            // and the lab get that place (a floor register measured 7.6 cm up was saved floating). A tilted one keeps
            // the place the scan measured (b115), and one moved into the room (b85) keeps its few millimeters in front
            // of the surface.
            if placed.plateTiltDegrees == nil, move == nil { placed = await onItsSurface(placed) }
            annotations.hvac.append(placed)
            if let photo { annotations.photos.append(photo) }
            do {
                try await persist(annotations)
            } catch {
                if let photo {
                    try? await store.deletePhoto(relativePath: photo.relativePath, projectID: projectID, roomID: roomID)
                }
                throw error
            }
            if let move { await recordMoves([move], source: markedDuringScan ? .scanOutlineKept : .scanCandidateKept, now: now) }
            return placed
        }
    }

    /// Stored with the candidate's center, width, and height (spec §33) so the same spot is not
    /// suggested again.
    /// Task 33: the record keeps the candidate itself, its normal, and the scan it was found in, so
    /// the room can list it as "Rejected before" and the user can bring it back.
    public func rejectCandidate(_ candidate: HVACCandidate, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            // Without the room record the scan is not known; the record is then compared with any scan.
            let scanCompletedAt = try? await store.loadRoom(projectID: projectID, roomID: roomID).scanCompletedAt
            let rejected = RejectedHVACCandidate(rejecting: candidate, scanCompletedAt: scanCompletedAt ?? nil, at: now)
            annotations.rejectedHVACCandidates.append(rejected)
            try await persist(annotations)
        }
    }

    /// "Bring Back" (Task 33): the rejection is taken back, so the thing is offered again.
    /// Returns the candidate the rejection kept, nil for an older record that kept none.
    @discardableResult
    public func restoreRejectedCandidate(id: UUID) async throws -> HVACCandidate? {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.rejectedHVACCandidates.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("vent answered Not a Vent")
            }
            let restored = annotations.rejectedHVACCandidates.remove(at: index)
            try await persist(annotations)
            return restored.candidate
        }
    }

    /// Replaces the stored HVAC feature by id. `createdAt` always comes from what is already
    /// stored, never from the caller, so a stale copy cannot rewrite history.
    public func updateHVAC(_ annotation: HVACAnnotation, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == annotation.id }) else {
                throw Self.notFound("vent")
            }
            var updated = annotation
            VentDirectionStoredValues(vent: annotation).forType(annotation.type).apply(to: &updated)
            updated.createdAt = annotations.hvac[index].createdAt
            updated.updatedAt = now
            let (placed, move) = await intoRoom(updated)
            annotations.hvac[index] = placed
            try await persist(annotations)
            if let move { await recordMoves([move], source: .edited, now: now) }
        }
    }

    /// Replaces `placementMethod` and `trackingQualityAtPlacement`; every other field is kept.
    public func moveHVAC(id: UUID, to transform: SpatialTransform, placementMethod: PlacementMethod, trackingQuality: TrackingQuality, now: Date) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("vent")
            }
            var hvac = annotations.hvac[index]
            // Audit PRES-5: only turned (the same place), nothing was placed, so the visit mark stays as it was.
            let onlyTurned = simd_distance(hvac.transform.position, transform.position) <= 0.001
            let visitMark = hvac.provenance.placedAfterRelocalization
            let frameMark = hvac.provenance.frameAlignment
            hvac.transform = transform
            hvac.provenance.placementMethod = placementMethod
            hvac.provenance.trackingQualityAtPlacement = trackingQuality
            hvac.provenance = markedForTheVisit(hvac.provenance)
            if onlyTurned {
                hvac.provenance.placedAfterRelocalization = visitMark
                hvac.provenance.frameAlignment = frameMark
            }
            hvac.updatedAt = now
            let (placed, move) = await intoRoom(hvac)
            annotations.hvac[index] = placed
            try await persist(annotations)
            if let move { await recordMoves([move], source: .turned, now: now) }
        }
    }

    public func deleteHVAC(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.hvac.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("vent")
            }
            let removed = annotations.hvac.remove(at: index)
            // Audit ANNO-4: its reference picture goes with it; another vent's or a room photo stays.
            let picture = removed.referencePhotoID.flatMap { id in annotations.photos.first { $0.id == id } }
            if let picture { annotations.photos.removeAll { $0.id == picture.id } }
            try await persist(annotations)
            if let picture {
                // The vent is gone either way; a file that can't be removed is only logged.
                do {
                    try await store.deletePhoto(relativePath: picture.relativePath, projectID: projectID, roomID: roomID)
                } catch {
                    AppLog.persistence.error("A deleted vent's picture could not be removed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }
}
