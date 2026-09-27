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
    /// reason. With `-selfTestKeepOrigin` on an iPad that nobody moves, only indirect evidence is
    /// left: tracking never restarted, and the probe anchor is still in its place.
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

    /// The check that matters most: do positions found by raycasting line up with the room that
    /// RoomPlan reported? Points on a grid across the camera image are raycast, and each hit is
    /// compared with the nearest wall, floor, door, or window of the saved geometry. Hits on
    /// furniture or clutter are far from every surface, so not all hits can agree, but when the
    /// two coordinate frames are the same a good share of the hits lies within a few centimeters.
    ///
    /// This works on an iPad that nobody moves. It is done with hits taken during the capture
    /// and again after the switch to the annotation configuration.
    func reportFrameAgreement(of scan: FinishedScan) async {
        let geometry = try? await store.loadGeometry(projectID: scan.projectID, roomID: scan.model.roomID)
        guard let surfaces = geometry?.surfaces, !surfaces.isEmpty else {
            emit("frameAgreement skipped reason=noSurfacesInScan")
            return
        }
        try? await Task.sleep(for: .seconds(1))
        let agreementDuring = Self.agreement(of: scan.endState.hitsDuringCapture, with: surfaces)
        let agreementAfter = Self.agreement(of: raycastGrid(), with: surfaces)
        emit("frameAgreement when=duringCapture \(agreementDuring)")
        emit("frameAgreement when=afterSwitch \(agreementAfter)")
    }

    /// Hits of raycasts through a 7 by 7 grid of points across the camera image.
    func raycastGrid() -> [SIMD3<Float>] {
        var hits: [SIMD3<Float>] = []
        for row in 1...7 {
            for column in 1...7 {
                let point = CGPoint(x: Double(column) / 8, y: Double(row) / 8)
                if case .success(let hit) = environment.raycaster.raycast(normalizedImagePoint: point) {
                    hits.append(hit.position)
                }
            }
        }
        return hits
    }

    private static func agreement(of hits: [SIMD3<Float>], with surfaces: [RoomSurface]) -> String {
        let distances = hits.compactMap { hit in
            surfaces.map { distance(from: hit, to: $0) }.min()
        }.sorted()
        guard !distances.isEmpty else { return "hits=0" }
        let near = distances.filter { $0 < 0.10 }.count
        // Hits close to the iPad are mostly on furniture and clutter. Hits farther away are
        // mostly on walls and the floor, which is what RoomPlan reports.
        let farHits = hits.filter { simd_length($0) > 1.5 }
        let farNear = farHits.filter { hit in surfaces.contains { distance(from: hit, to: $0) < 0.10 } }.count
        return "hits=\(distances.count) within10cm=\(near) "
            + "hitsBeyond1.5m=\(farHits.count) ofThoseWithin10cm=\(farNear) "
            + "nearestMeters=\(SelfTestText.describe(distances.first)) "
            + "medianMeters=\(SelfTestText.describe(distances[distances.count / 2])) "
            + "farthestMeters=\(SelfTestText.describe(distances.last))"
    }

    /// Distance from a world point to the rectangle of a surface (local XY plane, centered).
    private static func distance(from point: SIMD3<Float>, to surface: RoomSurface) -> Float {
        let local = surface.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let outsideX = max(abs(local.x) - surface.dimensions.x / 2, 0)
        let outsideY = max(abs(local.y) - surface.dimensions.y / 2, 0)
        return simd_length(SIMD3<Float>(outsideX, outsideY, local.z))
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
