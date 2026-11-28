import CoreGraphics
import Foundation
import IndoorAirMapperCore

/// Decides, records, and enforces whether annotations may be placed in a scanned room
/// (`ScanRules.placementBlockMessage`). Used by the scan flow, and by every screen that lets
/// the user place something in a room that was scanned earlier in this session.
@MainActor
struct ScanAlignmentGate {
    let store: any ProjectStoring
    let sessionManager: ARSessionManager
    let sampler: any ScanSampling

    /// What the depth sensor measures in the current camera frame: positions on the surfaces
    /// that the camera sees right now. The only source of samples for the checks.
    func liveSamples() -> DepthSampleBatch {
        sampler.depthSamples()
    }

    /// The document as it is stored, nil when there is none or it cannot be read.
    func storedDocument(projectID: UUID, roomID: UUID) async -> ScanAlignmentDocument? {
        guard let url = await store.artifactURL(.scanAlignment, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url),
              let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data),
              document.roomID == roomID else {
            return nil
        }
        return document
    }

    func save(_ document: ScanAlignmentDocument, projectID: UUID) async throws {
        let data = try JSONCoding.encoder().encode(document)
        try await store.saveArtifact(data, kind: .scanAlignment, projectID: projectID, roomID: document.roomID)
    }

    /// Saves the document and locks or unlocks placing accordingly. If the document cannot be
    /// saved the room has no result of the check, and placing stays locked.
    @discardableResult
    func record(_ document: ScanAlignmentDocument, projectID: UUID) async -> ScanAlignmentDocument? {
        do {
            try await save(document, projectID: projectID)
            sessionManager.setPlacementBlock(message: ScanRules.placementBlockMessage(for: document))
            return document
        } catch {
            AppLog.scan.error("scan-alignment.json could not be saved: \(String(describing: error), privacy: .public)")
            sessionManager.setPlacementBlock(message: ScanRules.placementBlockMessage(for: nil))
            return nil
        }
    }

    /// Records "Continue Anyway" (suspect) or "Continue" (not checked). `blockMessage` is nil
    /// when placing is unlocked, and the text for the user when it stays locked. A choice that
    /// could not be saved does not unlock anything.
    func recordChoice(
        for document: ScanAlignmentDocument,
        projectID: UUID
    ) async -> (document: ScanAlignmentDocument, blockMessage: String?) {
        var chosen = document
        switch document.result.verdict {
        case .suspect:
            chosen.userOverride = true
        case .insufficientData:
            chosen.acknowledgedUnchecked = true
        case .aligned:
            break
        }
        var wasSaved = true
        do {
            try await save(chosen, projectID: projectID)
        } catch {
            wasSaved = false
            AppLog.scan.error("The choice could not be saved: \(String(describing: error), privacy: .public)")
        }
        let message = ScanRules.placementBlockMessage(afterChoosing: chosen, wasSaved: wasSaved)
        sessionManager.setPlacementBlock(message: message)
        return (wasSaved ? chosen : document, message)
    }

    // MARK: - Confirming the position against the real room

    /// One attempt to confirm that the coordinate frame of the session is still the frame of
    /// the scan of this room. Takes samples of the walls and the floor for a few seconds, while
    /// the user looks around, and compares them with the SAVED room model. Returns how the
    /// attempt ended, nil when it did not run (the frame is not unverified, or a check runs).
    ///
    /// Task 80: the samples are taken only while the pose is settled (`PoseSettling`): before
    /// the first sample, and again after a correction of the origin landed during the attempt
    /// (the attempt then starts over as before). The wait is not time of the attempt.
    ///
    /// The result that was stored after the scan is never used here, and the result of this
    /// attempt is not stored: it is about the session, not about the scan.
    ///
    /// Does nothing when the frame is not `unverified`. Show `sessionManager.frameMessage`
    /// while it runs and after it failed.
    @discardableResult
    func verifyFrame(projectID: UUID, roomID: UUID) async -> FrameVerificationOutcome? {
        guard sessionManager.activeRoomID == roomID, sessionManager.worldFrameState == .unverified,
              !sessionManager.isVerifyingFrame else {
            return nil
        }
        let generation = sessionManager.scanGeneration
        func canGoOn() -> Bool {
            sessionManager.activeRoomID == roomID && sessionManager.scanGeneration == generation
                && sessionManager.worldFrameState == .unverified && !Task.isCancelled
        }

        // Task 110, fault 1: a correction nobody confirmed is taken back first. While it is still owed, no check may
        // judge the frame that carries it.
        sessionManager.takeBackOwedCorrectionIfPossible()
        guard !sessionManager.owesACorrectionTakeBack else {
            AppLog.record("ar", "position check not begun: a correction is still to be taken back \(sessionManager.sessionDescription)")
            return .brokenOff
        }

        sessionManager.frameVerificationBegan()
        guard let savedModel = try? await store.loadGeometry(projectID: projectID, roomID: roomID) else {
            // Not the user's failure, so it does not count as an attempt.
            AppLog.scan.error("The position could not be confirmed: the room model could not be read")
            sessionManager.frameVerificationEnded(outcome: .couldNotRun, result: nil)
            return .couldNotRun
        }

        // The question is whether the frame is still the one of the scan, so the check
        // compares with what the scan's own check found. The verdict of the scan is not used.
        let document = await storedDocument(projectID: projectID, roomID: roomID)
        let scan = document?.result
        // Task 118 (the alignment audit's M4): the check and its corrections line up with the frame the stored positions
        // were taken in: the room model moved into the scan's own frame, when the end of the scan measured that the two
        // disagree (`ScanFrameOffset`).
        // Task 133: the same rule the camera screens use (`CameraRoomModel`), so the offset is applied in one place.
        let geometry = CameraRoomModel.inTheScanFrame(savedModel, alignment: document) ?? savedModel
        // Review M2 and S4 of task 118: only a room whose scan frame was measured keeps strong corrections on their own
        // evidence and corrects in every check; a room scanned before keeps build 100's rule.
        let scanFrameIsKnown = document?.scanFrameIsKnown ?? false
        let isComeBackCheck = ComeBackCorrection.isAComeBackCheck(
            cameBackFromTheSavedMap: sessionManager.cameBackFromTheSavedMap(for: roomID), hasPassedAPositionCheck: sessionManager.hasPassedPositionCheck
        )
        AppLog.record("ar", "position check scan frame: \(document?.scanFrameMeasured?.rawValue ?? "notMeasured (scanned before it was measured)"), "
            + (scanFrameIsKnown ? "strong corrections kept on their own evidence in every check"
                : (isComeBackCheck ? "build 100's rule: one correction at the settle, kept only after a view 30 degrees away" : "no correction in this check")))
        if let offset = document?.scanFrameOffset {
            AppLog.record("ar", "position check target: the room model moved into the scan's frame, turn="
                + "\(String(format: "%.2f", offset.turnDegrees)) degrees shift=(\(String(format: "%.3f", offset.shiftXMeters)) "
                + "\(String(format: "%.3f", offset.shiftZMeters))) m")
        }
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        AppLog.record("ar", "position check rule: share at least \(String(format: "%.2f", rule.minimumShare)), median at most \(String(format: "%.2f", rule.largestMedianMeters)) m")
        var attempt = FrameVerificationAttempt(at: ProcessInfo.processInfo.systemUptime, stamp: sessionManager.frameStamp)
        var result = ScanAlignmentCheck.evaluate(samples: [], geometry: geometry, rule: rule)
        // A pose that does not settle in its time is sampled anyway, and not waited for again.
        var waitsToSettle = true
        // Task 108: the check samples while the pose settles and decides only once it has (`PositionCheckSequence
        // .samplesWhileThePoseSettles`), keeping only the samples of the steady run it decides in.
        let settleStarted = ProcessInfo.processInfo.systemUptime
        var saidItSettles = false
        var saidItSettled = false
        // Task 110 and task 118 (the alignment audit's M1 to M3): every check of a visit estimates the offset on every
        // look once the pose has settled, and applies a strong estimate, once per check.
        var lastProposal: ComeBackCorrection.Proposal?
        var saidTheDecision: String?
        var takenBackInThisCheck: (correction: FrameCorrection, evidence: ComeBackCorrection.Evidence?, reason: String)?
        var comeBackCorrection: FrameCorrection?
        // Task 118: the evidence of the come back's correction (strong ones are kept unless the samples disagree), and
        // whether the recorder said a pass of the frame as it was is held back.
        var comeBackEvidence: ComeBackCorrection.Evidence?
        var saidAPassIsHeldBack = false
        var saidWhyNothingIsAsked = false
        while canGoOn() {
            let now = ProcessInfo.processInfo.systemUptime
            if waitsToSettle, !sessionManager.isPoseSettled {
                guard PositionCheckSequence.samplesWhileThePoseSettles else {
                    AppLog.record("ar", "position check waits for the pose to settle \(sessionManager.sessionDescription)")
                    waitsToSettle = await sessionManager.waitForSettledPose()
                    guard canGoOn() else { break }
                    attempt.waitedToSettle(until: ProcessInfo.processInfo.systemUptime)
                    continue
                }
                if now - settleStarted >= PoseSettling.longestWaitSeconds {
                    AppLog.record("ar", "pose did not settle within \(Int(PoseSettling.longestWaitSeconds)) s, the check decides anyway \(sessionManager.sessionDescription)")
                    waitsToSettle = false
                    // Review S4: from now on it samples whatever tracking says, as before task 108, so a last look
                    // with tracking not normal doesn't leave it without a sample for the rest of the attempt.
                    attempt.stopsFollowingTheSteadyRun(at: now)
                } else if !saidItSettles {
                    saidItSettles = true
                    AppLog.record("ar", "position check samples while the pose settles \(sessionManager.sessionDescription)")
                }
            }
            let settled = !waitsToSettle || sessionManager.isPoseSettled
            if settled, saidItSettles, !saidItSettled {
                saidItSettled = true
                AppLog.record("ar", "pose settled: steady for \(String(format: "%.1f", sessionManager.poseSteadySeconds(at: now) ?? 0)) s, waited \(String(format: "%.1f", now - settleStarted)) s, samples=\(attempt.samples.count)")
            }
            let restartsBefore = attempt.restarts
            if waitsToSettle, PositionCheckSequence.samplesWhileThePoseSettles {
                attempt.poseSteady(since: sessionManager.poseSteadyRunBegan, at: now)
            }
            // A change of the frame since the last samples throws them away and starts over.
            attempt.add(liveSamples(), at: now, stamp: sessionManager.frameStamp)
            if attempt.restarts != restartsBefore {
                AppLog.record("ar", "position check starts over, the frame changed during it\(attempt.restartNote) \(sessionManager.sessionDescription)")
            }
            // Task 118: what the samples say about a strong correction (pending, or taken back), off the main thread.
            let vote = await Self.vote(on: attempt, geometry: geometry)
            guard canGoOn() else { break }
            // Second review M2: the frame changed during the wait, so these samples no longer stand: look again.
            guard attempt.samplesStillStand(stampNow: sessionManager.frameStamp) else { continue }
            // Review S1: past its time a strong correction stays only on a vote for it.
            if attempt.strongCorrectionGoesOnPastItsTime(at: now, vote: vote) {
                AppLog.record("ar", ComeBackCorrection.goesOnLine(seconds: attempt.correctionAppliedAt.map { now - $0 } ?? FrameVerificationRules.timeLimitSeconds))
            }
            // After a correction the strict rule of the estimate applies, and only samples
            // from views that the estimate did not have are in `attempt.samples`.
            result = ScanAlignmentCheck.evaluate(samples: attempt.samples, geometry: geometry, rule: attempt.rule(basedOn: rule, scan: scan))
            sessionManager.frameVerificationAsks(for: attempt.request(for: result, at: ProcessInfo.processInfo.systemUptime))
            // Task 110 and 118: the estimate of this look, once the pose has settled (with the samples of its steady run),
            // or once the check has looked for its shortest time when the pose was settled from the start.
            if attempt.estimatesNow(
                isEnabled: sessionManager.correctsComeBacks, scanFrameIsKnown: scanFrameIsKnown, isComeBackCheck: isComeBackCheck,
                poseSettled: settled, sampledWhileSettling: saidItSettles, at: now
            ) {
                // Review m5: the estimate, its evidence and the record line off the main thread (the cost per look is in
                // the report); nothing is applied when the frame changed meanwhile.
                let samples = attempt.samples
                let stampOfTheSamples = attempt.stamp
                let isEnabled = sessionManager.correctsComeBacks
                let correctionsSoFar = attempt.corrections
                let passesWithoutIt = ComeBackCorrection.checkPassesNow(result, secondsOfTheCheck: now - attempt.startedAt)
                let proposal = await Task.detached(priority: .userInitiated) {
                    ComeBackCorrection.propose(
                        samples: samples, geometry: geometry, scan: scan, isEnabled: isEnabled, correctionsSoFar: correctionsSoFar,
                        scanFrameIsKnown: scanFrameIsKnown, passesWithoutIt: passesWithoutIt
                    )
                }.value
                guard canGoOn() else { break }
                guard sessionManager.frameStamp == stampOfTheSamples else {
                    try? await Task.sleep(for: .seconds(FrameVerificationRules.secondsBetweenSamples))
                    continue
                }
                lastProposal = proposal
                // Second review m1: a room scanned before this build marks its one estimate done once it was used.
                if !scanFrameIsKnown { attempt.markEstimatedOnce() }
                // Task 118 follow-up: weak only because an axis rests on one wall, and the room seems more than 3 cm off
                // along it: ask, calmly, to look at the wall on the other side (then the next such wall, m2), and keep
                // sampling for a few seconds each; at most two asks per visit (fourth review m2).
                if scanFrameIsKnown, let wall = attempt.considerTheAsk(
                    wallsToSee: ComeBackCorrection.wallsToSee(proposal, geometry: geometry, camera: attempt.latestViewpoint), asksLeft: max(0, ARSessionManager.asksForTheOtherWallPerVisit - sessionManager.asksForTheOtherWallThisVisit), at: now
                ) {
                    sessionManager.noteTheAskForTheOtherWall()
                    let request = ComeBackCorrection.wayTo(wallFacing: wall, heading: attempt.latestHeading)
                    AppLog.record("ar", "position check asks to look at the wall facing \(Int(wall.rounded()) % 360) (\(request.rawValue)) for up to "
                        + "\(Int(FrameVerificationRules.askForTheOtherWallSeconds)) s: \(proposal.evidence?.text ?? "")")
                    sessionManager.frameVerificationAsks(for: request)
                } else if scanFrameIsKnown, !saidWhyNothingIsAsked,
                          let why = ComeBackCorrection.whyNothingIsAsked(proposal, geometry: geometry, camera: attempt.latestViewpoint) {
                    // Fourth review S2: no wall to ask for (missing, out of reach, or both in view and disagreeing): nothing is
                    // applied and nothing waits; the recorder says why, once per check.
                    saidWhyNothingIsAsked = true
                    AppLog.record("ar", why)
                }
                // Fourth review m3: the line as this look's ask left it (the next ask, or none), with no flicker between.
                sessionManager.frameVerificationAsks(for: attempt.request(for: result, at: now))
                if let applied = applyTheEstimate(proposal, to: &attempt, roomID: roomID, saidTheDecision: &saidTheDecision) {
                    comeBackCorrection = applied.correction
                    comeBackEvidence = applied.evidence
                    try? await Task.sleep(for: .seconds(FrameVerificationRules.secondsBetweenSamples))
                    continue
                }
            }
            // When the samples show the room clearly, only in the wrong place, the frame is
            // put back onto the room model. That is a proposal until the check confirms it.
            if attempt.shouldTryCorrection(for: result, at: now, isEnabled: sessionManager.putsFrameBack, poseSettled: settled),
               let correction = putFrameBack(by: attempt.samples, geometry: geometry, scan: scan) {
                attempt.correctionWasApplied(correction, at: ProcessInfo.processInfo.systemUptime, stamp: sessionManager.frameStamp)
                sessionManager.frameVerificationAsks(for: attempt.request(for: result, at: ProcessInfo.processInfo.systemUptime))
                try? await Task.sleep(for: .seconds(FrameVerificationRules.secondsBetweenSamples))
                continue
            }
            if !saidAPassIsHeldBack, let heldBackBy = attempt.heldBackBy, attempt.holdsBackAPass(vote: vote),
               FrameVerificationRules.step(result: result, elapsedSeconds: now - attempt.startedAt) == .passed {
                saidAPassIsHeldBack = true
                AppLog.record("ar", ComeBackCorrection.heldBackLine(heldBackBy) + (vote.map { " (\($0.text))" } ?? ""))
            }
            guard var outcome = attempt.outcome(of: result, at: now, poseSettled: settled, vote: vote) else {
                try? await Task.sleep(for: .seconds(FrameVerificationRules.secondsBetweenSamples))
                continue
            }
            // Task 110: the come back's correction was not confirmed in its time. Taken back, the same check goes on as
            // the check of the frame as it was, with its full time and no attempt used up.
            if outcome == .correctionTakenBack, let pending = attempt.pendingCorrection, pending == comeBackCorrection {
                comeBackCorrection = nil
                // Task 118: a strong correction is taken back when the samples disagree, or at its time without a vote for it
                // (review S1); one of build 100's rule for its time.
                let disagreed = vote?.verdict == .againstTheCorrection
                let why: String? = attempt.pendingCorrectionIsStrong
                    ? (disagreed ? vote.map(ComeBackCorrection.takenBackLine(becauseOf:))
                        : ComeBackCorrection.takenBackLine(notConfirmedIn: attempt.correctionAppliedAt.map { now - $0 } ?? FrameVerificationRules.timeLimitSeconds, vote: vote))
                    : nil
                takenBackInThisCheck = (pending, comeBackEvidence, attempt.pendingCorrectionIsStrong && disagreed ? "samplesDisagreed" : "notConfirmed")
                if takeComeBackCorrectionBack(&attempt, correction: pending, generation: generation, why: why, evidence: comeBackEvidence) {
                    sessionManager.frameVerificationAsks(for: attempt.request(for: result, at: ProcessInfo.processInfo.systemUptime))
                    try? await Task.sleep(for: .seconds(FrameVerificationRules.secondsBetweenSamples))
                    continue
                }
                // Refused: it is owed (fault 1), and the check ends as one whose correction is still to take back.
                outcome = .correctionStillToTakeBack
            } else {
                if outcome == .couldNotRun {
                    result.reason = .noDepthData
                }
                outcome = takeBackIfNeeded(attempt, endingWith: outcome, generation: generation, comeBack: comeBackCorrection)
            }
            if outcome == .passed, let confirmed = attempt.pendingCorrection {
                if attempt.pendingCorrectionIsStrong, confirmed == comeBackCorrection {
                    AppLog.record("ar", ComeBackCorrection.keptLine(vote: vote))
                }
                sessionManager.frameCorrectionWasConfirmed(confirmed)
            }
            // Task 118 (the flow audit's M2): how the frame is lined up for what is placed from now on.
            if outcome == .passed {
                sessionManager.frameWasLinedUp(Self.frameRecord(
                    kept: attempt.pendingCorrection, keptIsStrong: attempt.pendingCorrectionIsStrong, evidence: comeBackEvidence,
                    takenBack: takenBackInThisCheck, lastProposal: lastProposal
                ))
            }
            Self.log(result, outcome: outcome, seconds: now - attempt.firstStartedAt, framesWithDepth: attempt.framesWithDepth)
            // Second review M2: the pass carries the stamp its samples were taken in, so a frame change after them voids it.
            // Task 129, review 3, minor 2: true only for a pass the session counted (the frame held after it).
            let passCounted = sessionManager.frameVerificationEnded(
                outcome: outcome, result: result, measuredUnder: attempt.stamp, judgedBy: attempt.rule(basedOn: rule, scan: scan)
            )
            // Task 118 (the alignment audit's M1 and m4): what the check measured at its end, "unmeasured" when it couldn't;
            // logged after the check ended, off the main thread, so no wait comes between the samples and the outcome.
            let endSamples = attempt.samples
            // Task 129, review 2: a passed check's estimate also tells the scan's level points whether it found the walls
            // where the scan left them (`PassedChecksSinceTheScan`).
            let sessionManager = sessionManager
            Task.detached(priority: .utility) {
                // Review 3, important 1: with whether the turn was held at 0, which the level points count as unmeasured.
                let saying = FrameCorrectionEstimator.estimateSayingTheTurn(samples: endSamples, geometry: geometry, scan: scan)
                let estimate = saying.estimate
                let line = FrameEstimateLines.checkLine(estimate, samples: endSamples, geometry: geometry)
                // Task 127 (A2, 4a): kept for the recorder's error at the spot; nothing is moved by it.
                let middle = PositionCheckMeasured.samplesMiddle(endSamples)
                await MainActor.run {
                    AppLog.record("ar", line)
                    sessionManager.positionCheckMeasured(estimate, samplesMiddle: middle, roomID: roomID)
                    if passCounted { sessionManager.passedCheckWasMeasured(saying, inScanGeneration: generation) }
                }
            }
            return outcome
        }
        // The session moved on, the app was interrupted again, or the screen of the check was
        // closed. The attempt does not count. A correction that was not confirmed does not stay
        // (when the session refuses the take-back now, it is owed, fault 1). A correction of a frame that a new run of
        // the session has replaced since is gone with it, and is never owed in the new frame (review should-fix 1).
        takeBackIfNeeded(attempt, endingWith: .brokenOff, generation: generation, comeBack: comeBackCorrection)
        sessionManager.frameVerificationEnded(outcome: .brokenOff, result: result, judgedBy: attempt.rule(basedOn: rule, scan: scan))
        return .brokenOff
    }

    /// Only a check that passed keeps a correction. Task 110, fault 2: a take-back the session refused makes the
    /// outcome `correctionStillToTakeBack`, not `correctionTakenBack`.
    @discardableResult
    private func takeBackIfNeeded(
        _ attempt: FrameVerificationAttempt, endingWith outcome: FrameVerificationOutcome, generation: Int, comeBack: FrameCorrection? = nil
    ) -> FrameVerificationOutcome {
        guard attempt.mustUndoCorrection(whenEndingWith: outcome), let correction = attempt.pendingCorrection else { return outcome }
        // Task 118: the recorder says why the come back's correction goes.
        if correction == comeBack {
            AppLog.record("ar", ComeBackCorrection.takenBackLine(endingWith: outcome))
        }
        let wasTakenBack = sessionManager.takeFrameCorrectionBack(correction, madeInGeneration: generation)
        return FrameVerificationOutcome.afterTheTakeBack(of: outcome, wasTakenBack: wasTakenBack)
    }

    /// Task 118: the vote on the attempt's correction, off the main thread (review m5); nil without one.
    private static func vote(on attempt: FrameVerificationAttempt, geometry: RoomGeometry) async -> CorrectionVote? {
        guard let subject = attempt.correctionToVoteOn else { return nil }
        let samples = attempt.samples
        return await Task.detached(priority: .userInitiated) {
            ComeBackCorrection.vote(
                samples: samples, correction: subject.correction, samplesAreInTheCorrectedFrame: subject.samplesAreInTheCorrectedFrame, geometry: geometry
            )
        }.value
    }

    /// Task 118 (the flow audit's M2): the record of how a check that passed left the frame.
    static func frameRecord(
        kept: FrameCorrection?, keptIsStrong: Bool, evidence: ComeBackCorrection.Evidence?,
        takenBack: (correction: FrameCorrection, evidence: ComeBackCorrection.Evidence?, reason: String)?,
        lastProposal: ComeBackCorrection.Proposal?
    ) -> FrameAlignmentRecord {
        if let kept {
            return .correction(kept, kept: true, evidence: evidence, reason: keptIsStrong ? "keptOnItsOwnEvidence" : "confirmedOnANewView")
        }
        if let takenBack {
            return .correction(takenBack.correction, kept: false, evidence: takenBack.evidence, reason: takenBack.reason)
        }
        guard let lastProposal else { return .none(reason: "noEstimate") }
        let reason: String
        switch lastProposal.decision {
        case .none(let why, _):
            reason = why.rawValue
        case .apply:
            reason = ComeBackCorrection.Reason.sessionNotReady.rawValue
        }
        return .none(reason: reason, measured: lastProposal.estimate.proposedCorrection, evidence: lastProposal.evidence)
    }

    /// The correction that was applied, nil when the frame was not put back.
    private func putFrameBack(by samples: [ScanAlignmentSample], geometry: RoomGeometry, scan: ScanAlignmentResult?) -> FrameCorrection? {
        let estimate = FrameCorrectionEstimator.estimate(samples: samples, geometry: geometry, scan: scan)
        switch estimate {
        case .correction(let correction):
            return sessionManager.putFrameBack(correction) ? correction : nil
        case .notNeeded:
            AppLog.record("ar", "frame not put back: what the camera sees lies on the room model already")
            return nil
        case .cannotTell(let reason):
            AppLog.record("ar", "frame not put back: cannot tell (\(reason.rawValue))")
            if let request = estimate.request {
                sessionManager.frameVerificationAsks(for: request)
            }
            return nil
        }
    }

    private static func log(_ result: ScanAlignmentResult, outcome: FrameVerificationOutcome, seconds: TimeInterval, framesWithDepth: Int) {
        let floor = result.floorOffsetMeters.map { String(format: "%.3f", $0) } ?? "none"
        AppLog.scan.info("Position check \(outcome.rawValue, privacy: .public) after \(seconds, privacy: .public) s, \(result.sourceDescription, privacy: .public) from \(framesWithDepth, privacy: .public) frames with depth: \(result.agreeingCount, privacy: .public) of \(result.sampleCount, privacy: .public) wall samples agree in \(result.wallDirectionCount, privacy: .public) directions, floor offset \(floor, privacy: .public) m from \(result.floorSampleCount, privacy: .public) samples, reason \(result.reason?.rawValue ?? "none", privacy: .public)")
    }

    // MARK: - The alignment lock of the scan

    /// Call before the user may place anything in a room that was scanned earlier in this
    /// session, after `waitForWorldFrame()` returned. Runs the check now if it could not run
    /// after the scan, and locks or unlocks placing. Returns the text for the user when placing
    /// is locked for this room. The decisions are `ScanRules.placementPreparation` and
    /// `ScanRules.documentAfterDelayedCheck`.
    ///
    /// When the session does not hold the frame of this room, the lock is not touched: it
    /// belongs to the room the session holds. Nothing can be placed in this room then anyway.
    ///
    /// This is about the scan only. Whether the session is still in the frame of the scan is a
    /// different question (`verifyFrame`, `ARSessionManager.isFrameVerified`). While the frame
    /// is unverified nothing can be placed, whatever the lock says.
    @discardableResult
    func prepareForPlacement(projectID: UUID, roomID: UUID) async -> String? {
        // Taken before the first wait. A new capture, also of the same room, changes it.
        let generation = sessionManager.scanGeneration
        func stillValid() -> Bool {
            ScanRules.mayApplyPreparedResult(
                sessionHoldsThisRoom: sessionManager.activeRoomID == roomID,
                scanGenerationAtStart: generation,
                scanGenerationNow: sessionManager.scanGeneration
            )
        }

        var document = await storedDocument(projectID: projectID, roomID: roomID)
        let preparation = ScanRules.placementPreparation(
            document: document,
            sessionHoldsThisRoom: sessionManager.activeRoomID == roomID,
            frameState: sessionManager.worldFrameState
        )

        if preparation == .runCheck, stillValid(), let pending = document,
           let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID), stillValid(),
           let samples = await samplesForTheDelayedCheck(while: stillValid), stillValid() {
            let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)
            let checked = ScanRules.documentAfterDelayedCheck(previous: pending, result: result, at: Date())
            AppLog.scan.info("Scan alignment checked later: \(result.verdict.rawValue, privacy: .public), \(result.agreeingCount, privacy: .public) of \(result.sampleCount, privacy: .public) wall samples agree")
            if checked != pending {
                // If it cannot be saved, the room keeps the document that says "not checked".
                document = (try? await save(checked, projectID: projectID)) == nil ? pending : checked
            }
        }

        // While this function waited, the session may have moved on to another room, or a new
        // capture of this room may have begun. Then nothing is applied: the lock belongs to
        // the scan the session holds now.
        let message = ScanRules.placementBlockMessage(for: document)
        if stillValid() {
            sessionManager.setPlacementBlock(message: message)
        }
        return message
    }

    /// Task 91: the samples of the delayed check of a scan, taken for `ScanRules.delayedCheckSeconds` at the pace of a
    /// position check, in place of one camera frame. Nil when the frame changed meanwhile or the room went: the check
    /// stays due.
    private func samplesForTheDelayedCheck(while stillValid: () -> Bool) async -> [ScanAlignmentSample]? {
        let stamp = sessionManager.frameStamp
        let started = ProcessInfo.processInfo.systemUptime
        var samples: [ScanAlignmentSample] = []
        while stillValid(), sessionManager.frameStamp == stamp, sessionManager.worldFrameState == .held, !Task.isCancelled {
            samples += liveSamples().samples
            if ProcessInfo.processInfo.systemUptime - started >= ScanRules.delayedCheckSeconds {
                AppLog.record("scan", "scan alignment checked later from \(samples.count) samples")
                return samples
            }
            try? await Task.sleep(for: .seconds(FrameVerificationRules.secondsBetweenSamples))
        }
        AppLog.record("scan", "scan alignment not checked later, the frame changed while it looked")
        return nil
    }
}
