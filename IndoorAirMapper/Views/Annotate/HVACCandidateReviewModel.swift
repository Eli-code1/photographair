import Foundation
import IndoorAirMapperCore
import Observation

/// State of the HVAC candidate review screen (spec §34 to §36). The decisions (which candidates,
/// in which section, with which texts) are made by `HVACCandidateListBuilder` in the package.
@MainActor
@Observable
final class HVACCandidateReviewModel {
    enum LoadState: Equatable {
        case loading, loaded, failed
    }

    let projectID: UUID
    let roomID: UUID
    private(set) var state: LoadState = .loading
    private(set) var list = HVACCandidateList(likely: [], lessLikely: [])
    /// The room's scan-alignment.json does not allow placing: the room model may not line up with
    /// the camera view, or it could not be checked, and the user has not chosen to continue.
    private(set) var alignmentWarningIsShown = false
    /// Confirm is enabled exactly when the room's alignment document allows placing.
    private(set) var confirmIsBlocked = true
    /// The candidate whose confirm or reject is being saved, so its buttons cannot be tapped twice.
    private(set) var savingCandidateID: UUID?
    /// Bug hunt 9: counts every Vent, Not a Vent and Bring Back, so a refresh that read the list before one of them
    /// does not put back a row that was just answered.
    @ObservationIgnored private var answersGiven = 0
    /// Review 2, M3: a refresh was dropped while an answer was saved; it runs once when the answer is done.
    @ObservationIgnored private var refreshWanted = false

    /// Review 3, N6: false while the screen that shows this list is closed or the position check runs (the view sets it
    /// from its own gates). A wanted refresh then waits, still wanted, for the screen's next load or refresh, so a
    /// refresh never keeps marked vents behind the screen's back. True by default, for screens without such gates.
    @ObservationIgnored var refreshAllowed = true

    private func refreshIfWanted() {
        guard refreshWanted, refreshAllowed else { return }
        refreshWanted = false
        Task { await refreshCandidates() }
    }
    var errorMessage: String?
    /// Thumbnails by candidate. A candidate missing here has none (older data).
    private(set) var pictures: [UUID: HVACCandidatePicture] = [:]
    /// The room model, for "Show in Room". Nil when the room has none.
    private(set) var geometry: RoomGeometry?
    /// The room's saved annotations, shown in the 3D view for orientation.
    private(set) var annotations: RoomAnnotations
    /// Bumped whenever the list changes, so a 3D view rebuilds its candidate markers.
    private(set) var revision = 0
    /// Task 30: doors and windows drawn in their current state.
    private(set) var openings = RoomOpenings.empty
    /// Task 58: what the X dismissed during the scan, listed in a folded group with "Bring Back".
    private(set) var dismissedCandidates: [HVACCandidate] = []
    /// Task 66: the outlines tapped as vents during the scan, stored at the tap.
    private(set) var scanMarks: [HVACScanMark] = []

    /// Task 66: "Marked during the scan (N)" at the top, and the list without those rows.
    var markedGroup: HVACMarkedGroup { HVACScanMarks.group(list, marks: scanMarks) }

    /// Task b107: the vents kept for the room's newest scan, for "Vents Kept" on the scan-finished
    /// screen. Read from the saved vents, so it holds whoever saved them, and it changes as the
    /// person taps Vent (`confirm` reloads `annotations`). Fix round 1: every vent kept since the scan
    /// ended, plus the vents tapped during the scan that wait while placing waits (their rows of
    /// `markedGroup`; a saved mark has no row any more, so nothing counts twice).
    var keptDuringThisScan: Int {
        ScanCompletionVents.keptCount(annotations: annotations, scanCompletedAt: roomScanCompletedAt, waitingToBeKept: markedGroup.marked.count)
    }

    // MARK: - Task 19 additions (vent type suggestion)
    /// What the confirm sheet shows for one candidate. Kept here, outside the sheet's content, so
    /// the sheet only reads plain values it is handed.
    struct SuggestionState: Equatable {
        var features: VentFeatureSummary?
        var suggestion: VentTypeSuggestion?
        var isLoading: Bool
    }
    private(set) var suggestionStates: [UUID: SuggestionState] = [:]
    @ObservationIgnored private let suggestions: VentTypeSuggestionService
    // MARK: - End Task 19 additions

    @ObservationIgnored private var spatialContext = RoomSpatialContext()
    /// Task 142: the level parts of the floor and the ceiling the mesh measured (level-points.json, the scan's numbers,
    /// as the candidates and the model moved into the scan's frame are), for the room rules. Nil without a file.
    @ObservationIgnored private var levels: RoomLevelParts?

    /// Task 142, fix round 1 (review 1, M1): the heights a candidate was scored with in the list (its own floor and
    /// ceiling in an uneven room), for the facts its answer records.
    private func context(for candidate: HVACCandidate) -> RoomSpatialContext {
        HVACCandidateRoomRules(geometry: geometry, levels: levels)?.scoringContext(for: candidate, otherwise: spatialContext) ?? spatialContext
    }
    /// Task 33: the fixed table plus what was learned from the user's answers.
    @ObservationIgnored private var scorer = HVACCandidateScorer()
    /// Task 33: the scan the room's positions belong to. Rejections of another scan are not compared.
    @ObservationIgnored private var roomScanCompletedAt: Date?
    @ObservationIgnored private let answers: HVACAnswerRecorder
    /// Numbers stay with their candidate while the screen is open (Task 18).
    @ObservationIgnored private var numbering = HVACCandidateNumbering()
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let pipeline: HVACDetectionPipeline
    @ObservationIgnored private let diagnostics: DiagnosticsModel
    @ObservationIgnored private let editor: AnnotationEditor
    @ObservationIgnored private let gate: ScanAlignmentGate

    /// Pass the editor of a screen that is open for the same room at the same time (AnnotateView).
    /// Two editors for one room would each keep their own copy of the annotations, and the next
    /// save of one would drop what the other added (spec §94: one editor per open room).
    @ObservationIgnored private let confirmGate: CandidateConfirmGate?

    /// `confirmGate`: from the live AR screen, refuses a confirm while the iPad's position in the
    /// room is not verified at that moment. Opened elsewhere it is nil and the stored alignment
    /// document decides, as the candidate positions were measured during detection.
    init(projectID: UUID, roomID: UUID, environment: AppEnvironment, editor: AnnotationEditor? = nil, confirmGate: CandidateConfirmGate? = nil) {
        self.confirmGate = confirmGate
        self.projectID = projectID
        self.roomID = roomID
        store = environment.projectStore
        pipeline = environment.hvacPipeline
        diagnostics = environment.diagnostics
        annotations = RoomAnnotations(roomID: roomID)
        suggestions = environment.ventTypeSuggestions
        answers = HVACAnswerRecorder(environment: environment)
        self.editor = editor ?? AnnotationEditor(store: environment.projectStore, projectID: projectID, roomID: roomID)
        gate = ScanAlignmentGate(
            store: environment.projectStore,
            sessionManager: environment.arSessionManager,
            sampler: RaycastService(sessionManager: environment.arSessionManager)
        )
    }

    /// Set when detection stopped after an error in this room during this session.
    var detectionError: String? {
        pipeline.currentRoom?.roomID == roomID ? pipeline.lastError : nil
    }

    func load() async {
        AppLog.step("candidate list opened")
        do {
            let candidates = try await pipeline.loadCandidates(projectID: projectID, roomID: roomID)
            // What the room already resolved, so no candidate there is offered again.
            annotations = try await editor.load()
            // Without geometry every location reads "Location unknown", which is honest. Task 133: the candidates come
            // from the camera, so the rules judge them against the model in the scan's frame, as the vent search does.
            geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
            let alignment = await loadAlignment()
            spatialContext = geometry?.spatialContext ?? RoomSpatialContext()
            levels = await LevelPointsFiles.readParts(store: store, projectID: projectID, roomID: roomID)
            // The same model for the doors and windows, so the room shown with the candidates is in one frame (their
            // names go by their order around the room, which the move keeps).
            openings = await RoomOpeningsLoader.load(store: store, projectID: projectID, roomID: roomID, geometry: geometry, annotations: annotations)
            scorer = HVACCandidateScorer(answers: await answers.loadModel())
            roomScanCompletedAt = (try? await store.loadRoom(projectID: projectID, roomID: roomID))?.scanCompletedAt
            // Task 40: the facts of each candidate's picture count in its score.
            let sources = await pipeline.thumbnailSources(projectID: projectID, roomID: roomID)
            dismissedCandidates = await pipeline.dismissedCandidates(projectID: projectID, roomID: roomID)
            scanMarks = await HVACScanMarkStore.marks(store: store, projectID: projectID, roomID: roomID)
            let tappedSetAside = await pipeline.markedSetAside(markedIDs, projectID: projectID, roomID: roomID)
            list = buildList(HVACCandidate.addingThumbnailFacts(to: candidates + tappedSetAside, from: sources.values.map(\.info)))
            revision += 1
            // Task 66: the reasons are not on the user's screens; they stay in the recorder.
            for row in rows {
                AppLog.record("hvac", "candidate reasons candidate=\(row.id.uuidString.prefix(8)) level=\(row.score.level.rawValue) reasons=\(HVACCandidateReasonsText.reasons(row))")
            }
            await loadPictures()
            // A room without scan-alignment.json never allows placing (docs/AR-SESSION-RULES.md
            // rule 5), and a confirmed candidate is a placed annotation.
            let allowsPlacement = alignment?.allowsPlacement ?? false
            alignmentWarningIsShown = !allowsPlacement && !candidates.isEmpty
            confirmIsBlocked = !allowsPlacement
            state = .loaded
            await keepMarkedAsTheyWere()
        } catch {
            AppLog.hvac.error("HVAC candidates could not be loaded: \(String(describing: error), privacy: .public)")
            state = .failed
        }
    }

    /// Task b85: the scan-finished screen, as new candidates arrive from the search. The list, the
    /// marks and the pictures are read again; the room's alignment was settled by `load`, so it is
    /// not checked again here (the scan flow runs its own check on that screen).
    func refreshCandidates() async {
        guard state == .loaded else { return }
        guard savingCandidateID == nil else {
            refreshWanted = true
            return
        }
        let answeredBefore = answersGiven
        do {
            let candidates = try await pipeline.loadCandidates(projectID: projectID, roomID: roomID)
            // Read from the file again, so a save here never writes an older copy of the room.
            let loaded = try await editor.load()
            let sources = await pipeline.thumbnailSources(projectID: projectID, roomID: roomID)
            let dismissed = await pipeline.dismissedCandidates(projectID: projectID, roomID: roomID)
            let marks = await HVACScanMarkStore.marks(store: store, projectID: projectID, roomID: roomID)
            let tappedSetAside = await pipeline.markedSetAside(markedIDs, projectID: projectID, roomID: roomID)
            // Bug hunt 9: an answer given while this read ran makes it stale; the next refresh reads again.
            guard savingCandidateID == nil, answersGiven == answeredBefore else {
                refreshWanted = true
                if savingCandidateID == nil { refreshIfWanted() }
                return
            }
            annotations = loaded
            dismissedCandidates = dismissed
            scanMarks = marks
            let next = buildList(HVACCandidate.addingThumbnailFacts(to: candidates + tappedSetAside, from: sources.values.map(\.info)))
            guard next != list else { return }
            list = next
            revision += 1
            await loadPictures()
            await keepMarkedAsTheyWere()
        } catch {
            AppLog.hvac.error("HVAC candidates could not be read again: \(String(describing: error), privacy: .public)")
        }
    }

    /// Task b85, ruling 2: a vent the person confirmed during the scan (a tapped outline) is saved
    /// as it was, with no question here or on the scan-finished screen. The answer given in the
    /// chooser during the scan sets its type; without one the type stays unknown and its air
    /// question waits in the Vents tab of Review in 3D. While the room's alignment does not allow
    /// placing, the marks wait (as every Vent button does) and are saved on a later load. Task 86: no longer; a
    /// tapped vent is saved while placing waits (`HVACScanMarks.maySave`), so Review in 3D shows it.
    private func keepMarkedAsTheyWere() async {
        guard savingCandidateID == nil else { return }
        // On the camera screen a save needs the iPad's place confirmed now; until then the marks
        // wait quietly (no alert for a save nobody asked for) and are kept on a later load.
        if let confirmGate, confirmGate.refusal(confirmGate.token()) != nil { return }
        for kept in HVACScanMarks.keptAsTheyWere(list, marks: scanMarks) {
            AppLog.record("hvac", "marked vent kept as it was candidate=\(kept.row.id.uuidString.prefix(8)) answer=\(kept.airAnswer?.rawValue ?? "none") type=\(kept.type.rawValue)")
            // Bug hunt 10: an answer given in the chooser during the scan is recorded as given then.
            _ = await confirm(kept.row, type: kept.type, airAnswer: kept.airAnswer, direction: .none, shownSuggestion: nil, answeredDuringScan: kept.airAnswer != nil)
        }
    }

    func suggestionState(for candidateID: UUID) -> SuggestionState {
        suggestionStates[candidateID] ?? SuggestionState(features: nil, suggestion: nil, isLoading: false)
    }

    /// Called when the confirm sheet opens. Measured features come from the candidate and the
    /// room; image features from the candidate's saved picture, cropped to the rectangle. The
    /// service caches per candidate, so reopening the sheet does not ask again. Never blocks
    /// choosing or saving: the sheet works the same while this runs.
    func loadSuggestion(for row: HVACCandidateRow) async {
        if let existing = suggestionStates[row.id], existing.isLoading || existing.suggestion != nil { return }
        suggestionStates[row.id] = SuggestionState(features: nil, suggestion: nil, isLoading: true)
        let image: VentImageFeatures
        if let picture = pictures[row.id] {
            image = await VentImageFeatureExtractor.features(fromJPEG: picture.jpegData, normalizedCorners: picture.corners, displayRotationDegrees: picture.rotationDegrees)
        } else {
            image = .empty
        }
        let features = VentFeatureSummary(
            candidate: row.candidate, score: row.score, context: context(for: row.candidate),
            savedVents: annotations.hvac, imageLabels: image.labels, recognizedText: image.recognizedText
        )
        let suggestion = await suggestions.suggestion(for: row.id, features: features)
        suggestionStates[row.id] = SuggestionState(features: features, suggestion: suggestion, isLoading: false)
    }

    /// Returns true when the HVAC feature was saved. `shownSuggestion` is the suggestion that was
    /// on screen when Save was tapped; it is recorded with the type the person saved.
    func confirm(_ row: HVACCandidateRow, type: HVACType, airAnswer: VentAirAnswer? = nil, direction: VentDirectionStoredValues, shownSuggestion: VentTypeSuggestion? = nil, answeredDuringScan: Bool = false) async -> Bool {
        let isMarked = scanMarks.contains { $0.candidateID == row.id }
        guard HVACScanMarks.maySave(isMarkedDuringScan: isMarked, placingAllowed: !confirmIsBlocked),
              savingCandidateID == nil, row.rejectedBefore == nil else { return false }
        AppLog.step("candidate confirmed")
        // The tap on Confirm is the moment of "aiming": its token must still hold at the write.
        let token = confirmGate?.token()
        if let confirmGate, let refusal = confirmGate.refusal(token) {
            errorMessage = refusal
            return false
        }
        savingCandidateID = row.id
        answersGiven += 1
        defer { savingCandidateID = nil; refreshIfWanted() }
        // Bug hunt 9: a candidate a vent was already saved from is not saved again (a stale row, a second tap).
        if let already = await editor.current.ventSaved(fromCandidate: row.id) {
            AppLog.record("hvac", "candidate already saved candidate=\(row.id.uuidString.prefix(8)) vent=\(already.id.uuidString.prefix(8))")
            await removeFromList(row.id)
            return false
        }
        let now = Date()
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(HVACCandidateSeeder.forceConfirmFailureArgument) {
                throw PersistenceError.writeFailed(file: "annotations.json", reason: "forced for a UI test")
            }
            await confirmGate?.debugBeforeWrite?()
            #endif
            // Checked again right before the write, as the placement forms do.
            if let confirmGate, let refusal = confirmGate.refusal(token) {
                errorMessage = refusal
                return false
            }
            // One save: the way the air blows is part of the confirm (spec §41 applies it to supplies only).
            let blowing = direction.forType(type)
            _ = try await editor.confirmCandidate(
                row.candidate,
                score: row.score,
                type: type,
                dischargePattern: blowing.dischargePattern,
                direction: blowing.direction,
                blowsBothWays: blowing.blowsBothWays,
                // The picture stays with the vent as its reference picture (a room photo, category hvac).
                referencePhoto: pictures[row.id].map { HVACReferencePhoto(data: $0.jpegData, fileExtension: "jpg") },
                typeSuggestion: shownSuggestion.map { VentTypeSuggestionRecord(suggestion: $0, chosenType: type, suggestedAt: now) },
                airAnswer: airAnswer,
                // Task 66: a vent saved from an outline tapped during the scan says so.
                markedDuringScan: scanMarks.contains { $0.candidateID == row.id },
                now: now
            )
            diagnostics.recordSave(succeeded: true, what: "HVAC feature")
        } catch {
            AppLog.hvac.error("Confirming an HVAC candidate failed: \(String(describing: error), privacy: .public)")
            diagnostics.recordSave(succeeded: false, what: "HVAC feature")
            errorMessage = HVACCandidateText.saveFailedMessage
            return false
        }
        let entry = HVACAnswerEntryBuilder.confirmed(row.candidate, score: row.score, type: type, context: context(for: row.candidate), projectID: projectID, roomID: roomID, date: now, duringScan: answeredDuringScan)
        // Task 62: before the candidate's own picture goes away with it.
        await pipeline.keepAnsweredPicture(of: entry)
        await pipeline.resolve(row, as: .confirmed(type), projectID: projectID, roomID: roomID, at: now)
        await answers.record(entry)
        await removeFromList(row.id)
        await unmark(row.id)
        return true
    }

    /// A mark leaves once its candidate is saved or rejected.
    private func unmark(_ candidateID: UUID) async {
        guard scanMarks.contains(where: { $0.candidateID == candidateID }) else { return }
        await HVACScanMarkStore.set(candidateID, marked: false, store: store, projectID: projectID, roomID: roomID)
        scanMarks = await HVACScanMarkStore.marks(store: store, projectID: projectID, roomID: roomID)
    }

    /// Returns true when the rejection was saved.
    @discardableResult
    func reject(_ row: HVACCandidateRow) async -> Bool {
        guard savingCandidateID == nil, row.rejectedBefore == nil else { return false }
        savingCandidateID = row.id
        answersGiven += 1
        defer { savingCandidateID = nil; refreshIfWanted() }
        let now = Date()
        // Task b119: the row keeps its place and its picture, crossed out.
        let picture = pictures[row.id]
        rejectedInPlace.remember(row.id, in: list)
        do {
            try await editor.rejectCandidate(row.candidate, now: now)
            diagnostics.recordSave(succeeded: true, what: "rejected HVAC candidate")
        } catch {
            AppLog.hvac.error("Rejecting an HVAC candidate failed: \(String(describing: error), privacy: .public)")
            diagnostics.recordSave(succeeded: false, what: "rejected HVAC candidate")
            errorMessage = HVACCandidateText.saveFailedMessage
            rejectedInPlace.forget(row.id)
            return false
        }
        let entry = HVACAnswerEntryBuilder.rejected(row.candidate, score: row.score, context: context(for: row.candidate), projectID: projectID, roomID: roomID, date: now)
        // Task 62: before the candidate's own picture goes away with it.
        await pipeline.keepAnsweredPicture(of: entry)
        await pipeline.resolve(row, as: .rejected, projectID: projectID, roomID: roomID, at: now)
        await answers.record(entry)
        await removeFromList(row.id)
        if let picture { pictures[row.id] = picture }
        await unmark(row.id)
        return true
    }

    /// Task 33, "Bring Back": takes back the rejection, so the thing is offered again. The answer
    /// "rejected" stays in the answers file (it is only ever added to).
    @discardableResult
    func bringBack(_ row: HVACCandidateRow) async -> Bool {
        guard savingCandidateID == nil, let rejectionID = row.rejectedBefore else { return false }
        savingCandidateID = row.id
        answersGiven += 1
        defer { savingCandidateID = nil; refreshIfWanted() }
        var candidate: HVACCandidate
        do {
            candidate = try await editor.restoreRejectedCandidate(id: rejectionID) ?? row.candidate
            diagnostics.recordSave(succeeded: true, what: "restored HVAC candidate")
        } catch {
            AppLog.hvac.error("Bringing back an HVAC candidate failed: \(String(describing: error), privacy: .public)")
            diagnostics.recordSave(succeeded: false, what: "restored HVAC candidate")
            errorMessage = HVACCandidateText.saveFailedMessage
            return false
        }
        // Review of task 91, finding 7: the file says it was brought back, so every later opening offers it too.
        candidate.broughtBack = true
        await pipeline.bringBack(candidate, projectID: projectID, roomID: roomID)
        // Task 33b: the rejection stays in the answers file, and this entry takes it back.
        await answers.record(HVACAnswerEntryBuilder.rejectionTakenBack(
            rejected: HVACAnswerEntryBuilder.facts(of: candidate, surface: row.score.surfaceContext, context: context(for: candidate)),
            candidateID: candidate.id, projectID: projectID, roomID: roomID, date: Date()
        ))
        annotations = await editor.current
        rejectedInPlace.forget(row.id)
        broughtBackIDs.insert(candidate.id)
        let others = rows.map(\.candidate).filter { $0.id != row.id }
        list = buildList(others + [candidate])
        revision += 1
        return true
    }

    /// Task 58, "Bring Back" in the group "Dismissed during the scan": the candidate is offered
    /// again, its spot is no longer suppressed, and the rejection given with the X leaves the
    /// answers file. Nothing was written to annotations.json for it, so nothing is restored there.
    @discardableResult
    func bringBackDismissed(_ row: HVACCandidateRow) async -> Bool {
        guard savingCandidateID == nil, dismissedCandidates.contains(where: { $0.id == row.id }) else { return false }
        savingCandidateID = row.id
        answersGiven += 1
        defer { savingCandidateID = nil; refreshIfWanted() }
        await pipeline.bringBackDismissed(row.candidate, projectID: projectID, roomID: roomID)
        await answers.removeRejectionDuringScan(of: row.id)
        broughtBackIDs.insert(row.id)
        var candidates = rows.map(\.candidate)
        HVACDismissedCandidates.bringBack(row.id, from: &dismissedCandidates, into: &candidates)
        list = buildList(candidates)
        revision += 1
        await loadPictures()
        return true
    }

    private func buildList(_ candidates: [HVACCandidate]) -> HVACCandidateList {
        // Task 89: Apple's rectangle search alone offers nothing; what the vent model saw and what was tapped are listed.
        HVACCandidateListBuilder.build(
            candidates: HVACCandidateOffer.offered(candidates, marked: markedIDs, broughtBack: broughtBackIDs), context: spatialContext, annotations: annotations, geometry: geometry, levels: levels, numbering: &numbering,
            roomScanCompletedAt: roomScanCompletedAt, scorer: scorer, dismissedDuringScan: dismissedCandidates,
            marked: markedIDs
        ).keepingRejectedInPlace(rejectedInPlace)
    }

    /// Review of task 91, finding 7: the candidates brought back on this screen, offered whatever the vent model saw.
    @ObservationIgnored private var broughtBackIDs: Set<UUID> = []

    /// Task b119: the rows answered Not a Vent on this screen, kept at their place with their picture crossed out.
    private(set) var rejectedInPlace = HVACRejectedInPlace()

    /// Task b119: the candidates the person tapped during the scan, kept whatever the rules for offering say.
    private var markedIDs: Set<UUID> { Set(scanMarks.map(\.candidateID)) }

    /// Only the resolved candidate changes, so the list is rebuilt without it instead of read again.
    private func removeFromList(_ candidateID: UUID) async {
        let remaining = (list.likely + list.lessLikely).map(\.candidate).filter { $0.id != candidateID }
        annotations = await editor.current
        list = buildList(remaining)
        pictures[candidateID] = nil
        suggestionStates[candidateID] = nil
        revision += 1
    }

    /// Every listed candidate, in list order.
    var rows: [HVACCandidateRow] { list.likely + list.lessLikely }

    private func loadPictures() async {
        let sources = await pipeline.thumbnailSources(projectID: projectID, roomID: roomID)
        var loaded: [UUID: HVACCandidatePicture] = [:]
        for row in rows {
            guard let source = sources[row.id],
                  let picture = HVACCandidatePicture(candidateID: row.id, number: row.number, data: source.data, info: source.info) else { continue }
            loaded[row.id] = picture
        }
        // Task b119: a row answered Not a Vent here keeps the picture it had; its file went with the answer.
        for (id, picture) in pictures where loaded[id] == nil && rejectedInPlace.contains(id) {
            loaded[id] = picture
        }
        let missingRejectedRows = rows.filter { $0.rejectedBefore != nil && loaded[$0.id] == nil }
        if !missingRejectedRows.isEmpty,
           let directory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) {
            let rejectionIDs = Set(missingRejectedRows.compactMap(\.rejectedBefore))
            let rejections = annotations.rejectedHVACCandidates.filter { rejectionIDs.contains($0.id) }
            let saved = await Task.detached(priority: .utility) {
                HVACAnsweredPictures.rejectedPictures(matching: rejections, inRoomDirectory: directory)
            }.value
            for row in missingRejectedRows {
                guard let rejectionID = row.rejectedBefore, let picture = saved[rejectionID] else { continue }
                loaded[row.id] = HVACCandidatePicture(candidateID: row.id, number: row.number, data: picture.data, orientation: picture.orientation)
            }
        }
        pictures = loaded
    }

    /// Rule 5 of docs/AR-SESSION-RULES.md: `prepareForPlacement` runs a pending alignment check
    /// if this session can, and sets the session's placement lock. The stored document then
    /// decides Confirm. Nil when there is no readable document for this room, which never allows placing.
    private func loadAlignment() async -> ScanAlignmentDocument? {
        #if DEBUG
        if let seeded = HVACCandidateSeeder.alignmentDocuments[roomID] { return seeded }
        #endif
        await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
        return await gate.storedDocument(projectID: projectID, roomID: roomID)
    }
}

/// Set by the live AR screen: confirming a candidate there stores a vent position, so it needs
/// the verified frame. `token` is taken when Confirm is tapped, and `refusal` answers, with the
/// text to show, whether a vent may be stored for that token now. Opened elsewhere there is no
/// gate and the stored alignment document decides.
struct CandidateConfirmGate {
    let token: @MainActor () -> FrameGenerationToken?
    let refusal: @MainActor (FrameGenerationToken?) -> String?
    #if DEBUG
    /// Form harness only: runs between the first check and the write.
    var debugBeforeWrite: (@MainActor () async -> Void)?
    #endif
}
