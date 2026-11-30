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

    /// Spec §25 Rotate: one 15 degree step about the annotation's own surface
    /// (`AnnotationRotation`). Rotating is not a new placement, so the placement method and
    /// tracking quality stay as they were.
    func rotate(steps: Int) async {
        await rotate(radians: Float(steps) * AnnotateConstants.rotationStepRadians)
    }

    /// Also for the two-finger turn of a selected sampler (task 45), in one save per turn.
    func rotate(radians: Float) async {
        switch selected {
        case .sampler(let sampler):
            await performSave(what: "annotations", feedback: .changes(name: name(of: .sampler(sampler)))) {
                // Task 147: about up, from the way the camera draws it (no room model here), as Review in 3D turns it.
                try await self.editor.moveSampler(
                    id: sampler.id,
                    to: SamplerDrawingPlanner.turned(sampler, geometry: nil, radians: radians),
                    placementMethod: sampler.provenance.placementMethod,
                    trackingQuality: sampler.provenance.trackingQualityAtPlacement,
                    now: Date()
                )
            }
        case .hvac(let hvac):
            // A vent without a measured normal has no measured orientation to turn.
            guard let rotated = AnnotationRotation.rotatedVent(hvac.transform, surfaceNormal: hvac.surfaceNormal?.simd, radians: radians) else { return }
            await performSave(what: "annotations", feedback: .changes(name: name(of: .hvac(hvac)))) {
                try await self.editor.moveHVAC(
                    id: hvac.id,
                    to: rotated,
                    placementMethod: hvac.provenance.placementMethod,
                    trackingQuality: hvac.provenance.trackingQualityAtPlacement,
                    now: Date()
                )
            }
        case .measurement, .referencePoint, nil:
            return
        }
    }

    var canRotateSelection: Bool {
        switch selected {
        case .sampler: return true
        case .hvac(let hvac): return AnnotationRotation.canRotateVent(surfaceNormal: hvac.surfaceNormal?.simd)
        case .measurement, .referencePoint, nil: return false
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
        let deleted = await performSave(what: "annotations", feedback: .deletion(name: name(of: selected))) {
            switch selected {
            case .sampler(let item): try await self.editor.deleteSampler(id: item.id)
            case .hvac(let item): try await self.editor.deleteHVAC(id: item.id)
            case .measurement(let item): try await self.editor.deleteMeasurement(id: item.id)
            case .referencePoint(let item): try await self.editor.deleteReferencePoint(id: item.id)
            }
        }
        if deleted { selectedID = nil }
        // Review 2, M2: a vent the scan found takes its confirmed answer and answered picture with it, as in Review in 3D.
        if deleted, case .hvac(let vent) = selected {
            let outcome = await HVACAnswerRecording.takeBackConfirmation(of: vent, projectStore: environment.projectStore)
            AppLog.record("hvac", "deleted vent answer taken back \(outcome.rawValue)")
        }
    }

    func saveSamplerEdit(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm) async -> Bool {
        let name = AnnotateSaveFeedback.samplerName(samplerID: values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines), samplerType: values.samplerType)
        return await performSave(what: "annotations", feedback: .changes(name: name)) {
            try await self.editor.applySamplerEdit(id: id, values: values, originalValues: originalValues, position: position, now: Date())
        }
    }

    func saveHVACEdit(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm) async -> Bool {
        await performSave(what: "annotations", feedback: .changes(name: AnnotateSaveFeedback.ventName(form.type))) {
            try await self.editor.applyHVACEdit(id: id, form: form, position: position, now: Date())
        }
    }

    func relocate(id: UUID, to hit: RaycastHit, token: FrameGenerationToken?) async {
        if let sampler = annotations.samplers.first(where: { $0.id == id }) {
            // Task 147: the aimed point, upright; a chosen facing stays, else the aimed intake's (`SamplerAimPose`).
            guard let transform = try? SamplerAimPose.transform(at: hit.position, surfaceNormal: hit.normal, movingFrom: sampler) else {
                message = PlacementError.invalidTransform.errorDescription
                return
            }
            await performPlacementSave(token: token, feedback: .changes(name: name(of: .sampler(sampler)))) {
                try await self.editor.relocateSampler(id: id, to: transform, surfaceNormal: hit.normal, trackingQuality: hit.trackingQuality, now: Date())
            }
        } else if let hvac = annotations.hvac.first(where: { $0.id == id }) {
            // Keeps a measured size only together with the measured edge direction.
            guard let relocation = VentRelocation.relocate(hvac, to: hit.position, normal: hit.normal) else {
                message = PlacementError.invalidTransform.errorDescription
                return
            }
            let saved = await performPlacementSave(token: token, feedback: .changes(name: name(of: .hvac(hvac)))) {
                try await self.editor.relocateHVAC(
                    id: id, to: relocation.transform, surfaceNormal: relocation.surfaceNormal,
                    trackingQuality: hit.trackingQuality, clearsSize: relocation.clearsSize, now: Date()
                )
            }
            if saved, relocation.clearsSize {
                alert = .ventMoved(VentRelocation.movedToDifferentSurfaceMessage)
            }
        }
        selectedID = id
    }
}
