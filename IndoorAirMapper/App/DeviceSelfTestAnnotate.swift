#if DEBUG
// Debug builds only. The `annotate` mode of the device self test: live AR annotation driven
// through the same AnnotateModel that the annotation screen's buttons drive, with the real
// AnnotateView on screen.

import CoreGraphics
import Foundation
import IndoorAirMapperCore
import simd

extension DeviceSelfTest {
    /// A second image point for the second sampler, away from the center.
    static let secondSamplerImagePoint = CGPoint(x: 0.35, y: 0.40)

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

        try await placeSampler("SELFTEST-001", at: nil, model: model)
        try await placeSampler("SELFTEST-002", at: Self.secondSamplerImagePoint, model: model)
        try await placeSupplyVent(model: model)
        try await measureBetweenSamplers(model: model)
        try await takePhoto(model: model)

        try await Task.sleep(for: .seconds(1))
        await reportAnnotations(model: model, projectID: project.id, roomID: roomID)
        model.close()
        annotation = nil
    }

    private func placeSampler(_ samplerID: String, at point: CGPoint?, model: AnnotateModel) async throws {
        model.choose(.sampler)
        try await placeWithRetries(at: point, model: model) { model.sheet == .samplerForm }
        model.pendingSampler?.values.samplerID = samplerID
        let saved = await model.saveSampler()
        if saved { model.sheet = nil }
        emit("samplerSaved id=\(samplerID) saved=\(saved) message=\"\(SelfTestText.oneLine(model.message ?? "none"))\"")
        try await Task.sleep(for: .milliseconds(800))
    }

    private func placeSupplyVent(model: AnnotateModel) async throws {
        model.chooseHVACType(.supply)
        try await placeWithRetries(at: nil, model: model) { model.sheet == .hvacForm }
        let normal = model.pendingHVAC?.placement.surfaceNormal
        emit("ventPlaced normalMeasured=\(normal != nil) normal=\(normal.map(SelfTestText.describe) ?? "none")")
        model.pendingHVAC?.dischargePattern = .downward
        let saved = await model.saveHVAC()
        if saved { model.sheet = nil }
        emit("ventSaved saved=\(saved)")
        try await Task.sleep(for: .milliseconds(800))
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

    private func takePhoto(model: AnnotateModel) async throws {
        model.choose(.photo)
        guard await wait(upTo: 10, until: { model.sheet == .photoForm }) else {
            throw SelfTestFailure("photo form did not appear, message=\(SelfTestText.oneLine(model.message ?? "none"))")
        }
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

    private func reportAnnotations(model: AnnotateModel, projectID: UUID, roomID: UUID) async {
        guard let stored = try? await store.loadAnnotations(projectID: projectID, roomID: roomID) else {
            emit("readBack failed")
            return
        }
        let markers = model.markerWorldTransforms()
        emit("readBack samplers=\(stored.samplers.count) hvac=\(stored.hvac.count) measurements=\(stored.measurements.count) photos=\(stored.photos.count)")
        for sampler in stored.samplers {
            emit("sampler id=\(sampler.samplerID) position=\(SelfTestText.describe(sampler.transform.position)) "
                + "normal=\(sampler.surfaceNormal.map { SelfTestText.describe($0.simd) } ?? "none") "
                + "\(describe(sampler.provenance)) marker=\(markerCheck(markers[sampler.id], expected: sampler.transform.simdMatrix))")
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
            emit("photo path=\(photo.relativePath) bytes=\(bytes) category=\(photo.category.rawValue) cameraPose=\(photo.cameraTransform != nil)")
        }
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
