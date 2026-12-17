import Foundation
import IndoorAirMapperCore
import simd

/// What the researcher decided about a candidate on the review screen.
enum HVACCandidateResolution: Equatable {
    case confirmed(HVACType)
    case rejected
}

/// hvac-candidates.json and the review screen's side of the pipeline.
extension HVACDetectionPipeline {
    /// Stable candidates this app session found for the room, nil when it found none there
    /// (for example after a restart). The review screen then reads hvac-candidates.json.
    func candidates(for roomID: UUID) -> [HVACCandidate]? {
        memory[roomID]?.published
    }

    /// Task 37: the candidates task 36 offers (what `HVACCandidateSelection` keeps, parts joined
    /// into one), for the outlines drawn in the camera picture. Empty when this session found none.
    func shownCandidates(for roomID: UUID) -> [HVACCandidate] {
        guard let roomMemory = memory[roomID] else { return [] }
        return HVACCandidateSelection.select(roomMemory.published, rules: roomMemory.rules, marked: roomMemory.marked).kept
    }

    /// Task 56, during the scan: the candidates task 36 offers, each with the facts of its picture
    /// as far as they are made yet (the look of task 52 once a save has judged the picture), and
    /// what is known of the room's floor and ceiling. Read 15 times a second, never stored.
    /// Task 60: and the tracked candidates that are not stable yet but that the trained detector
    /// says are likely (`HVACLikelyCandidateRule.earlyDetectorCandidates`), through the same room
    /// rules on their own, so the stable ones are selected and joined exactly as before. They are
    /// outlines only; the list after the scan offers the stable ones, as before.
    /// Task 115: and the hidden candidates in `including`, whose outline taps brought up (`hiddenScanCandidates`).
    func scanCandidates(for roomID: UUID, including broughtUp: Set<UUID> = []) -> (candidates: [HVACCandidate], context: RoomSpatialContext) {
        var shown = shownCandidates(for: roomID)
        if let roomMemory = memory[roomID] {
            // Task 65: not those of a vent that was confirmed or placed.
            let early = HVACConfirmedVentJoin.split(
                HVACLikelyCandidateRule.earlyDetectorCandidates(roomMemory.tracker.candidates), spots: roomMemory.ventSpots
            ).kept
            if !early.isEmpty {
                let ids = Set(shown.map(\.id))
                shown += HVACCandidateSelection.select(early, rules: roomMemory.rules).kept.filter { !ids.contains($0.id) }
            }
        }
        if !broughtUp.isEmpty {
            // Review minor 10: the pool narrowed to the brought-up ones first, so the selection works on those only.
            shown += hiddenScanCandidates(for: roomID, outlined: shown, only: broughtUp)
        }
        let infos = shown.compactMap { writtenThumbnailInfos[$0.id].map(withLook) }
        return (HVACCandidate.addingThumbnailFacts(to: shown, from: infos), memory[roomID]?.context ?? RoomSpatialContext())
    }

    /// Task 115: the candidates the scan keeps hidden that repeated taps may bring up, by the package's rule
    /// (`HVACHiddenCandidatePool`, review S5): not dismissed, outlined, rejected or of a saved vent; windows and doors
    /// kept out by the room model on a scan again, by RoomPlan's live room on a first one (`LiveRoomOpenings`, review
    /// S4), and with neither only what the vent model saw.
    /// Review 2, finding 1: `outlined` are the candidates themselves, so what folds into one of them stays out.
    func hiddenScanCandidates(for roomID: UUID, outlined: [HVACCandidate], only: Set<UUID>? = nil) -> [HVACCandidate] {
        explainedHiddenScanCandidates(for: roomID, outlined: outlined, only: only).kept
    }

    /// Task 136: the same pool, with why each candidate it leaves out is left out, for the recorder's line when taps
    /// found nothing.
    func explainedHiddenScanCandidates(for roomID: UUID, outlined: [HVACCandidate], only: Set<UUID>? = nil) -> HVACHiddenCandidatePool.Explained {
        guard let roomMemory = memory[roomID] else { return HVACHiddenCandidatePool.Explained(kept: [], leftOut: []) }
        return HVACHiddenCandidatePool.explained(
            carried: roomMemory.carried, tracked: roomMemory.tracker.candidates, dismissed: Set(roomMemory.dismissed.map(\.id)),
            outlined: outlined, ventSpots: roomMemory.ventSpots, rules: roomMemory.rules, liveOpenings: LiveRoomOpenings.current,
            broughtUp: roomMemory.broughtUpByTaps, only: only
        )
    }

    /// Task 115: taps brought up the candidate's outline. Kept for this session, so every copy of it says so; review
    /// S3: and held by the tracker for the rest of the capture (still tracking, so offered after the scan only if kept).
    func bringUpByTaps(_ id: UUID, roomID: UUID) {
        guard let room = currentRoom, room.roomID == roomID, var roomMemory = memory[roomID] else { return }
        roomMemory.broughtUpByTaps.insert(id)
        _ = roomMemory.tracker.hold(candidateID: id)
        memory[roomID] = roomMemory
    }

    /// Review of task 115, S3: the capture ended, so what taps brought up is no longer held.
    func releaseTapHolds(roomID: UUID) {
        guard var roomMemory = memory[roomID] else { return }
        roomMemory.tracker.releaseHolds()
        memory[roomID] = roomMemory
    }

    /// Task 60, fix round 1: a tap that marks an outline during the scan keeps its candidate: the
    /// tracker makes it stable from then on (`HVACCandidateTracker.markStable`), whatever its
    /// sightings, so it is published, saved, and offered after the scan with the marked ones.
    func markDuringScan(_ id: UUID, roomID: UUID) {
        guard let room = currentRoom, room.roomID == roomID, var roomMemory = memory[roomID] else { return }
        // Task b119: kept from the tap on, whatever the rules for offering say at the end.
        roomMemory.marked.insert(id)
        _ = roomMemory.tracker.markStable(candidateID: id)
        memory[roomID] = roomMemory
        publish(for: room)
    }

    /// Task b119: a mark taken back during the scan. The candidate stays as the tracker has it.
    func unmarkDuringScan(_ id: UUID, roomID: UUID) {
        guard var roomMemory = memory[roomID], roomMemory.marked.contains(id) else { return }
        roomMemory.marked.remove(id)
        memory[roomID] = roomMemory
    }

    /// Task b119: the candidates the person tapped that a save set aside. Files written before
    /// build 92 set such a candidate aside (the owner's basement, 2026-11-22); it is offered again from
    /// there. Empty while this session still holds the room's candidates.
    func markedSetAside(_ ids: Set<UUID>, projectID: UUID, roomID: UUID) async -> [HVACCandidate] {
        guard !ids.isEmpty, candidates(for: roomID) == nil,
              let document = try? await loadSavedDocument(of: RoomKey(projectID: projectID, roomID: roomID)) else { return [] }
        let listed = Set(document.candidates.map(\.id))
        return document.unshownCandidates.filter { ids.contains($0.id) && !listed.contains($0.id) }
    }

    /// Task 58, the X on an outline during the scan: the candidate is rejected as the list's Reject
    /// rejects it (the tracker lets it go, its spot is suppressed, an answer "rejected" is kept, now
    /// with `answeredDuringScan`), so it is not outlined again in this scan and is not offered after
    /// it. Its picture stays, and it is kept as dismissed, so "Bring Back" can offer it again.
    /// Nothing is written to annotations.json during the capture.
    func dismissDuringScan(_ candidate: HVACCandidate, roomID: UUID, context: RoomSpatialContext, at date: Date) async {
        guard let room = currentRoom, room.roomID == roomID, var roomMemory = memory[roomID] else { return }
        // Audit VENT-7: its parts and second sightings go with it. Review of task 96, M1: they are worked out while
        // the row is still listed, before it is taken out.
        HVACCandidateSelection.settle(
            candidate, list: roomMemory.published, rules: roomMemory.rules, marked: roomMemory.marked,
            takeOutRow: {
                _ = roomMemory.tracker.reject(candidateID: candidate.id, at: date)
                roomMemory.tracker.suppress(HVACResolvedSpot(candidate: candidate))
                roomMemory.carried.removeAll { $0.id == candidate.id }
            },
            takeOutSibling: { sibling in
                roomMemory.tracker.remove(candidateID: sibling.id)
                roomMemory.carried.removeAll { $0.id == sibling.id }
            }
        )
        if !roomMemory.dismissed.contains(where: { $0.id == candidate.id }) { roomMemory.dismissed.append(candidate) }
        memory[roomID] = roomMemory
        publish(for: room)
        saveCandidates(of: room)
        let score = HVACCandidateScorer().score(candidate, context: context)
        let entry = HVACAnswerEntryBuilder.rejected(candidate, score: score, context: context, projectID: room.projectID, roomID: roomID, date: date, duringScan: true)
        // Task 62: the picture stays while the candidate is dismissed, but not after the next scan.
        await keepAnsweredPicture(of: entry)
        switch await HVACAnswerRecording.record(entry, projectStore: store) {
        case .recorded: diagnostics?.recordAnswer(succeeded: true, outcome: .rejected)
        case .failed, .ventNotFound: diagnostics?.recordAnswer(succeeded: false, outcome: .rejected)
        case .noAnswerStore: break
        }
        await saveTask?.value
    }

    /// Stable candidates of the room: from this session's memory if there is any, else from the file.
    /// Task 33: every candidate the app knows for the room, of any status: those of this
    /// session's detection (also never shown ones) and the saved ones. A candidate that was seen
    /// but never stable is known only while the app runs since it was seen.
    func allKnownCandidates(projectID: UUID, roomID: UUID) async -> [HVACCandidate] {
        var result: [HVACCandidate] = []
        if let roomMemory = memory[roomID] {
            result = roomMemory.carried + roomMemory.tracker.candidates + roomMemory.carriedUnshown
        }
        let saved = (try? await loadSavedCandidates(of: RoomKey(projectID: projectID, roomID: roomID))) ?? nil
        for candidate in saved ?? [] where !result.contains(where: { $0.id == candidate.id }) {
            result.append(candidate)
        }
        return result
    }

    /// Task 33, "Bring Back": the candidate is offered again. It is carried in memory and saved
    /// with the room's candidates, as a candidate found earlier would be.
    func bringBack(_ candidate: HVACCandidate, projectID: UUID, roomID: UUID) async {
        let room = RoomKey(projectID: projectID, roomID: roomID)
        if var roomMemory = memory[roomID] {
            if !roomMemory.published.contains(where: { $0.id == candidate.id }) {
                roomMemory.carried.append(candidate)
            }
            memory[roomID] = roomMemory
            publish(for: room)
            saveCandidates(of: room)
        } else {
            do {
                let saved = try await loadSavedDocument(of: room)
                var candidates = saved?.candidates ?? []
                if !candidates.contains(where: { $0.id == candidate.id }) { candidates.append(candidate) }
                enqueueSave(candidates, thumbnails: saved?.thumbnails ?? [], unshown: saved?.unshownCandidates ?? [], dismissed: saved?.dismissedDuringScan ?? [], of: room)
            } catch {
                AppLog.hvac.error("hvac-candidates.json could not be read to bring a candidate back: \(String(describing: error), privacy: .public)")
            }
        }
        await saveTask?.value
    }

    /// Task 58: what the X dismissed during the scan, from this session's memory or from the file.
    func dismissedCandidates(projectID: UUID, roomID: UUID) async -> [HVACCandidate] {
        if let roomMemory = memory[roomID] { return roomMemory.dismissed }
        return ((try? await loadSavedDocument(of: RoomKey(projectID: projectID, roomID: roomID))) ?? nil)?.dismissedDuringScan ?? []
    }

    /// Task 58, "Bring Back" of a candidate dismissed during the scan: it is offered again (carried,
    /// as a candidate found earlier), its spot is no longer suppressed, and the file says so.
    func bringBackDismissed(_ candidate: HVACCandidate, projectID: UUID, roomID: UUID) async {
        let room = RoomKey(projectID: projectID, roomID: roomID)
        if var roomMemory = memory[roomID] {
            var carried = roomMemory.carried
            HVACDismissedCandidates.bringBack(candidate.id, from: &roomMemory.dismissed, into: &carried)
            // Audit VENT-14: every spot the X suppressed for this thing, also the mean of a register joined from parts.
            roomMemory.tracker.liftSuppression(of: candidate)
            if !roomMemory.tracker.stableCandidates.contains(where: { $0.id == candidate.id }) { roomMemory.carried = carried }
            memory[roomID] = roomMemory
            publish(for: room)
            saveCandidates(of: room)
        } else {
            do {
                let saved = try await loadSavedDocument(of: room)
                var candidates = saved?.candidates ?? []
                var dismissed = saved?.dismissedDuringScan ?? []
                HVACDismissedCandidates.bringBack(candidate.id, from: &dismissed, into: &candidates)
                enqueueSave(candidates, thumbnails: saved?.thumbnails ?? [], unshown: saved?.unshownCandidates ?? [], dismissed: dismissed, of: room)
            } catch {
                AppLog.hvac.error("hvac-candidates.json could not be read to bring a dismissed candidate back: \(String(describing: error), privacy: .public)")
            }
        }
        await saveTask?.value
    }

    func loadCandidates(projectID: UUID, roomID: UUID) async throws -> [HVACCandidate] {
        if let inMemory = candidates(for: roomID) { return inMemory }
        return try await loadSavedCandidates(of: RoomKey(projectID: projectID, roomID: roomID)) ?? []
    }

    /// Nil when the file does not exist (or the store has no files, like the in-memory store).
    func loadSavedCandidates(of room: RoomKey) async throws -> [HVACCandidate]? {
        try await loadSavedDocument(of: room)?.candidates
    }

    func loadSavedDocument(of room: RoomKey) async throws -> HVACCandidatesDocument? {
        guard let url = await store.artifactURL(.hvacCandidates, projectID: room.projectID, roomID: room.roomID) else { return nil }
        let data = try Data(contentsOf: url)
        let document = try HVACCandidatesDocument.decode(from: data)
        // A file copied from another room must not show up here.
        guard document.roomID == room.roomID else { return HVACCandidatesDocument(roomID: room.roomID, candidates: []) }
        // Review of task 91, finding 7: what is marked brought back on disk, for the writes that follow.
        broughtBackOnDisk[room.roomID, default: []].formUnion(HVACBroughtBack.flaggedIDs(in: document))
        return document
    }

    /// Call after the annotation change was saved. Removes the candidate from memory and from
    /// hvac-candidates.json, remembers a rejected spot in the tracker, and saves the training
    /// sample when that is switched on. Failures here are logged: the annotation is already saved.
    func resolve(_ row: HVACCandidateRow, as resolution: HVACCandidateResolution, projectID: UUID, roomID: UUID, at date: Date) async {
        let room = RoomKey(projectID: projectID, roomID: roomID)
        let candidateID = row.candidate.id
        await saveTrainingSample(for: row, resolution: resolution, room: room, at: date)
        if currentRoom == room {
            thumbnails.removeCrop(for: candidateID)
            thumbnailLedger.forget(candidateID)
            writtenThumbnailInfos[candidateID] = nil
        }

        if var roomMemory = memory[roomID] {
            // Audit VENT-7: the candidates the list folded into this row are settled with it. Review of task 96, M1:
            // they are worked out while the row is still listed, before it is taken out.
            HVACCandidateSelection.settle(
                row.candidate, list: roomMemory.published, rules: roomMemory.rules, marked: roomMemory.marked,
                takeOutRow: {
                    switch resolution {
                    case .confirmed:
                        roomMemory.tracker.remove(candidateID: candidateID)
                        // Task 65: the listed candidates near it are joined with the confirmed vent.
                        roomMemory.ventSpots.append(HVACResolvedSpot(candidate: row.candidate))
                    case .rejected: _ = roomMemory.tracker.reject(candidateID: candidateID, at: date)
                    }
                    // A candidate carried over from the file was never tracked by this tracker, so its
                    // spot is suppressed explicitly. For a tracked one this repeats what remove/reject did.
                    roomMemory.tracker.suppress(HVACResolvedSpot(candidate: row.candidate))
                    roomMemory.carried.removeAll { $0.id == candidateID }
                },
                takeOutSibling: { sibling in
                    roomMemory.tracker.remove(candidateID: sibling.id)
                    roomMemory.carried.removeAll { $0.id == sibling.id }
                }
            )
            roomMemory.carriedThumbnails.removeAll { $0.candidateID == candidateID }
            memory[roomID] = roomMemory
            publish(for: room)
            // Saved now, not on the throttle: a restart must not bring the candidate back.
            saveCandidates(of: room)
            enqueueThumbnailCleanup(of: room, keeping: Set((roomMemory.published + roomMemory.carriedUnshown + roomMemory.dismissed).map(\.id)))
        } else {
            do {
                let saved = try await loadSavedDocument(of: room)
                let remaining = (saved?.candidates ?? []).filter { $0.id != candidateID }
                let infos = (saved?.thumbnails ?? []).filter { $0.candidateID != candidateID }
                let dismissed = saved?.dismissedDuringScan ?? []
                enqueueSave(remaining, thumbnails: infos, unshown: saved?.unshownCandidates ?? [], dismissed: dismissed, of: room)
                enqueueThumbnailCleanup(of: room, keeping: Set((remaining + (saved?.unshownCandidates ?? []) + dismissed).map(\.id)))
            } catch {
                AppLog.hvac.error("hvac-candidates.json could not be read to remove a candidate: \(String(describing: error), privacy: .public)")
            }
        }
        await saveTask?.value
    }

    /// Saves the stable candidates the room has in memory, with their thumbnails: the images that
    /// are new or better since the last successful write go first, then the list that describes
    /// them. The list names only pictures whose write succeeded. Runs in the save chain, so an
    /// older list can never overwrite a newer one.
    ///
    /// If the app is killed between the picture write and the list write, a picture can be left
    /// on disk that no list names. It is removed with the next scan of the room or with the room;
    /// it never leaves the iPad (the export does not copy candidate-thumbnails/).
    func saveCandidates(of room: RoomKey) {
        let previous = saveTask
        saveTask = Task { [weak self] in
            await previous?.value
            await self?.performCandidateSave(of: room)
        }
    }

    private func performCandidateSave(of room: RoomKey) async {
        guard let roomMemory = memory[room.roomID] else {
            await writeDocument([], thumbnails: [], of: room)
            return
        }
        var images: [(candidateID: UUID, data: Data)] = []
        var pending: [UUID: HVACCandidateThumbnailInfo] = [:]
        var qualities: [UUID: Float] = [:]
        if currentRoom == room {
            for candidate in roomMemory.published {
                guard let thumbnail = thumbnails.crop(for: candidate.id),
                      thumbnailLedger.needsWrite(candidate.id, quality: thumbnail.visionConfidence) else { continue }
                images.append((candidate.id, thumbnail.jpeg))
                pending[candidate.id] = thumbnail.info(candidateID: candidate.id)
                qualities[candidate.id] = thumbnail.visionConfidence
            }
        }
        // Task 41: a picture that is saved for the first time, or replaced by a better one, gets its
        // look now, once, off the main thread.
        await makeLooks(for: images.compactMap { image in qualities[image.candidateID].map { (image.candidateID, $0, image.data) } })
        pending = pending.mapValues(withLook)
        let written = await HVACThumbnailWriter.write(images, store: store, projectID: room.projectID, roomID: room.roomID)
        if written.count < images.count {
            // Counts only: a thumbnail is a camera image of the room and is never logged.
            AppLog.hvac.error("\(images.count - written.count, privacy: .public) candidate thumbnails could not be saved, they are tried again with the next save")
        }
        for id in written {
            if let quality = qualities[id] { thumbnailLedger.recordWritten(id, quality: quality) }
            writtenThumbnailInfos[id] = pending[id]
        }
        // Task 40: during a new scan the room model is saved only when the scan ends, after the
        // detection started. Until it exists the rules are looked for again at every save, so the
        // file sets aside what the list sets aside.
        // Task 133: in the scan's frame, as the candidates are. Rules built before the end of the scan wrote
        // scan-alignment.json (the model is saved first) are built again once it is there.
        // Task 142, fix round 2 (review 2, M-c): and once the floor and ceiling parts are saved, which happens in the
        // background after the scan.
        var levels: RoomLevelParts?
        var partsAreNew = false
        if let kept = memory[room.roomID] {
            let alignmentIsNew = CameraRoomModel.readsAgain(hasKept: kept.rules != nil, keptWithTheAlignment: kept.rulesHaveTheAlignment)
            if !kept.rulesHaveTheParts || alignmentIsNew {
                levels = await LevelPointsFiles.readParts(store: store, projectID: room.projectID, roomID: room.roomID)
                partsAreNew = !kept.rulesHaveTheParts && levels != nil
            }
        }
        if let kept = memory[room.roomID],
           CameraRoomModel.readsAgain(hasKept: kept.rules != nil, keptWithTheAlignment: kept.rulesHaveTheAlignment) || partsAreNew,
           let reading = try? await store.readCameraRoomModel(projectID: room.projectID, roomID: room.roomID),
           let rules = HVACCandidateRoomRules(geometry: reading.geometry, levels: levels) {
            memory[room.roomID]?.rules = rules
            memory[room.roomID]?.rulesHaveTheAlignment = reading.alignmentWasRead
            memory[room.roomID]?.rulesHaveTheParts = rules.hasLevelParts
            if reading.alignmentWasRead, kept.rules != nil {
                AppLog.record("hvac", "vent search room rules read again with the scan's alignment room=\(room.roomID.uuidString)")
            }
        }
        // Task 65: vents placed by hand count too; the annotations say where every saved vent is.
        refreshVentCenters(of: room, from: try? await store.loadAnnotationsInTheScanFrame(projectID: room.projectID, roomID: room.roomID))
        // Read again after the writes: the list may have changed meanwhile.
        let current = memory[room.roomID] ?? roomMemory
        // Task 36: candidates the rules set aside, and those the tracker lets go (stale, capped),
        // stay known as seen but not shown. Their pictures stay too: a vent added by hand there
        // can use them.
        let contents = current.fileContents
        // Bug hunt 8: each candidate's picture once (a stable candidate the rules set aside is in both lists).
        let infos = HVACCandidateThumbnailInfo.eachOnce((current.published + contents.unshown + current.dismissed).compactMap { candidate -> HVACCandidateThumbnailInfo? in
            if thumbnailLedger.isWritten(candidate.id), let info = writtenThumbnailInfos[candidate.id] { return withLook(info) }
            // An older picture that got its look when the list was opened keeps it from now on.
            return current.carriedThumbnails.first { $0.candidateID == candidate.id }.map(withLook)
        })
        memory[room.roomID]?.carriedUnshown = contents.unshown
        // Task 40: each candidate carries the facts of its picture, in the file and in the answers.
        await writeDocument(
            HVACCandidate.addingThumbnailFacts(to: contents.shown, from: infos), thumbnails: infos,
            unshown: HVACCandidate.addingThumbnailFacts(to: contents.unshown, from: infos), dismissed: current.dismissed, of: room
        )
    }

    /// Task 65: the saved vents of the room from its annotations. A new one keeps future sightings
    /// away, as at the start, and its listed candidates are joined with it at once.
    private func refreshVentCenters(of room: RoomKey, from annotations: RoomAnnotations?) {
        guard let annotations, var roomMemory = memory[room.roomID] else { return }
        let spots = annotations.hvac.map(HVACResolvedSpot.init(vent:))
        let added = spots.filter { spot in !roomMemory.ventSpots.contains { simd_distance($0.center, spot.center) < 1e-4 } }
        // Bug hunt 4: the spot of a vent deleted meanwhile is let go, and its joined candidates are listed again.
        // Review 2, M1 and L3: gone only when no saved vent is left near it by place, and only that spot is let go.
        let gone = roomMemory.ventSpots.filter { spot in
            !annotations.hvac.contains { simd_distance($0.transform.position, spot.center) <= HVACConfirmedVentJoin.radiusMeters }
        }
        guard !added.isEmpty || !gone.isEmpty else { return }
        let staying = roomMemory.ventSpots.filter { spot in !gone.contains(spot) }
        for spot in gone { roomMemory.tracker.lift(spot, keeping: staying) }
        roomMemory.ventSpots.removeAll { spot in gone.contains(spot) }
        for spot in added { roomMemory.tracker.suppress(spot) }
        roomMemory.ventSpots += added
        memory[room.roomID] = roomMemory
        publish(for: room)
    }

    func enqueueThumbnailCleanup(of room: RoomKey, keeping: Set<UUID>) {
        let previous = saveTask
        let store = store
        saveTask = Task {
            await previous?.value
            do {
                try await store.deleteCandidateThumbnails(projectID: room.projectID, roomID: room.roomID, keeping: keeping)
            } catch {
                AppLog.hvac.error("Old candidate thumbnails could not be deleted: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func enqueueDeleteOfSavedCandidates(of room: RoomKey) {
        // A new scan's file starts without marks.
        broughtBackOnDisk[room.roomID] = nil
        let previous = saveTask
        let store = store
        saveTask = Task {
            await previous?.value
            do {
                try await store.deleteArtifact(.hvacCandidates, projectID: room.projectID, roomID: room.roomID)
                try await store.deleteCandidateThumbnails(projectID: room.projectID, roomID: room.roomID, keeping: [])
            } catch {
                AppLog.hvac.error("hvac-candidates.json of the previous scan could not be deleted: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Saves run one after another, so an older list can never overwrite a newer one.
    func enqueueSave(_ candidates: [HVACCandidate], thumbnails: [HVACCandidateThumbnailInfo], unshown: [HVACCandidate] = [], dismissed: [HVACCandidate] = [], of room: RoomKey) {
        let previous = saveTask
        saveTask = Task { [weak self] in
            await previous?.value
            await self?.writeDocument(candidates, thumbnails: thumbnails, unshown: unshown, dismissed: dismissed, of: room)
        }
    }

    private func writeDocument(_ candidates: [HVACCandidate], thumbnails: [HVACCandidateThumbnailInfo], unshown: [HVACCandidate] = [], dismissed: [HVACCandidate] = [], of room: RoomKey) async {
        let data: Data
        do {
            // Review of task 91, finding 7: the mark of a candidate brought back carries over to the vent search's own
            // copy of it, by candidate id.
            let document = HVACBroughtBack.carryOver(broughtBackOnDisk[room.roomID] ?? [], into: HVACCandidatesDocument(
                roomID: room.roomID, candidates: candidates, thumbnails: thumbnails, unshownCandidates: unshown, dismissedDuringScan: dismissed
            ))
            broughtBackOnDisk[room.roomID] = HVACBroughtBack.flaggedIDs(in: document)
            data = try JSONCoding.encoder().encode(document)
        } catch {
            AppLog.hvac.error("hvac-candidates.json could not be encoded: \(String(describing: error), privacy: .public)")
            return
        }
        do {
            try await store.saveArtifact(data, kind: .hvacCandidates, projectID: room.projectID, roomID: room.roomID)
            recordSave(succeeded: true)
        } catch {
            AppLog.hvac.error("hvac-candidates.json could not be saved: \(String(describing: error), privacy: .public)")
            recordSave(succeeded: false)
        }
    }

    /// Opt-in only (spec §44). Without a crop there is nothing to save, which is normal after a restart.
    private func saveTrainingSample(for row: HVACCandidateRow, resolution: HVACCandidateResolution, room: RoomKey, at date: Date) async {
        guard featureFlags().hvacTrainingDataCapture, currentRoom == room else { return }
        guard let crop = crops.removeCrop(for: row.candidate.id), let image = HVACTrainingCropEncoder.encode(crop.samples) else {
            AppLog.hvac.info("No training crop was kept for this candidate")
            return
        }
        let assignedType: HVACType?
        switch resolution {
        case .confirmed(let type): assignedType = type
        case .rejected: assignedType = nil
        }
        let metadata = HVACTrainingSample(
            accepted: resolution != .rejected,
            assignedType: assignedType,
            boundingBox: crop.boundingBox,
            widthMeters: Double(row.candidate.widthMeters),
            heightMeters: Double(row.candidate.heightMeters),
            surfaceContext: row.score.surfaceContext.rawValue,
            capturedAt: date
        )
        do {
            try await store.saveTrainingSample(image: image.data, fileExtension: image.fileExtension, metadata: metadata, projectID: room.projectID, roomID: room.roomID)
        } catch {
            AppLog.hvac.error("HVAC training sample could not be saved: \(String(describing: error), privacy: .public)")
        }
    }
}
