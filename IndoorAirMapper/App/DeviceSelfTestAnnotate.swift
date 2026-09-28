#if DEBUG
// Debug builds only. The `annotate` mode of the device self test: live AR annotation driven
// through the same AnnotateModel that the annotation screen's buttons drive, with the real
// AnnotateView on screen.

import CoreGraphics
import Foundation
import ImageIO
import IndoorAirMapperCore
import simd

extension DeviceSelfTest {
    /// A second image point for the second sampler, away from the center.
    static let secondSamplerImagePoint = CGPoint(x: 0.35, y: 0.40)
    static let centerImagePoint = CGPoint(x: 0.5, y: 0.5)
    /// Three points for the vent size step, around the vent's center hit.
    static let ventCornerImagePoints = [CGPoint(x: 0.45, y: 0.45), CGPoint(x: 0.55, y: 0.45), CGPoint(x: 0.50, y: 0.55)]

    func runAnnotate() async throws {
        let project = try await makeProject()
        let scan = try await scanRoom(named: "Self Test Annotation Room", in: project, captureSeconds: Self.captureSeconds)
        await reportResult(of: scan)
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
        }
        // The same code the completion screen's buttons run: a scan that did not pass the
        // alignment check needs the recorded choice before annotation opens.
        if completion.placementBlockMessage != nil {
            let unlocked = await scan.model.recordChoiceToContinue()
            emit("alignmentChoiceRecorded unlocked=\(unlocked) verdict=\(completion.alignment?.result.verdict.rawValue ?? "none")")
        }
        let roomID = scan.model.roomID
        let model = AnnotateModel(projectID: project.id, roomID: roomID, environment: environment)
        annotation = model
        let ready = await wait(upTo: 20) { !model.isPreparing && model.isPlacementAllowedNow }
        emit("annotationOpened ready=\(ready) roomActive=\(model.isRoomActive) status=\"\(SelfTestText.oneLine(model.placementStatusMessage ?? "none"))\"")
        guard ready else { throw SelfTestFailure("placing never became allowed in the annotation screen") }

        var aimed: [String: CGPoint] = [:]
        try await placeSampler("SELFTEST-001", at: nil, model: model)
        aimed["SELFTEST-001"] = Self.centerImagePoint
        try await placeSampler("SELFTEST-002", at: Self.secondSamplerImagePoint, model: model)
        aimed["SELFTEST-002"] = Self.secondSamplerImagePoint
        try await placeSupplyVent(model: model)
        try await measureBetweenSamplers(model: model)
        try await placeReferencePoint(model: model)
        try await takePhoto(model: model)
        try await editSheetsCancelAndSave(model: model)

        try await Task.sleep(for: .seconds(1))
        await reportAnnotations(model: model, projectID: project.id, roomID: roomID, aimed: aimed)
        await reportTapSelection(model: model)
        try await reportRotateAndMove(model: model)
        model.close()
        annotation = nil
    }

    /// How long a sheet is given to be really on screen. Cancel and Save must run while the form
    /// is presented, as they do when a person taps them: that is where the forms crashed.
    static let presentationSeconds = 1.0

    /// Cancel on a presented form, through the same call as the form's Cancel button.
    private func cancelPresentedForm(_ name: String, model: AnnotateModel) async throws {
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        model.discardPending()
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        emit("formCancelled form=\(name) sheet=\(model.sheet?.rawValue ?? "none") alive=true")
    }

    private func placeSampler(_ samplerID: String, at point: CGPoint?, model: AnnotateModel) async throws {
        model.choose(.sampler)
        try await placeWithRetries(at: point, model: model) { model.sheet == .samplerForm }
        try await cancelPresentedForm("sampler", model: model)
        model.choose(.sampler)
        try await placeWithRetries(at: point, model: model) { model.sheet == .samplerForm }
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        model.pendingSampler?.values.samplerID = samplerID
        let saved = await model.saveSampler()
        if saved { model.sheet = nil }
        emit("samplerSaved id=\(samplerID) saved=\(saved) message=\"\(SelfTestText.oneLine(model.message ?? "none"))\"")
        try await Task.sleep(for: .milliseconds(800))
    }

    private func placeSupplyVent(model: AnnotateModel) async throws {
        model.chooseHVACType(.supply)
        try await placeWithRetries(at: nil, model: model) { model.sheet == .hvacForm }
        try await cancelPresentedForm("hvac", model: model)
        model.chooseHVACType(.supply)
        try await placeWithRetries(at: nil, model: model) { model.sheet == .hvacForm }
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        let normal = model.pendingHVAC?.placement.surfaceNormal
        emit("ventPlaced normalMeasured=\(normal != nil) normal=\(normal.map(SelfTestText.describe) ?? "none")")
        if normal != nil {
            await measureVentSize(model: model)
        }
        model.pendingHVAC?.direction.choose(.straightDown)
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        let saved = await model.saveHVAC()
        if saved { model.sheet = nil }
        emit("ventSaved saved=\(saved)")
        try await Task.sleep(for: .milliseconds(800))
    }

    /// The three-corner size step at three fixed image points, through the real placement code.
    private func measureVentSize(model: AnnotateModel) async {
        model.beginVentSizeMeasurement()
        for point in Self.ventCornerImagePoints {
            model.message = nil
            model.place(normalizedImagePoint: point)
            if let message = model.message {
                emit("ventCorner point=\(point.x),\(point.y) rejected=\"\(SelfTestText.oneLine(message))\"")
            }
        }
        if let rectangle = model.pendingHVAC?.rectangle {
            emit("ventSize width=\(String(format: "%.3f", rectangle.widthMeters)) height=\(String(format: "%.3f", rectangle.heightMeters)) "
                + "center=\(SelfTestText.describe(rectangle.center))")
        } else {
            emit("ventSize none")
            model.cancelMode()
        }
        if model.sheet != .hvacForm { model.sheet = .hvacForm }
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// The measurement tool, aimed at the same two image points as the two samplers.
    private func measureBetweenSamplers(model: AnnotateModel) async throws {
        model.choose(.measure)
        try await placeWithRetries(at: nil, model: model) { model.measurement.nextPointTitle == "Set Point B" }
        try await placeWithRetries(at: Self.secondSamplerImagePoint, model: model) { model.measurement.canSave }
        emit("measurementReady text=\"\(model.measurement.distanceText ?? "none")\"")
        await model.saveMeasurement()
        emit("measurementSaved saved=\(model.mode == .idle)")
    }

    private func placeReferencePoint(model: AnnotateModel) async throws {
        model.choose(.referencePoint)
        try await placeWithRetries(at: nil, model: model) { model.sheet == .referencePointForm }
        try await cancelPresentedForm("referencePoint", model: model)
        model.choose(.referencePoint)
        try await placeWithRetries(at: nil, model: model) { model.sheet == .referencePointForm }
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        model.pendingReferencePoint?.label = "SELFTEST-REF"
        let saved = await model.saveReferencePoint()
        if saved { model.sheet = nil }
        emit("referencePointSaved saved=\(saved)")
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
    }

    /// The edit sheets: Cancel (the sheet's Cancel dismisses it), then a notes change saved
    /// through the same model call as the sheet's Save, while the sheet is presented.
    private func editSheetsCancelAndSave(model: AnnotateModel) async throws {
        guard let sampler = model.annotations.samplers.first else { return }
        model.select(annotationID: sampler.id)
        model.beginEdit()
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        model.sheet = nil
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        emit("editSheetCancelled sheet=\(model.sheet?.rawValue ?? "none")")
        model.select(annotationID: sampler.id)
        model.beginEdit()
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        let original = ReviewSamplerForm.values(from: sampler)
        var values = original
        values.notes = "self test edit"
        let saved = await model.saveSamplerEdit(id: sampler.id, values: values, originalValues: original, position: ReviewPositionForm(position: sampler.transform.position))
        if saved { model.sheet = nil }
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        emit("editSheetSaved saved=\(saved) notesStored=\(model.annotations.samplers.first { $0.id == sampler.id }?.notes == "self test edit")")
        model.select(annotationID: nil)
    }

    private func takePhoto(model: AnnotateModel) async throws {
        model.choose(.photo)
        guard await wait(upTo: 10, until: { model.sheet == .photoForm }) else {
            throw SelfTestFailure("photo form did not appear, message=\(SelfTestText.oneLine(model.message ?? "none"))")
        }
        try await cancelPresentedForm("photo", model: model)
        model.choose(.photo)
        guard await wait(upTo: 10, until: { model.sheet == .photoForm }) else {
            throw SelfTestFailure("photo form did not appear again, message=\(SelfTestText.oneLine(model.message ?? "none"))")
        }
        try await Task.sleep(for: .seconds(Self.presentationSeconds))
        model.pendingPhoto?.category = .roomOverview
        let saved = await model.savePhoto()
        if saved { model.sheet = nil }
        emit("photoSaved saved=\(saved)")
    }

    /// Nobody holds the iPad, so a miss is retried a few times. Every try is the real placement code.
    private func placeWithRetries(at point: CGPoint?, model: AnnotateModel, until done: () -> Bool) async throws {
        for attempt in 1...5 {
            model.message = nil
            model.place(normalizedImagePoint: point)
            if done() {
                emit("placed attempt=\(attempt) point=\(point.map { "\($0.x),\($0.y)" } ?? "center")")
                return
            }
            emit("placeFailed attempt=\(attempt) message=\"\(SelfTestText.oneLine(model.message ?? "none"))\"")
            try await Task.sleep(for: .seconds(1))
        }
        throw SelfTestFailure("placing failed five times")
    }

    private func reportAnnotations(model: AnnotateModel, projectID: UUID, roomID: UUID, aimed: [String: CGPoint]) async {
        guard let stored = try? await store.loadAnnotations(projectID: projectID, roomID: roomID) else {
            emit("readBack failed")
            return
        }
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        let markers = model.debugHooks.markerWorldTransforms()
        emit("readBack samplers=\(stored.samplers.count) hvac=\(stored.hvac.count) measurements=\(stored.measurements.count) photos=\(stored.photos.count)")
        for sampler in stored.samplers {
            emit("sampler id=\(sampler.samplerID) position=\(SelfTestText.describe(sampler.transform.position)) "
                + "normal=\(sampler.surfaceNormal.map { SelfTestText.describe($0.simd) } ?? "none") "
                + "\(describe(sampler.provenance)) marker=\(markerCheck(markers[sampler.id], expected: sampler.transform.simdMatrix)) "
                + "nearestSurface=\(nearestSurface(sampler.transform.position, geometry: geometry)) "
                + "reprojection=\(reprojection(sampler.transform.position, aimed: aimed[sampler.samplerID], model: model))")
        }
        for hvac in stored.hvac {
            emit("hvac type=\(hvac.type.rawValue) position=\(SelfTestText.describe(hvac.transform.position)) "
                + "normal=\(hvac.surfaceNormal.map { SelfTestText.describe($0.simd) } ?? "none") pattern=\(hvac.dischargePattern.rawValue) "
                + "\(describe(hvac.provenance)) marker=\(markerCheck(markers[hvac.id], expected: hvac.transform.simdMatrix))")
        }
        for measurement in stored.measurements {
            let midpoint = (measurement.pointA.simd + measurement.pointB.simd) / 2
            var expected = matrix_identity_float4x4
            expected.columns.3 = SIMD4<Float>(midpoint, 1)
            emit("measurement distance=\(String(format: "%.3f", measurement.distanceMeters)) a=\(SelfTestText.describe(measurement.pointA.simd)) "
                + "b=\(SelfTestText.describe(measurement.pointB.simd)) \(describe(measurement.provenance)) "
                + "marker=\(markerCheck(markers[measurement.id], expected: expected))")
        }
        if stored.samplers.count >= 2 {
            let between = simd_distance(stored.samplers[0].transform.position, stored.samplers[1].transform.position)
            emit("samplerToSamplerDistance=\(String(format: "%.3f", between))")
        }
        for photo in stored.photos {
            let url = await store.fileURL(relativePath: photo.relativePath, projectID: projectID, roomID: roomID)
            let bytes = url.flatMap { try? Data(contentsOf: $0).count } ?? -1
            let pixels = url.flatMap(Self.pixelSize(of:)) ?? "unknown"
            emit("photo path=\(photo.relativePath) bytes=\(bytes) pixels=\(pixels) interfaceOrientation=\(model.interfaceOrientation.rawValue) "
                + "category=\(photo.category.rawValue) cameraPose=\(photo.cameraTransform != nil)")
        }
    }

    /// Taps at each marker's projected screen point through the handler the tap gesture uses.
    private func reportTapSelection(model: AnnotateModel) async {
        let markers = model.debugHooks.markerWorldTransforms()
        for (id, transform) in markers {
            let position = SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
            guard let point = model.debugHooks.screenPoint(position) else {
                emit("tap id=\(id.uuidString) notOnScreen")
                continue
            }
            model.select(annotationID: nil)
            model.debugHooks.tap(point)
            emit("tap id=\(id.uuidString) screen=\(Int(point.x)),\(Int(point.y)) selected=\(model.selectedID?.uuidString ?? "none") match=\(model.selectedID == id)")
        }
        model.select(annotationID: nil)
    }

    /// One Rotate and one Move on the vent, through the selection panel's actions.
    private func reportRotateAndMove(model: AnnotateModel) async throws {
        guard let vent = model.annotations.hvac.first else {
            emit("rotateMove skipped reason=noVent")
            return
        }
        model.select(annotationID: vent.id)
        emit("rotate before transform=\(vent.transform.matrix) normal=\(vent.surfaceNormal.map { SelfTestText.describe($0.simd) } ?? "none") canRotate=\(model.canRotateSelection)")
        await model.rotate(steps: 1)
        if let rotated = model.annotations.hvac.first(where: { $0.id == vent.id }) {
            emit("rotate after transform=\(rotated.transform.matrix) normal=\(rotated.surfaceNormal.map { SelfTestText.describe($0.simd) } ?? "none")")
        }
        model.select(annotationID: vent.id)
        model.beginMove()
        model.place(normalizedImagePoint: Self.centerImagePoint)
        try await Task.sleep(for: .seconds(1))
        if let moved = model.annotations.hvac.first(where: { $0.id == vent.id }) {
            emit("move after transform=\(moved.transform.matrix) normal=\(moved.surfaceNormal.map { SelfTestText.describe($0.simd) } ?? "none") "
                + "placement=\(moved.provenance.placementMethod.rawValue) message=\"\(SelfTestText.oneLine(model.message ?? "none"))\"")
        }
    }

    /// Screen distance, in points, between a stored position projected back and the point that was aimed at.
    private func reprojection(_ position: SIMD3<Float>, aimed: CGPoint?, model: AnnotateModel) -> String {
        guard let aimed, let target = model.debugHooks.screenPointForImagePoint(aimed), let projected = model.debugHooks.screenPoint(position) else {
            return "unknown"
        }
        return String(format: "%.1fpt", hypot(projected.x - target.x, projected.y - target.y))
    }

    /// Distance from a stored position to the nearest wall, door, window, opening, or floor of the room model.
    private func nearestSurface(_ point: SIMD3<Float>, geometry: RoomGeometry?) -> String {
        guard let geometry, !geometry.surfaces.isEmpty else { return "noModel" }
        var best: (Float, SurfaceKind)?
        for surface in geometry.surfaces {
            let local4 = surface.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
            let halfWidth = surface.dimensions.x / 2, halfHeight = surface.dimensions.y / 2
            let clamped = SIMD3<Float>(min(max(local4.x, -halfWidth), halfWidth), min(max(local4.y, -halfHeight), halfHeight), 0)
            let distance = simd_distance(SIMD3<Float>(local4.x, local4.y, local4.z), clamped)
            if best == nil || distance < (best?.0 ?? .infinity) { best = (distance, surface.kind) }
        }
        guard let best else { return "none" }
        return String(format: "%.3fm(%@)", best.0, best.1.rawValue)
    }

    private static func pixelSize(of url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width)x\(height)"
    }

    private func describe(_ provenance: AnnotationProvenance) -> String {
        "placement=\(provenance.placementMethod.rawValue) classification=\(provenance.classificationMethod.rawValue) "
            + "detection=\(provenance.detectionMethod.rawValue) estimated=\(provenance.estimated) tracking=\(provenance.trackingQualityAtPlacement.rawValue)"
    }

    /// "exact" when the marker root's world transform equals the stored one to 0.1 mm.
    private func markerCheck(_ marker: simd_float4x4?, expected: simd_float4x4) -> String {
        guard let marker else { return "missing" }
        var largest: Float = 0
        for column in 0..<4 {
            largest = max(largest, simd_reduce_max(simd_abs(marker[column] - expected[column])))
        }
        return largest < 1e-4 ? "exact" : "off maxElementDifference=\(largest)"
    }
}
#endif
