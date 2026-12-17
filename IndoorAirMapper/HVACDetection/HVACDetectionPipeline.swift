import ARKit
import Foundation
import IndoorAirMapperCore
import Observation

/// Carries the camera image of one frame from the main actor to the detection task.
/// CVPixelBuffer is not Sendable. This is safe here because the main actor creates the box from a
/// frame that is a local of one tick and drops its own reference when the tick returns, ARKit never
/// writes into a captured image after delivering it, and from then on only the detection task reads
/// the buffer, until `HVACFrameAnalysis.analyze` returns.
private struct CapturedImageHandoff: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
}

/// Finds possible HVAC features in camera frames while the AR session runs (spec §26, §45).
///
/// Advisory and experimental: nothing here can block scanning or manual annotation (spec §135).
/// It never runs the session, never relies on the session delegate, and never keeps an ARFrame
/// (docs/AR-SESSION-RULES.md). A timer reads `session.currentFrame`, the image goes to Vision off
/// the main actor, and the corners that come back are raycast and fed to the tracker here.
/// Raycasts go only through `CandidateRaycasting` (rule 7), which works during a capture. What it
/// finds are candidates only: they become annotations solely through
/// `AnnotationEditor.confirmCandidate` on the review screen, which is gated by the alignment check.
/// Candidates are scored only when the review screen opens, because the floor and ceiling of the
/// room are known only after the scan.
@MainActor
@Observable
final class HVACDetectionPipeline {
    enum PipelineError: Error {
        /// A detection did not return within `HVACDetectionConstants.detectionTimeoutSeconds`.
        case detectionTimedOut
    }

    /// Stable candidates of the room the pipeline was last started for.
    private(set) var stableCandidates: [HVACCandidate] = []
    private(set) var isRunning = false
    /// Set when a detection threw. The pipeline then stays stopped until it is started again.
    private(set) var lastError: String?
    @ObservationIgnored private(set) var stats = HVACPipelineStats()

    /// Read on every start, so switching the flag off in Settings stops future runs.
    @ObservationIgnored var featureFlags: @MainActor () -> FeatureFlags = { .defaults }
    @ObservationIgnored var diagnostics: DiagnosticsModel?
    /// Device self test only: one extra raycast per rectangle through its image center.
    @ObservationIgnored var recordsCenterCheck = false

    struct RoomKey: Equatable {
        var projectID: UUID
        var roomID: UUID
    }

    /// What is known about one room during this app session.
    struct RoomMemory {
        var tracker: HVACCandidateTracker
        /// Candidates from hvac-candidates.json that this session's tracker did not find itself.
        var carried: [HVACCandidate]
        /// Thumbnail info of carried candidates, from the same file. Their images stay on disk.
        var carriedThumbnails: [HVACCandidateThumbnailInfo] = []
        /// Task 33b: candidates of the file that were seen but never offered.
        var carriedUnshown: [HVACCandidate] = []
        /// Task 36: the rules of the room model. Nil for a room without one.
        var rules: HVACCandidateRoomRules?
        /// Task 133: whether `rules` were built with the room's scan-alignment.json read, so in the scan's frame. Rules
        /// built before the end of a scan wrote that file are built again at the next save (`CameraRoomModel.readsAgain`).
        var rulesHaveTheAlignment = false
        /// Task 142, fix round 2 (review 2, M-c): whether `rules` were built with the room's floor and ceiling parts. The
        /// parts are saved in the background after the scan; until they are, each save looks for them again.
        var rulesHaveTheParts = false
        /// Task 56: the floor and ceiling of the room model of an earlier scan, for scoring the
        /// candidates outlined during a scan. Unknown in a room without one.
        var context = RoomSpatialContext()
        /// Task 58: the candidates the user dismissed with the X on their outline during the scan,
        /// as they were then. Not offered; listed after the scan under "Dismissed during the scan".
        var dismissed: [HVACCandidate] = []
        /// Task 65: where the room's saved vents are, confirmed or placed by hand. Listed
        /// candidates of the same thing near one are joined with it (`HVACConfirmedVentJoin`).
        /// Bug hunt 3: with their facing and size.
        var ventSpots: [HVACResolvedSpot] = []
        /// Task b119: the candidates the person tapped during this scan. They are kept and offered
        /// whatever the rules for offering say (`HVACCandidateSelection.select(_:rules:marked:)`).
        var marked: Set<UUID> = []
        /// Task 115: the candidates whose outline taps again and again on their spot brought up during a scan. Every
        /// copy of them says so (`HVACBroughtUpByTaps`), in hvac-candidates.json and in a vent saved from one.
        var broughtUpByTaps: Set<UUID> = []

        /// What the tracker and the file list, before the join with the saved vents.
        var listed: [HVACCandidate] { HVACBroughtUpByTaps.stamp(carried + tracker.stableCandidates, with: broughtUpByTaps) }
        /// Task 65: without the candidates of a vent that was confirmed or placed.
        var published: [HVACCandidate] { HVACConfirmedVentJoin.split(listed, spots: ventSpots).kept }
        var joinedWithConfirmedVent: [HVACCandidate] { HVACConfirmedVentJoin.split(listed, spots: ventSpots).joined }

        /// Task 36: what the file keeps. The candidates the rules set aside and those that never
        /// became stable are kept as seen but not shown, each once, with the reason.
        var fileContents: HVACCandidateFileContents {
            HVACCandidateFileContents.make(
                published: published,
                notStable: HVACBroughtUpByTaps.stamp(tracker.candidates.filter { $0.status != .stable }, with: broughtUpByTaps),
                carriedUnshown: carriedUnshown,
                rules: rules,
                joinedWithConfirmedVent: joinedWithConfirmedVent,
                marked: marked
            )
        }
    }

    @ObservationIgnored let sessionManager: ARSessionManager
    @ObservationIgnored let raycaster: any CandidateRaycasting
    @ObservationIgnored let store: any ProjectStoring
    @ObservationIgnored private let detector: any HVACDetecting

    @ObservationIgnored private(set) var currentRoom: RoomKey?
    @ObservationIgnored var memory: [UUID: RoomMemory] = [:]
    /// Crops of the current room only. Empty unless training data capture is on.
    @ObservationIgnored var crops = HVACCandidateCropCache<HVACTrainingCrop>()
    /// Thumbnails of the current room's tracked candidates, one each, always kept (Task 18). Small
    /// encoded JPEGs only: the frame and its pixel buffer are released as before (spec §150).
    @ObservationIgnored var thumbnails = HVACCandidateCropCache<HVACCandidateThumbnail>()
    /// Which thumbnails are really on disk. A thumbnail counts as written only after its write
    /// succeeded, so a failed write is tried again with the next save.
    @ObservationIgnored var thumbnailLedger = HVACThumbnailLedger()
    /// The info of the thumbnail that is on disk per candidate: it can differ from the cached
    /// thumbnail when a better one arrived and is not written yet.
    @ObservationIgnored var writtenThumbnailInfos: [UUID: HVACCandidateThumbnailInfo] = [:]
    /// Task 41: what each candidate's picture looks like, made once per picture. The quality is
    /// the picture's `visionConfidence`: a better picture replaces the old one and gets a new look.
    @ObservationIgnored var looks: [UUID: (quality: Float, look: HVACPictureLook)] = [:]
    /// Task 55 (review B, minor 4): the pictures Vision failed on, by quality, so a list that opens
    /// again does not wait for the same failure.
    @ObservationIgnored var failedLooks: [UUID: Float] = [:]
    @ObservationIgnored var saveSchedule = HVACCandidateSaveSchedule()
    @ObservationIgnored var saveTask: Task<Void, Never>?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var isDetecting = false
    /// Task 91: true from Finish until the completion screen shows. The search keeps its candidates and reads no
    /// frame meanwhile, so nothing of it runs on the Neural Engine while RoomPlan works out the room.
    @ObservationIgnored private(set) var isPaused = false
    /// System uptime when the running detection started, for the watchdog.
    @ObservationIgnored private var detectionStartedAt: TimeInterval?
    @ObservationIgnored private var lastFrameTimestamp: TimeInterval?
    /// Task b98: the uptime the tracker's times count from, read once in this launch (the first time the vent search
    /// or, since task 130, the scan overlay reads it), so no time since the iPad started reaches hvac-candidates.json.
    private static let clockOrigin = ProcessInfo.processInfo.systemUptime
    /// Task 130: an uptime (a camera picture's time) on the tracker's clock, so the scan's outline numbers can compare it
    /// with a candidate's `firstSeen`.
    static func searchTime(uptime: TimeInterval) -> TimeInterval { uptime - clockOrigin }
    /// Review of task 91, finding 7: per room, the candidates marked brought back in hvac-candidates.json, read with the
    /// file and kept up to date by every write, so the vent search's own copy of such a candidate keeps the mark.
    @ObservationIgnored var broughtBackOnDisk: [UUID: Set<UUID>] = [:]
    /// Changes on every start and stop, so a detection that comes back late is ignored.
    @ObservationIgnored private var generation = 0
    /// Audit PIPE-4: the number of the newest picture handed to the search, so a picture let go after the timeout is
    /// not used when it comes back; and the lost pictures in a row.
    @ObservationIgnored private var detectionRun = 0
    @ObservationIgnored private var detectionFailures = HVACDetectionFailures()

    init(
        sessionManager: ARSessionManager,
        raycaster: any CandidateRaycasting,
        store: any ProjectStoring,
        detector: any HVACDetecting = RectangleHVACDetector()
    ) {
        self.sessionManager = sessionManager
        self.raycaster = raycaster
        self.store = store
        self.detector = detector
    }

    // MARK: - Lifecycle

    /// For a new scan of the room: a new scan is a new coordinate frame, so candidates from an
    /// earlier scan are dropped, and hvac-candidates.json is rewritten with this scan's candidates.
    func start(projectID: UUID, roomID: UUID) {
        begin(RoomKey(projectID: projectID, roomID: roomID), isNewScan: true)
    }

    /// For annotation in the frame of the scan that is still held (Task 12's AnnotateView):
    /// keeps what this session already found for the room.
    func resume(projectID: UUID, roomID: UUID) {
        begin(RoomKey(projectID: projectID, roomID: roomID), isNewScan: false)
    }

    /// Task 91: Finish was tapped. The search rests until `resumeAfterProcessing()`; `stop()` and a new start end the
    /// rest too.
    func pauseForProcessing() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        AppLog.record("hvac", "vent search paused while the room is worked out")
    }

    /// The completion screen shows: the search goes on where it was.
    func resumeAfterProcessing() {
        guard isPaused else { return }
        isPaused = false
        AppLog.record("hvac", "vent search goes on after the room was worked out paused=\(stats.skipped[.skipPaused] ?? 0)")
    }

    func stop() {
        isPaused = false
        guard isRunning else { return }
        isRunning = false
        generation += 1
        timerTask?.cancel()
        timerTask = nil
        isDetecting = false
        detectionStartedAt = nil
        detectionFailures = HVACDetectionFailures()
        // Task 59: one line per scan with what the trained detector did, while it was on.
        if stats.detectorSource.frames > 0 || featureFlags().ventDetector {
            AppLog.record("hvac", HVACSourceStats.scanLine(
                rectangles: stats.rectangleSource, detector: stats.detectorSource,
                modelLoadMilliseconds: VentDetectorModel.shared.loadMilliseconds,
                modelUnavailable: VentDetectorModel.shared.isUnavailable
            ))
        }
        // Task 83: what happened to every frame the vent search read, so a stalled search shows in the recorder.
        AppLog.record("hvac", "vent search frames read=\(stats.framesRead) analyzed=\(stats.framesAnalyzed) skipped "
            + "notHeldOrNotRunning=\(stats.skipped[.skipSamplingNotAllowed] ?? 0) notNew=\(stats.skipped[.skipNoNewFrame] ?? 0) "
            + "busy=\(stats.skipped[.skipBusy] ?? 0) trackingNotNormal=\(stats.skipped[.skipTrackingNotNormal] ?? 0) "
            + "otherRoom=\(stats.skipped[.skipOtherRoom] ?? 0) paused=\(stats.skipped[.skipPaused] ?? 0)"
            // Task 136, review 1, minor 6: the searches of the picture under a tap, apart from the frames above.
            + " tapSearches=\(stats.tapSearches) tapFound=\(stats.tapSearchFound) tapAtFinger=\(stats.tapSearchAtTheFinger) tapPlaced=\(stats.tapSearchPlaced)")
        // Always written when detection ends (the end of a scan), so the file holds the final list.
        if let currentRoom, saveSchedule.shouldSaveOnStop() || !(memory[currentRoom.roomID]?.published.isEmpty ?? true) {
            saveCandidates(of: currentRoom)
        }
        AppLog.hvac.info("HVAC detection stopped")
    }

    /// Task b119: a capture that saved nothing gives the room its earlier scan back. What this
    /// capture found for the room is dropped, after every write it queued, so none of it lands on
    /// the files that come back, and the list reads them from the file again.
    func dropScan(of roomID: UUID) async {
        if currentRoom?.roomID == roomID { stop() }
        // Review finding 4: a save can queue another while it runs, so wait until none is left.
        while let task = saveTask {
            await task.value
            if saveTask == task { break }
        }
        memory[roomID] = nil
        // The file that comes back is read again, with its own marks.
        broughtBackOnDisk[roomID] = nil
        if currentRoom?.roomID == roomID {
            crops.removeAll()
            thumbnails.removeAll()
            thumbnailLedger.removeAll()
            writtenThumbnailInfos = [:]
            looks = [:]
            currentRoom = nil
        }
    }

    private func begin(_ room: RoomKey, isNewScan: Bool) {
        guard featureFlags().automaticHVACDetection else {
            AppLog.hvac.info("Automatic HVAC detection is switched off, not started")
            return
        }
        if isRunning, currentRoom == room, !isNewScan { return }
        // Task 81: asks for the vent model's background load (a no-op once started); frames never wait for it.
        if featureFlags().ventDetector { VentDetectorModel.shared.prepare() }
        stop()
        isPaused = false
        if currentRoom?.roomID != room.roomID || isNewScan {
            // Audit H7: the pictures written for the room being left stay with that room's memory, so its list and
            // its next save still find them when the person comes back to it in this session.
            if let previous = currentRoom, previous.roomID != room.roomID, memory[previous.roomID] != nil {
                let written = writtenThumbnailInfos.filter { thumbnailLedger.isWritten($0.key) }.values.map(withLook)
                let carried = memory[previous.roomID]?.carriedThumbnails ?? []
                memory[previous.roomID]?.carriedThumbnails = HVACCandidateThumbnailInfo.carrying(carried, written: Array(written))
            }
            crops.removeAll()
            thumbnails.removeAll()
            thumbnailLedger.removeAll()
            writtenThumbnailInfos = [:]
            looks = [:]
        }
        currentRoom = room
        lastError = nil
        stats = HVACPipelineStats()
        lastFrameTimestamp = nil
        saveSchedule = HVACCandidateSaveSchedule()
        let needsSetup = isNewScan || memory[room.roomID] == nil
        if needsSetup {
            memory[room.roomID] = nil
        }
        if isNewScan {
            // The scan flow starts the pipeline only after it deleted the previous scan's files
            // (rule 7). A save of this pipeline's previous run can still be in flight, though, so
            // the file is deleted again, queued behind that save: the old list cannot land in the
            // new scan.
            enqueueDeleteOfSavedCandidates(of: room)
        }
        stableCandidates = memory[room.roomID]?.published ?? []
        isRunning = true
        generation += 1
        let runGeneration = generation
        timerTask = Task { [weak self] in
            if needsSetup {
                guard await self?.prepareMemory(for: room, carryFileCandidates: !isNewScan, generation: runGeneration) == true else { return }
            }
            while !Task.isCancelled {
                guard let self, self.generation == runGeneration else { return }
                self.tick()
                try? await Task.sleep(for: .seconds(HVACDetectionConstants.frameIntervalSeconds))
            }
        }
        AppLog.hvac.info("HVAC detection started for room \(room.roomID.uuidString, privacy: .public)")
    }

    /// Rejected spots and every saved HVAC feature (confirmed or placed by hand) come from the
    /// saved annotations, so a resolved vent is not suggested again (spec §33, §166). When the
    /// annotations cannot be read, detection is not started for the room: candidates without
    /// knowing what was already resolved would invite duplicates. Returns false then.
    private func prepareMemory(for room: RoomKey, carryFileCandidates: Bool, generation runGeneration: Int) async -> Bool {
        let annotations: RoomAnnotations
        do {
            // Task 133: in the scan's frame, as the candidates and the room rules are.
            annotations = try await store.loadAnnotationsInTheScanFrame(projectID: room.projectID, roomID: room.roomID)
        } catch {
            AppLog.hvac.error("HVAC detection paused, the room's annotations could not be read: \(String(describing: error), privacy: .public)")
            guard generation == runGeneration else { return false }
            stop()
            lastError = HVACCandidateText.detectionPausedMessage
            return false
        }
        // Audit PIPE-6: no file is no candidates; a file that can't be read (damaged, or written by a newer build) is
        // not, and the next save would write over it. The search doesn't start then, as for annotations above.
        var saved: HVACCandidatesDocument?
        if carryFileCandidates {
            do {
                saved = try await loadSavedDocument(of: room)
            } catch {
                AppLog.hvac.error("HVAC detection paused, hvac-candidates.json could not be read: \(String(describing: error), privacy: .public)")
                AppLog.record("hvac", "vent search not started: hvac-candidates.json could not be read")
                guard generation == runGeneration else { return false }
                stop()
                lastError = HVACCandidateText.listUnreadableMessage
                return false
            }
        }
        if let document = saved {
            // A list may name pictures whose files are gone; those are left out.
            let existing = await HVACThumbnailWriter.existingThumbnails(among: document.thumbnails.map(\.candidateID), store: store, projectID: room.projectID, roomID: room.roomID)
            saved = document.keepingThumbnails(withFiles: existing)
        }
        // Task 33: only rejections of this scan are compared. After a rescan with a new
        // coordinate frame the old positions mean other places in the room.
        let scanCompletedAt = (try? await store.loadRoom(projectID: room.projectID, roomID: room.roomID))?.scanCompletedAt
        // Task 133: the candidates come from the camera, in the scan's frame, so the room rules use the model moved there.
        let reading = try? await store.readCameraRoomModel(projectID: room.projectID, roomID: room.roomID)
        let geometry = reading?.geometry
        // Task 142: the floor and ceiling parts the mesh measured (level-points.json), so the file sets aside what the
        // list sets aside. None during a first scan: RoomPlan's capture makes no mesh.
        let levels = await LevelPointsFiles.readParts(store: store, projectID: room.projectID, roomID: room.roomID)
        guard generation == runGeneration else { return false }
        // Task 58: what the X dismissed during the scan stays dismissed when annotation resumes.
        let dismissed = saved?.dismissedDuringScan ?? []
        let tracker = HVACCandidateTracker(
            rejected: annotations.rejectedHVACCandidates.filter { $0.isComparable(withScanCompletedAt: scanCompletedAt) },
            suppressedSpots: annotations.hvac.map(HVACResolvedSpot.init(vent:)) + dismissed.map(HVACResolvedSpot.init(candidate:))
        )
        // Bug hunt 4: candidates joined with a vent that was deleted since are listed again.
        let joins = HVACConfirmedVentJoin.releasing(saved?.unshownCandidates ?? [], vents: annotations.hvac)
        memory[room.roomID] = RoomMemory(
            tracker: tracker, carried: (saved?.candidates ?? []) + joins.released, carriedThumbnails: saved?.thumbnails ?? [],
            carriedUnshown: joins.stillUnshown, rules: HVACCandidateRoomRules(geometry: geometry, levels: levels),
            context: geometry?.spatialContext ?? RoomSpatialContext(), dismissed: dismissed,
            ventSpots: annotations.hvac.map(HVACResolvedSpot.init(vent:))
        )
        memory[room.roomID]?.rulesHaveTheAlignment = reading?.alignmentWasRead ?? false
        memory[room.roomID]?.rulesHaveTheParts = levels != nil
        stableCandidates = memory[room.roomID]?.published ?? []
        return true
    }

    // MARK: - Feature flags

    /// Switching automatic detection off stops a running pipeline, and switching training data
    /// capture off drops every kept crop at once (spec §44: no image data without the opt-in).
    /// Call once; it re-registers itself after every change.
    func observeFeatureFlags() {
        let flags = withObservationTracking {
            featureFlags()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeFeatureFlags() }
        }
        if !flags.automaticHVACDetection, isRunning {
            AppLog.hvac.info("Automatic HVAC detection was switched off")
            stop()
        }
        if !flags.hvacTrainingDataCapture {
            crops.removeAll()
        }
    }

    // MARK: - Frames

    private func tick() {
        guard isRunning, let room = currentRoom, memory[room.roomID] != nil else { return }
        if HVACPipelinePolicy.isDetectionOverdue(startedAt: detectionStartedAt, now: ProcessInfo.processInfo.systemUptime) {
            // Audit PIPE-4: the stuck picture is let go (its result, if it ever comes, is not used) and the search goes
            // on; only several lost pictures in a row stop it.
            detectionRun += 1
            isDetecting = false
            detectionStartedAt = nil
            AppLog.record("hvac", "a vent search picture took too long and was let go")
            if detectionFailures.failed() { fail(with: PipelineError.detectionTimedOut) }
            return
        }
        // Task 91: while paused not even the frame is read.
        guard !isPaused else {
            count(.skipPaused)
            return
        }
        // The frame is a local of this function and is released when it returns (spec §150).
        guard let frame = sessionManager.currentFrame else {
            count(.skipNoNewFrame)
            return
        }
        let frameIsNew = frame.timestamp != lastFrameTimestamp
        if frameIsNew { stats.framesRead += 1 }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        let decision = HVACPipelinePolicy.decide(
            isPaused: isPaused,
            isDetectionRunning: isDetecting,
            isSamplingAllowed: sessionManager.isSamplingAllowed(tracking: tracking),
            activeRoomMatches: sessionManager.activeRoomID == room.roomID,
            trackingIsNormal: tracking == .normal,
            frameIsNew: frameIsNew
        )
        guard decision == .process else {
            count(decision)
            return
        }
        lastFrameTimestamp = frame.timestamp
        stats.framesAnalyzed += 1
        isDetecting = true
        detectionStartedAt = ProcessInfo.processInfo.systemUptime

        let handoff = CapturedImageHandoff(pixelBuffer: frame.capturedImage)
        // Task 95's review, Low 2: on a visit whose floor reads higher or lower than at the scan, the search works in the
        // scan's numbers, as placing does since task 95: the camera here, its raycast hits in `observe`.
        let floorShift = sessionManager.trueFloorShiftMeters
        let cameraPosition = TrueFloorShift.ventSearch(
            position: SIMD3<Float>(frame.camera.transform.columns.3.x, frame.camera.transform.columns.3.y, frame.camera.transform.columns.3.z),
            shiftMeters: floorShift
        )
        // Task b98: the tracker's times, which become firstSeen and lastSeen in hvac-candidates.json (it goes to the
        // lab), count from a fixed moment of this launch, not from the iPad's start (`ARFrame.timestamp`). Every
        // difference the tracker works with stays the same.
        let timestamp = frame.timestamp - Self.clockOrigin
        let detector = detector
        let keepsCrops = featureFlags().hvacTrainingDataCapture
        // Task 59: the switch is read per frame, so it takes effect on the next frame.
        let ventDetector = featureFlags().ventDetector ? TrainedVentDetector() : nil
        let camera = frame.camera.transform
        let orientation = HVACThumbnailOrientation.upright(
            cameraRightInWorld: SIMD3<Float>(camera.columns.0.x, camera.columns.0.y, camera.columns.0.z),
            cameraUpInWorld: SIMD3<Float>(camera.columns.1.x, camera.columns.1.y, camera.columns.1.z)
        )
        // Task 57: with the room model, rectangles on its windows and doors are dropped before they
        // take a picture or a tracker slot. Without it (during the scan) nothing changes.
        let rules = memory[room.roomID]?.rules
        let resolution = frame.camera.imageResolution
        let capturedCamera = TrueFloorShift.ventSearch(camera: CapturedCamera(
            cameraToWorld: camera, intrinsics: frame.camera.intrinsics,
            imageResolution: SIMD2(Float(resolution.width), Float(resolution.height))
        ), shiftMeters: floorShift)
        // Task 87: the frame's depth, copied now, so a box of the vent model can be laid on the plane its depth shows.
        // Only while the vent model runs: the rectangle search's own rectangles never use it.
        let depth = ventDetector == nil ? nil : DepthImageCopy.copy(of: frame)
        let runGeneration = generation
        detectionRun += 1
        let run = detectionRun
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                try await HVACFrameAnalysis.analyze(
                    pixelBuffer: handoff.pixelBuffer, detector: detector, ventDetector: ventDetector, keepsCrops: keepsCrops, orientation: orientation,
                    camera: capturedCamera, rules: rules
                )
            }.result
            self?.handle(outcome, generation: runGeneration, run: run, camera: capturedCamera, depth: depth, cameraPosition: cameraPosition, floorShift: floorShift, timestamp: timestamp)
        }
    }

    private func count(_ decision: HVACFrameDecision) {
        stats.skipped[decision, default: 0] += 1
    }

    private func handle(
        _ outcome: Result<HVACFrameAnalysisResult, any Error>, generation runGeneration: Int, run: Int, camera: CapturedCamera,
        depth: DepthImage?, cameraPosition: SIMD3<Float>, floorShift: Double, timestamp: TimeInterval
    ) {
        guard runGeneration == generation, run == detectionRun, isRunning, let room = currentRoom, var roomMemory = memory[room.roomID] else { return }
        isDetecting = false
        detectionStartedAt = nil
        let result: HVACFrameAnalysisResult
        switch outcome {
        case .success(let value):
            result = value
            detectionFailures.succeeded()
        case .failure(let error):
            // Audit PIPE-4: one thrown picture is a lost picture, as a failed vent model's already is.
            AppLog.record("hvac", "a vent search picture failed: \(String(describing: error))")
            if detectionFailures.failed() { fail(with: error) }
            return
        }
        stats.detectionMilliseconds.add(result.detectionMilliseconds)
        stats.thumbnailMilliseconds.add(result.thumbnailMilliseconds)
        let keptRectangles = result.rectangles.filter { $0.candidate.source == .rectangle }.count
        stats.rectanglesDetected += keptRectangles + result.droppedOnOpenings
        stats.rectanglesDroppedOnOpenings += result.droppedOnOpenings
        stats.rectangleSource.addFrame(
            found: keptRectangles + result.droppedOnOpenings, droppedOnOpenings: result.droppedOnOpenings,
            milliseconds: result.detectionMilliseconds
        )
        if let detector = result.detector {
            stats.detectorSource.addFrame(found: detector.found, droppedOnOpenings: detector.droppedOnOpenings, milliseconds: detector.milliseconds)
        }
        if result.ranOnMainThread { stats.detectionsOnMainThread += 1 }

        // Checked again before anything reaches the tracker: the frame of the scan may have been
        // lost, or the session may have moved to another room, while Vision ran.
        guard sessionManager.isSamplingAllowed(tracking: sessionManager.trackingCondition), sessionManager.activeRoomID == room.roomID else {
            stats.resultsDroppedAfterDetection += 1
            return
        }
        // Audit PIPE-3: the corners are cast along the analyzed picture's own rays (`castAlong`), and a picture the
        // iPad took more than a second ago is not placed at all.
        if HVACPipelinePolicy.isResultTooOld(frameUptime: timestamp + Self.clockOrigin, now: ProcessInfo.processInfo.systemUptime) {
            stats.resultsDroppedAfterDetection += 1
            return
        }
        let raycastStart = ContinuousClock.now
        for rectangle in result.rectangles {
            guard let observation = observe(rectangle.candidate, camera: camera, depth: depth, cameraPosition: cameraPosition, floorShift: floorShift, timestamp: timestamp) else { continue }
            // Task 57: a window or door frame by its size takes no tracker slot.
            // Task 59: the boxes of the detector too.
            let isDetectorBox = rectangle.candidate.source == .detector
            if HVACRectangleGate.isWindowOrDoorFrameBySize(observation) {
                if isDetectorBox {
                    stats.detectorSource.droppedBySize += 1
                } else {
                    stats.rectanglesDroppedBySize += 1
                    stats.rectangleSource.droppedBySize += 1
                }
                continue
            }
            // Bug hunt 2: the picture goes to the candidate the sighting joined, none when it was dropped.
            guard let candidateID = roomMemory.tracker.ingest(observation) else { continue }
            stats.observationsIngested += 1
            if isDetectorBox {
                stats.detectorSource.ingested += 1
            } else {
                stats.rectangleSource.ingested += 1
            }
            if let crop = rectangle.crop {
                crops.store(crop, for: candidateID)
            }
            if let thumbnail = rectangle.thumbnail {
                thumbnails.storeBest(thumbnail, quality: thumbnail.visionConfidence, for: candidateID)
            }
        }
        stats.raycastMilliseconds.add(Self.milliseconds(since: raycastStart))
        roomMemory.tracker.pruneStale(now: timestamp)
        let trackedIDs = Set(roomMemory.tracker.candidates.map(\.id))
        crops.retainOnly(candidateIDs: trackedIDs)
        // Pruned and capped-away candidates lose their thumbnail at once.
        thumbnails.retainOnly(candidateIDs: trackedIDs)
        memory[room.roomID] = roomMemory
        publish(for: room)
    }

    /// Task 136: the camera picture under a tap where no outline is, searched at once (`ScanTapPictureSearch`). The
    /// rectangles found there go the way of every sighting: the drop on the room model's windows and doors, the corners
    /// raycast along the picture's own rays (one that misses is put on the plane of the other three when the tap found a
    /// surface, as the visit camera's one-tap search does), the size check, the tracker, their pictures. The overlay then
    /// asks the hidden candidates again. It changes nothing in the session and never runs the vent model.
    func searchUnderTap(view: ViewCamera, screenPoint: SIMD2<Float>, tapRoomPoint: SIMD3<Float>?, roomID: UUID) async -> TapSearchOutcome {
        let setup: TapSearchSetup
        switch prepareTapSearch(view: view, screenPoint: screenPoint, roomID: roomID) {
        case .success(let ready): setup = ready
        case .failure(let notRun): return TapSearchOutcome(result: .notRun(notRun.reason))
        }
        let room = setup.room, camera = setup.camera, cameraPosition = setup.cameraPosition, floorShift = setup.floorShift
        let timestamp = setup.timestamp, handoff = setup.handoff, area = setup.area, orientation = setup.orientation
        let rules = setup.rules, keepsCrops = setup.keepsCrops
        let runGeneration = generation
        let counts = TapRegionCounts()
        let work = Task.detached(priority: .userInitiated) {
            try await HVACFrameAnalysis.analyze(
                pixelBuffer: handoff.pixelBuffer, detector: TapRegionRectangleDetector(area: area, camera: camera, rules: rules, counts: counts), ventDetector: nil,
                keepsCrops: keepsCrops, orientation: orientation, camera: camera, rules: rules
            )
        }
        // Review 1, minor 3: a search let go stops its Vision run.
        let outcome = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return TapSearchOutcome(result: .notRun(.searchNotRunning)) }
        let result: HVACFrameAnalysisResult
        switch outcome {
        case .success(let value): result = value
        case .failure(let error):
            // Review 1, minor 4: the line tells a failed search from one that found nothing.
            AppLog.record("hvac", "a vent tap picture search failed: \(String(describing: error))")
            return TapSearchOutcome(result: .notRun(.failed))
        }
        let found = counts.current
        stats.tapSearches += 1
        stats.tapSearchFound += found.found
        stats.tapSearchAtTheFinger += found.atTheFinger
        // As `handle`: the search may have stopped or moved on, or the scan lost its place, while Vision ran.
        guard runGeneration == generation, isRunning, !isPaused, currentRoom == room, var roomMemory = memory[roomID],
              sessionManager.isSamplingAllowed(tracking: sessionManager.trackingCondition), sessionManager.activeRoomID == roomID,
              !HVACPipelinePolicy.isResultTooOld(frameUptime: timestamp + Self.clockOrigin, now: ProcessInfo.processInfo.systemUptime)
        else { return TapSearchOutcome(result: .ran(found: found.found, atFinger: found.atTheFinger, placed: 0)) }
        var placed: Set<UUID> = []
        for rectangle in result.rectangles {
            guard let observation = observeUnderTap(rectangle.candidate, camera: camera, cameraPosition: cameraPosition, floorShift: floorShift, tap: tapRoomPoint, timestamp: timestamp),
                  !HVACRectangleGate.isWindowOrDoorFrameBySize(observation),
                  let candidateID = roomMemory.tracker.ingest(observation) else { continue }
            placed.insert(candidateID)
            if let crop = rectangle.crop { crops.store(crop, for: candidateID) }
            if let thumbnail = rectangle.thumbnail { thumbnails.storeBest(thumbnail, quality: thumbnail.visionConfidence, for: candidateID) }
        }
        // Review 1, minor 6: counted with the search's own sightings, and capped-away candidates lose their pictures.
        stats.tapSearchPlaced += placed.count
        stats.observationsIngested += placed.count
        let trackedIDs = Set(roomMemory.tracker.candidates.map(\.id))
        crops.retainOnly(candidateIDs: trackedIDs)
        thumbnails.retainOnly(candidateIDs: trackedIDs)
        memory[roomID] = roomMemory
        publish(for: room)
        return TapSearchOutcome(
            result: .ran(found: found.found, atFinger: found.atTheFinger, placed: placed.count), placedIDs: placed.intersection(trackedIDs)
        )
    }

    /// Task 136: what the search under a tap did, and (review 1, minor 2) the candidates its rectangles joined or made.
    struct TapSearchOutcome {
        var result: ScanTapPictureSearchResult
        var placedIDs: Set<UUID> = []
    }

    /// Task 136: what the search under a tap reads of the newest frame, read without an await so the frame is let go
    /// before Vision runs (docs/AR-SESSION-RULES.md: no ARFrame is kept).
    private struct TapSearchSetup {
        var room: RoomKey
        var camera: CapturedCamera
        var cameraPosition: SIMD3<Float>
        var floorShift: Double
        var timestamp: TimeInterval
        var handoff: CapturedImageHandoff
        var area: ScanTapPictureSearchArea
        var orientation: HVACThumbnailOrientation
        var rules: HVACCandidateRoomRules?
        var keepsCrops: Bool
    }

    private struct TapSearchNotRun: Error {
        var reason: ScanTapPictureSearchResult.NotRun
    }

    private func prepareTapSearch(view: ViewCamera, screenPoint: SIMD2<Float>, roomID: UUID) -> Result<TapSearchSetup, TapSearchNotRun> {
        guard isRunning, !isPaused, let room = currentRoom, room.roomID == roomID, memory[roomID] != nil else { return .failure(TapSearchNotRun(reason: .searchNotRunning)) }
        guard let frame = sessionManager.currentFrame else { return .failure(TapSearchNotRun(reason: .noPicture)) }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        guard tracking == .normal, sessionManager.isSamplingAllowed(tracking: tracking), sessionManager.activeRoomID == roomID else {
            return .failure(TapSearchNotRun(reason: .notReady))
        }
        let floorShift = sessionManager.trueFloorShiftMeters
        let transform = frame.camera.transform
        let resolution = frame.camera.imageResolution
        let camera = TrueFloorShift.ventSearch(camera: CapturedCamera(
            cameraToWorld: transform, intrinsics: frame.camera.intrinsics,
            imageResolution: SIMD2(Float(resolution.width), Float(resolution.height))
        ), shiftMeters: floorShift)
        guard let area = ScanTapPictureSearch.area(around: screenPoint, view: view, picture: camera) else {
            return .failure(TapSearchNotRun(reason: .outsideThePicture))
        }
        return .success(TapSearchSetup(
            room: room,
            camera: camera,
            cameraPosition: TrueFloorShift.ventSearch(
                position: SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z), shiftMeters: floorShift
            ),
            floorShift: floorShift,
            timestamp: frame.timestamp - Self.clockOrigin,
            handoff: CapturedImageHandoff(pixelBuffer: frame.capturedImage),
            area: area,
            orientation: HVACThumbnailOrientation.upright(
                cameraRightInWorld: SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                cameraUpInWorld: SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z)
            ),
            rules: memory[roomID]?.rules,
            keepsCrops: featureFlags().hvacTrainingDataCapture
        ))
    }

    /// Task 136: the four corners cast along the picture's rays; with a surface under the tap, one corner that misses is
    /// put on the plane of the other three (`VentOutlineCornerCasting`, task 47). Nil otherwise.
    private func observeUnderTap(
        _ candidate: HVACImageCandidate, camera: CapturedCamera, cameraPosition: SIMD3<Float>, floorShift: Double, tap: SIMD3<Float>?, timestamp: TimeInterval
    ) -> HVACWorldObservation? {
        guard let tap else { return observe(candidate, camera: camera, depth: nil, cameraPosition: cameraPosition, floorShift: floorShift, timestamp: timestamp) }
        let points = ImageCornerConversion.corners(of: candidate).map { SIMD2(Float($0.x), Float($0.y)) }
        guard let laid = VentOutlineCornerCasting.corners(imagePoints: points, camera: camera, tap: tap, cast: { origin, direction in
            self.cast(origin: origin, direction: direction, floorShift: floorShift)?.position
        }) else { return nil }
        var observation = WorldRectangleEstimator.estimate(
            corners: laid.corners, cameraPosition: cameraPosition, visionConfidence: candidate.visionConfidence,
            grilleScore: candidate.grilleScore, timestamp: timestamp
        )
        observation?.source = candidate.source
        observation?.shape = candidate.shape
        observation?.boxSource = candidate.boxSource
        return observation
    }

    /// Four corner raycasts and the plane fit (spec §29). Nil unless all four corners hit.
    /// Task 65: a box of the detector without a rectangle inside it is raycast at its center only
    /// and laid on that plane (`observeOnPlane`).
    private func observe(_ candidate: HVACImageCandidate, camera: CapturedCamera, depth: DepthImage?, cameraPosition: SIMD3<Float>, floorShift: Double, timestamp: TimeInterval) -> HVACWorldObservation? {
        if candidate.boxSource == .detectorPlane {
            return observeOnPlane(candidate, camera: camera, depth: depth, floorShift: floorShift, timestamp: timestamp)
        }
        var hits: [SIMD3<Float>] = []
        for corner in ImageCornerConversion.corners(of: candidate) {
            guard let hit = castAlong(corner, camera: camera, floorShift: floorShift) else { return nil }
            hits.append(hit.position)
        }
        stats.rectanglesWithFourCornerHits += 1
        var observation = WorldRectangleEstimator.estimate(
            corners: hits,
            cameraPosition: cameraPosition,
            visionConfidence: candidate.visionConfidence,
            grilleScore: candidate.grilleScore,
            timestamp: timestamp
        )
        // Task 59: which search saw it, and the shape it was seen as, go with it to the tracker.
        observation?.source = candidate.source
        observation?.shape = candidate.shape
        observation?.boxSource = candidate.boxSource
        if recordsCenterCheck, let observation, let center = ImageCornerConversion.center(of: candidate) {
            recordCenterCheck(center: center, observedCenter: observation.center, floorShift: floorShift)
        }
        return observation
    }

    /// Task 65: one raycast at the box's center. The corners are laid on the plane of that hit with
    /// the size the box has in the analyzed frame at that depth, so none lands on another surface.
    /// Nil when the center misses.
    /// Task 87: first the depth of the analyzed frame inside the box. When it shows one plane that passes every check
    /// (`HVACDetectorBoxDepth`), the box is laid on that plane and its facing counts as measured, so a slanted face
    /// low on a wall keeps its slant (task b115). Otherwise the center raycast, as before.
    private func observeOnPlane(_ candidate: HVACImageCandidate, camera: CapturedCamera, depth: DepthImage?, floorShift: Double, timestamp: TimeInterval) -> HVACWorldObservation? {
        if let depth, let plane = HVACDetectorBoxDepth.plane(ofBox: candidate, depth: depth, camera: camera),
           let observation = HVACDetectorBoxPlacement.observation(ofBox: candidate, onDepthPlane: plane, camera: camera, timestamp: timestamp) {
            return observation
        }
        guard let center = ImageCornerConversion.center(of: candidate),
              let hit = castAlong(center, camera: camera, floorShift: floorShift) else { return nil }
        return HVACDetectorBoxPlacement.observation(
            ofBox: candidate, centerHit: hit.position, surfaceNormal: hit.normal, camera: camera, timestamp: timestamp
        )
    }

    /// Audit PIPE-3: a point of the analyzed picture cast along that picture's own ray, not from the newest pose. The
    /// camera is in the scan's numbers (task 95's review, Low 2), so the ray goes back into the session's numbers for
    /// the raycast and the hit comes back into the scan's.
    private func castAlong(_ point: CGPoint, camera: CapturedCamera, floorShift: Double) -> (position: SIMD3<Float>, normal: SIMD3<Float>?)? {
        guard let ray = camera.ray(throughNormalizedImagePoint: SIMD2(Float(point.x), Float(point.y))) else { return nil }
        return cast(origin: ray.origin, direction: ray.direction, floorShift: floorShift)
    }

    /// One ray in the scan's numbers, cast in the session's, its hit back in the scan's.
    private func cast(origin: SIMD3<Float>, direction: SIMD3<Float>, floorShift: Double) -> (position: SIMD3<Float>, normal: SIMD3<Float>?)? {
        let sessionOrigin = origin + SIMD3(0, Float(floorShift.isFinite ? floorShift : 0), 0)
        guard case .success(let hit) = raycaster.candidateRaycast(origin: sessionOrigin, direction: direction) else { return nil }
        return (TrueFloorShift.ventSearch(position: hit.position, shiftMeters: floorShift), hit.normal)
    }

    /// Corner mapping proof: the image center of the rectangle, mapped the same way as the corners,
    /// must hit next to the center computed from the corner hits. The same center with y NOT
    /// flipped shows how far off a wrong mapping would land, for comparison.
    private func recordCenterCheck(center: CGPoint, observedCenter: SIMD3<Float>, floorShift: Double) {
        if case .success(let hit) = raycaster.candidateRaycast(normalizedImagePoint: center) {
            let distance = Double(simd_distance(TrueFloorShift.ventSearch(position: hit.position, shiftMeters: floorShift), observedCenter))
            stats.centerCheckMeters.add(distance)
            if distance <= HVACPipelineStats.centerCheckToleranceMeters { stats.centerChecksWithinTolerance += 1 }
        }
        if case .success(let hit) = raycaster.candidateRaycast(normalizedImagePoint: CGPoint(x: center.x, y: 1 - center.y)) {
            stats.unflippedCenterCheckMeters.add(Double(simd_distance(TrueFloorShift.ventSearch(position: hit.position, shiftMeters: floorShift), observedCenter)))
        }
    }

    func publish(for room: RoomKey) {
        let published = memory[room.roomID]?.published ?? []
        if currentRoom == room, published != stableCandidates {
            stableCandidates = published
            saveSchedule.markChanged()
        }
        diagnostics?.hvacCandidateCount = published.count
        if saveSchedule.shouldSave(now: ProcessInfo.processInfo.systemUptime) {
            saveCandidates(of: room)
        }
    }

    func recordLookTime(classify: Double, featurePrint: Double) {
        stats.classifyMilliseconds.add(classify)
        stats.featurePrintMilliseconds.add(featurePrint)
    }

    func recordSave(succeeded: Bool) {
        if succeeded {
            stats.savesSucceeded += 1
        } else {
            stats.savesFailed += 1
            saveSchedule.markSaveFailed()
        }
    }

    private func fail(with error: any Error) {
        AppLog.hvac.error("HVAC detection stopped after an error: \(String(describing: error), privacy: .public)")
        stop()
        lastError = HVACCandidateText.detectionStoppedMessage
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }
}
