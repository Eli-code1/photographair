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
        // The origin counts as preserved only when the marker is on it, give or take its own
        // jitter. A larger offset that was left uncorrected is an origin that moved.
        let markerOffset = Self.markerDeviation(in: session)
        let markerOnOrigin = markerOffset?.isWithinStableTolerance ?? false
        emit("markerAfterScan positionMillimeters=\(markerOffset.map { String(format: "%.2f", $0.positionMeters * 1000) } ?? "none") "
            + "yawDegrees=\(markerOffset.map { String(format: "%.4f", $0.yawDegrees) } ?? "none") onOrigin=\(markerOnOrigin)")
        let preserved = frameState == .held && trackingContinued && markerOnOrigin && motionProof != "failed"
            && (motionProof == "passed" || probeKept)
        emit("sessionStillRunningAfterScan=\(stillRunning) worldOriginPreserved=\(preserved) "
            + "proofStrength=\(motionProof == "passed" ? "direct" : "indirect")")
        await reportMarkerReadings(session: session)
    }

    /// Compares the verdict the app stored for the scan with the self test's own measurement.
    ///
    /// The app's verdict comes from `ScanAlignmentCheck` with the samples it took during the
    /// capture and right after it. The self test evaluates the samples of the capture and fresh
    /// samples separately, and it measures the rotation: the samples are turned about the
    /// vertical axis in steps of one degree, and the angle at which most of them lie on scanned
    /// walls is reported. About 0 degrees means the room model lines up.
    func reportAlignment(of scan: FinishedScan, completion: ScanFlowModel.ScanCompletion) async {
        let manager = environment.arSessionManager
        if let document = completion.alignment {
            emit("scanAlignment appVerdict=\(document.result.verdict.rawValue) "
                + "agreeing=\(document.result.agreeingCount)/\(document.result.sampleCount) "
                + "ignoredSamples=\(document.result.ignoredSampleCount) "
                + "medianMeters=\(SelfTestText.describe(document.result.medianDistanceMeters.map { Float($0) })) "
                + "notChecked=\(document.notChecked?.rawValue ?? "no") "
                + "placementLocked=\(completion.placementBlockMessage != nil) placementAllowed=\(manager.isPlacementAllowed)")
            for line in ScanAlignmentDirectionLines.lines(of: document.result, judgedBy: .ofToday) {
                emit("scanAlignment direction \(line)")
            }
        } else {
            emit("scanAlignment appVerdict=notSaved placementLocked=\(completion.placementBlockMessage != nil) "
                + "placementAllowed=\(manager.isPlacementAllowed)")
        }

        if let used = scan.model.lastSamplesAfterSwitch {
            emit("scanAlignment appSamples duringCapture=\(scan.endState.samplesDuringCapture.count) "
                + "afterSwitchFromDepth=\(used.samples.count) afterSwitchStatus=\(used.status.rawValue) "
                + "sources=\"\(completion.alignment?.result.sourceDescription ?? "none")\"")
        }

        let loaded = try? await store.loadGeometry(projectID: scan.projectID, roomID: scan.model.roomID)
        if let geometry = loaded {
            reportCaptureBatches(of: scan, geometry: geometry)
            let fresh = gate.liveSamples()
            let samples = [
                ("duringCapture", scan.endState.samplesDuringCapture),
                ("afterSwitchFromDepth", fresh.samples),
            ]
            for (name, taken) in samples {
                emit("sampleNormals when=\(name) \(Self.normalHistogram(of: taken))")
                let result = ScanAlignmentCheck.evaluate(samples: taken, geometry: geometry)
                let rotation = Self.bestRotation(of: taken, onto: geometry)
                emit("scanAlignment selfTest when=\(name) verdict=\(result.verdict.rawValue) "
                    + "agreeing=\(result.agreeingCount)/\(result.sampleCount) ignoredSamples=\(result.ignoredSampleCount) "
                    + "medianMeters=\(SelfTestText.describe(result.medianDistanceMeters.map { Float($0) })) "
                    + "measuredRotationDegrees=\(rotation.degrees) agreeingAtThatRotation=\(rotation.agreeing)")
            }
        }

        if completion.placementBlockMessage != nil, completion.alignment != nil {
            // What "Continue Anyway" and "Continue" do.
            let unlocked = await scan.model.recordChoiceToContinue()
            let stored = await gate.storedDocument(projectID: scan.projectID, roomID: scan.model.roomID)
            emit("choiceToContinue unlocked=\(unlocked) storedUserOverride=\(stored.map { String($0.userOverride) } ?? "unreadable") "
                + "storedAcknowledgedUnchecked=\(stored.map { String($0.acknowledgedUnchecked) } ?? "unreadable") "
                + "placementAllowed=\(manager.isPlacementAllowed)")
        }
    }

    /// The samples of the capture, group by group in the order they were taken. Shows whether
    /// samples from the first seconds of a capture agree with the room model as well as later ones.
    private func reportCaptureBatches(of scan: FinishedScan, geometry: RoomGeometry) {
        var start = 0
        for batch in scan.endState.sampleBatches {
            let end = min(batch.countAfter, scan.endState.samplesDuringCapture.count)
            guard end > start else { continue }
            let samples = Array(scan.endState.samplesDuringCapture[start..<end])
            start = end
            let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)
            let vertical = samples.filter { $0.isOnVerticalSurface == true }
            let nearest = vertical.map { simd_length($0.position) }.min()
            let farthest = vertical.map { simd_length($0.position) }.max()
            emit("captureBatch atSeconds=\(String(format: "%.1f", batch.seconds)) samples=\(samples.count) "
                + "vertical=\(result.sampleCount) agreeing=\(result.agreeingCount) "
                + "medianMeters=\(SelfTestText.describe(result.medianDistanceMeters.map { Float($0) })) "
                + "nearestFromOrigin=\(SelfTestText.describe(nearest)) farthestFromOrigin=\(SelfTestText.describe(farthest))")
        }
    }

    /// How the normals of the samples are spread between horizontal (a wall, 0.0) and vertical
    /// (a floor or ceiling, 1.0), in 10 bins of abs(normal.y). Samples in the first 5 bins
    /// count as lying on a vertical surface (within 30 degrees of horizontal is up to 0.5).
    private static func normalHistogram(of samples: [ScanAlignmentSample]) -> String {
        var bins = Array(repeating: 0, count: 10)
        var withoutNormal = 0
        for sample in samples {
            guard let normal = sample.normal, simd_length(normal) > 0, simd_length(normal).isFinite else {
                withoutNormal += 1
                continue
            }
            let steepness = abs(normal.y / simd_length(normal))
            bins[min(Int(steepness * 10), 9)] += 1
        }
        let onVertical = samples.filter { $0.isOnVerticalSurface == true }.count
        return "samples=\(samples.count) withoutNormal=\(withoutNormal) countedAsVertical=\(onVertical) "
            + "absNormalYBins0.0to1.0=\(bins.map(String.init).joined(separator: ","))"
    }

    /// Prints what the frame monitor of the app reads from the marker while it restores the
    /// frame, and every reading that made it act. These are the numbers the limits in
    /// `WorldFrameConstants` must be judged by.
    func printMarkerReadingsOfTheMonitor() {
        environment.arSessionManager.onMarkerReading = { [weak self] deviation, state, action in
            guard state == .restoring || action != .none else { return }
            self?.emit("monitorReading state=\(state.rawValue) "
                + "positionMillimeters=\(String(format: "%.2f", deviation.positionMeters * 1000)) "
                + "yawDegrees=\(String(format: "%.4f", deviation.yawDegrees)) "
                + "withinStableTolerance=\(deviation.isWithinStableTolerance) action=\(action)")
        }
    }

    /// The turn about the vertical axis (through the world origin) that puts most samples on scanned walls.
    /// Ties go to the smallest turn, so a scan that lines up reports 0.
    private static func bestRotation(of samples: [ScanAlignmentSample], onto geometry: RoomGeometry) -> (degrees: Int, agreeing: Int) {
        var best = (degrees: 0, agreeing: -1)
        var candidates: [Int] = [0]
        for step in 1...180 {
            candidates.append(step)
            candidates.append(-step)
        }
        for degrees in candidates {
            let rotation = simd_quatf(angle: Float(degrees) * .pi / 180, axis: SIMD3(0, 1, 0))
            let turned = samples.map {
                ScanAlignmentSample(position: rotation.act($0.position), normal: $0.normal.map { rotation.act($0) })
            }
            let agreeing = ScanAlignmentCheck.evaluate(samples: turned, geometry: geometry).agreeingCount
            if agreeing > best.agreeing {
                best = (degrees, agreeing)
            }
        }
        return best
    }

    /// Prints where the frame marker is, reading after reading. The numbers are the noise of
    /// the marker while the frame is held: position in millimeters and turn about the vertical
    /// axis in degrees. They are what the limits in `WorldFrameConstants` must be judged by.
    /// Returns the largest values seen, nil when the marker could not be read at all.
    @discardableResult
    func reportMarkerReadings(session: ARSession, count: Int = 40) async -> WorldFrameDeviation? {
        var largest: WorldFrameDeviation?
        var lastTimestamp: TimeInterval = 0
        var readings = 0
        let deadline = Date().addingTimeInterval(15)
        while readings < count, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            guard let frame = session.currentFrame, frame.timestamp > lastTimestamp else { continue }
            lastTimestamp = frame.timestamp
            let tracking = SelfTestText.describe(frame.camera.trackingState)
            guard let marker = frame.anchors.first(where: { $0.name == ARSessionManager.markerName }),
                  let deviation = WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: marker.transform) else {
                emit("markerReading n=\(readings) marker=missing tracking=\(tracking)")
                readings += 1
                continue
            }
            readings += 1
            emit("markerReading n=\(readings) positionMillimeters=\(String(format: "%.2f", deviation.positionMeters * 1000)) "
                + "yawDegrees=\(String(format: "%.4f", deviation.yawDegrees)) tracking=\(tracking) "
                + "frameState=\(environment.arSessionManager.worldFrameState.rawValue)")
            largest = WorldFrameDeviation(
                positionMeters: max(largest?.positionMeters ?? 0, deviation.positionMeters),
                yawDegrees: max(largest?.yawDegrees ?? 0, deviation.yawDegrees)
            )
        }
        if let largest {
            emit("markerNoise readings=\(readings) largestPositionMillimeters=\(String(format: "%.2f", largest.positionMeters * 1000)) "
                + "largestYawDegrees=\(String(format: "%.4f", largest.yawDegrees)) "
                + "withinStableTolerance=\(largest.isWithinStableTolerance) aboveHeldTrigger=\(largest.isAboveHeldTrigger)")
        } else {
            emit("markerNoise readings=0")
        }
        return largest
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

    static func markerDeviation(in session: ARSession) -> WorldFrameDeviation? {
        guard let frame = session.currentFrame,
              let marker = frame.anchors.first(where: { $0.name == ARSessionManager.markerName }) else {
            return nil
        }
        return WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: marker.transform)
    }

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
