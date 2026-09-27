#if DEBUG
// Debug builds only. The checks of DeviceSelfTest that look at the coordinate frame of the session.

import ARKit
import IndoorAirMapperCore

extension DeviceSelfTest {
    /// Checks that the annotation configuration continued the coordinate frame of the scan.
    ///
    /// The direct proof (`motionProof`) needs the camera to be away from the world origin: then a
    /// kept frame still reports the camera at that place, and a frame that was set up again
    /// reports it back on the origin. The self test moves the origin away from the iPad for this
    /// reason when `-selfTestShiftOrigin` is passed. Without it, on an iPad that nobody moves,
    /// only indirect evidence is left: tracking never restarted, and the probe anchor is still in its place.
    func reportSessionAfterScan(session: ARSession, endState: ScanEndState) async {
        let lastTimestampBefore = endState.sample?.timestamp ?? 0
        let stillRunning = await wait(upTo: 5) {
            (FrameSample.read(from: session, probeID: nil)?.timestamp ?? 0) > lastTimestampBefore
        }
        let states = await trackingStates(of: session, forSeconds: 2)
        guard let after = FrameSample.read(from: session, probeID: endState.probeID) else {
            emit("sessionStillRunningAfterScan=false worldOriginPreserved=false reason=noFrameAfterScan")
            return
        }
        emit("afterScan \(after.summary)")
        emit("annotationConfiguration \(SelfTestText.describe(session.configuration))")

        let trackingContinued = !states.contains { SelfTestText.restartStates.contains($0) }
        let identifierUnchanged = session.identifier == endState.sessionIdentifier
        let probeShift = Self.probeShift(from: endState.sample, to: after)
        let probeKept = (probeShift ?? .infinity) < 0.05
        let motionProof = Self.motionProof(before: endState.sample, after: after, farthest: endState.farthestCameraDistance)
        emit("originEvidence trackingStatesAfterSwitch=\(states.sorted().joined(separator: "+")) "
            + "trackingContinued=\(trackingContinued) sessionIdentifierUnchanged=\(identifierUnchanged) "
            + "probeAnchorKept=\(probeKept) probeShiftRelativeToCameraMeters=\(SelfTestText.describe(probeShift)) "
            + "cameraBefore=\(endState.sample.map { SelfTestText.describe($0.cameraPosition) } ?? "none") "
            + "cameraAfter=\(SelfTestText.describe(after.cameraPosition)) motionProof=\(motionProof)")
        let frameState = environment.arSessionManager.worldFrameState
        emit("worldFrameState=\(frameState) placementAllowed=\(environment.arSessionManager.isPlacementAllowed)")
        let preserved = frameState == .held && trackingContinued && motionProof != "failed"
            && (motionProof == "passed" || probeKept)
        emit("sessionStillRunningAfterScan=\(stillRunning) worldOriginPreserved=\(preserved) "
            + "proofStrength=\(motionProof == "passed" ? "direct" : "indirect")")
    }

    /// Compares the verdict the app stored for the scan with the self test's own measurement.
    ///
    /// The app's verdict comes from `ScanAlignmentCheck` with hits taken right after the scan.
    /// The self test repeats the check with hits taken DURING the capture and with fresh hits,
    /// and it measures the rotation: the hits are turned about the vertical axis in steps of one
    /// degree, and the angle at which most hits lie on scanned surfaces is reported. About 0
    /// degrees means the room model lines up. Works on an iPad that nobody moves.
    func reportAlignment(of scan: FinishedScan, completion: ScanFlowModel.ScanCompletion) async {
        let appVerdict = completion.alignment.map {
            "\($0.verdict.rawValue) agreeing=\($0.agreeingCount)/\($0.sampleCount) "
                + "medianMeters=\(SelfTestText.describe($0.medianDistanceMeters.map { Float($0) }))"
        } ?? "notChecked"
        emit("scanAlignment appVerdict=\(appVerdict) placementAllowed=\(environment.arSessionManager.isPlacementAllowed)")
        if completion.blocksPlacement {
            // What the "Continue Anyway" button does.
            await scan.model.continueAnyway()
            let url = await store.artifactURL(.scanAlignment, projectID: scan.projectID, roomID: scan.model.roomID)
            let stored = url.flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: $0) }
            emit("continueAnyway storedUserOverride=\(stored.map { String($0.userOverride) } ?? "unreadable") "
                + "placementAllowed=\(environment.arSessionManager.isPlacementAllowed)")
        }

        let loaded = try? await store.loadGeometry(projectID: scan.projectID, roomID: scan.model.roomID)
        guard let geometry = loaded, !geometry.surfaces.isEmpty else {
            emit("scanAlignment selfTest skipped reason=noSurfacesInScan")
            return
        }
        let samples = [
            ("duringCapture", scan.endState.hitsDuringCapture),
            ("afterSwitch", ScanFlowModel.sampleHits(using: environment.raycaster)),
        ]
        for (name, hits) in samples {
            let result = ScanAlignmentCheck.evaluate(hits: hits, geometry: geometry)
            let rotation = Self.bestRotation(of: hits, onto: geometry)
            emit("scanAlignment selfTest when=\(name) verdict=\(result.verdict.rawValue) "
                + "agreeing=\(result.agreeingCount)/\(result.sampleCount) "
                + "medianMeters=\(SelfTestText.describe(result.medianDistanceMeters.map { Float($0) })) "
                + "measuredRotationDegrees=\(rotation.degrees) agreeingAtThatRotation=\(rotation.agreeing)")
        }
    }

    /// The turn about the vertical axis (through the world origin) that puts most hits on scanned surfaces.
    /// Ties go to the smallest turn, so a scan that lines up reports 0.
    private static func bestRotation(of hits: [SIMD3<Float>], onto geometry: RoomGeometry) -> (degrees: Int, agreeing: Int) {
        var best = (degrees: 0, agreeing: -1)
        var candidates: [Int] = [0]
        for step in 1...180 {
            candidates.append(step)
            candidates.append(-step)
        }
        for degrees in candidates {
            let rotation = simd_quatf(angle: Float(degrees) * .pi / 180, axis: SIMD3(0, 1, 0))
            let agreeing = ScanAlignmentCheck.evaluate(hits: hits.map { rotation.act($0) }, geometry: geometry).agreeingCount
            if agreeing > best.agreeing {
                best = (degrees, agreeing)
            }
        }
        return best
    }

    /// Scene reconstruction needs a few seconds before the first mesh anchors appear.
    func reportMeshAfterScan(session: ARSession) async {
        let start = Date()
        let found = await wait(upTo: 15) {
            !(FrameSample.read(from: session, probeID: nil)?.meshAnchorIDs.isEmpty ?? true)
        }
        // One polling interval later, so the value the session manager publishes has caught up.
        try? await Task.sleep(for: .milliseconds(700))
        let sample = FrameSample.read(from: session, probeID: nil)
        emit("annotationMesh found=\(found) meshAnchors=\(sample?.meshAnchorIDs.count ?? 0) "
            + "anchors=\(sample?.anchorCount ?? 0) afterSeconds=\(String(format: "%.1f", Date().timeIntervalSince(start))) "
            + "polledMeshAnchors=\(environment.arSessionManager.meshAnchorCount)")
    }

    /// Three deliberate configuration changes, run last, that show what the checks report in
    /// known situations. They explain why `ARSessionManager` continues the running configuration:
    ///
    /// - `continuedWithoutRestore`: the configuration the app uses, but without putting the
    ///   world frame back afterwards. Tracking goes on and anchors stay in place, the origin moves.
    /// - `newConfiguration`: a newly created ARWorldTrackingConfiguration, no reset options.
    ///   Tracking starts again.
    /// - `reset`: reset options. The app itself never does this.
    ///
    /// Before each change the world origin is moved one meter away from the iPad and a probe
    /// anchor is added. Without that, nothing could be seen on an iPad that nobody moves.
    func reportControls(session: ARSession) async {
        await reportControl(named: "continuedWithoutRestore", session: session, options: []) {
            ARSessionManager.annotationConfiguration(continuing: session.configuration)
        }
        await reportControl(named: "newConfiguration", session: session, options: []) {
            let configuration = ARWorldTrackingConfiguration()
            configuration.sceneReconstruction = .meshWithClassification
            configuration.planeDetection = [.horizontal, .vertical]
            return configuration
        }
        await reportControl(named: "reset", session: session, options: [.resetTracking, .removeExistingAnchors]) {
            ARSessionManager.annotationConfiguration(continuing: session.configuration)
        }
    }

    private func reportControl(
        named name: String,
        session: ARSession,
        options: ARSession.RunOptions,
        configuration makeConfiguration: () -> ARConfiguration
    ) async {
        guard await wait(upTo: 10, until: { FrameSample.read(from: session, probeID: nil)?.tracking == .normal }) else {
            emit("control name=\(name) skipped reason=trackingNotNormal")
            return
        }
        var shift = matrix_identity_float4x4
        shift.columns.3 = SIMD4<Float>(1, 0, 0, 1)
        session.setWorldOrigin(relativeTransform: shift)
        try? await Task.sleep(for: .milliseconds(500))
        let probe = ARAnchor(name: "selftest-control-\(name)", transform: Self.probeTransform)
        session.add(anchor: probe)
        try? await Task.sleep(for: .milliseconds(500))
        let before = FrameSample.read(from: session, probeID: probe.identifier)
        let identifierBefore = session.identifier

        session.run(makeConfiguration(), options: options)
        let states = await trackingStates(of: session, forSeconds: 2)
        let after = FrameSample.read(from: session, probeID: probe.identifier)
        let probeShift = after.flatMap { Self.probeShift(from: before, to: $0) }
        emit("control name=\(name) configuration=\(session.configuration.map { String(describing: type(of: $0)) } ?? "none") "
            + "trackingStates=\(states.sorted().joined(separator: "+")) "
            + "sessionIdentifierUnchanged=\(session.identifier == identifierBefore) "
            + "probePresent=\(after?.probeInCamera != nil) "
            + "probeShiftRelativeToCameraMeters=\(SelfTestText.describe(probeShift)) "
            + "cameraBefore=\(before.map { SelfTestText.describe($0.cameraPosition) } ?? "none") "
            + "cameraAfter=\(after.map { SelfTestText.describe($0.cameraPosition) } ?? "none")")
    }

    // MARK: - Evidence

    /// How far the probe anchor moved as seen from the camera. On an iPad that is not being moved
    /// this is zero when the anchor kept its place in the real room.
    private static func probeShift(from before: FrameSample?, to after: FrameSample) -> Float? {
        guard let first = before?.probeInCamera, let second = after.probeInCamera else { return nil }
        return simd_distance(first, second)
    }

    /// "passed": the iPad was away from its starting point and the camera is still reported there.
    /// "failed": the iPad was away from its starting point and the camera is reported back at the origin.
    /// "inconclusive": the iPad stayed at its starting point, so both cases look the same.
    private static func motionProof(before: FrameSample?, after: FrameSample, farthest: Float) -> String {
        guard let before, simd_length(before.cameraPosition) > 0.3 else {
            return farthest > 0.3 ? "inconclusive(iPadReturnedToStart)" : "inconclusive(iPadNeverMoved)"
        }
        let distanceToPrevious = simd_distance(after.cameraPosition, before.cameraPosition)
        let distanceToOrigin = simd_length(after.cameraPosition)
        return distanceToPrevious < distanceToOrigin ? "passed" : "failed"
    }

    func trackingStates(of session: ARSession, forSeconds seconds: Double) async -> Set<String> {
        var states = Set<String>()
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let frame = session.currentFrame {
                states.insert(SelfTestText.describe(frame.camera.trackingState))
            }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return states
    }
}
#endif
