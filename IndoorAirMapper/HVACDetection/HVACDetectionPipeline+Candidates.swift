import Foundation
import IndoorAirMapperCore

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

    /// Stable candidates of the room: from this session's memory if there is any, else from the file.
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
        return document.roomID == room.roomID ? document : HVACCandidatesDocument(roomID: room.roomID, candidates: [])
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
            writtenThumbnailQuality[candidateID] = nil
        }

        if var roomMemory = memory[roomID] {
            switch resolution {
            case .confirmed: roomMemory.tracker.remove(candidateID: candidateID)
            case .rejected: _ = roomMemory.tracker.reject(candidateID: candidateID, at: date)
            }
            // A candidate carried over from the file was never tracked by this tracker, so its
            // spot is suppressed explicitly. For a tracked one this repeats what remove/reject did.
            roomMemory.tracker.suppress(center: row.candidate.center.simd)
            roomMemory.carried.removeAll { $0.id == candidateID }
            roomMemory.carriedThumbnails.removeAll { $0.candidateID == candidateID }
            memory[roomID] = roomMemory
            publish(for: room)
            // Saved now, not on the throttle: a restart must not bring the candidate back.
            saveCandidates(of: room)
            enqueueThumbnailCleanup(of: room, keeping: Set(roomMemory.published.map(\.id)))
        } else {
            do {
                let saved = try await loadSavedDocument(of: room)
                let remaining = (saved?.candidates ?? []).filter { $0.id != candidateID }
                let infos = (saved?.thumbnails ?? []).filter { $0.candidateID != candidateID }
                enqueueSave(remaining, thumbnails: infos, of: room)
                enqueueThumbnailCleanup(of: room, keeping: Set(remaining.map(\.id)))
            } catch {
                AppLog.hvac.error("hvac-candidates.json could not be read to remove a candidate: \(String(describing: error), privacy: .public)")
            }
        }
        await saveTask?.value
    }

    /// Saves the stable candidates the room has in memory, with their thumbnails: the images that
    /// are new or better since the last save are written first, then the list that describes them.
    func saveCandidates(of room: RoomKey) {
        guard let roomMemory = memory[room.roomID] else {
            enqueueSave([], thumbnails: [], of: room)
            return
        }
        let published = roomMemory.published
        var infos: [HVACCandidateThumbnailInfo] = []
        var images: [(UUID, Data)] = []
        for candidate in published {
            if currentRoom == room, let thumbnail = thumbnails.crop(for: candidate.id) {
                infos.append(thumbnail.info(candidateID: candidate.id))
                if writtenThumbnailQuality[candidate.id] != thumbnail.visionConfidence {
                    images.append((candidate.id, thumbnail.jpeg))
                    writtenThumbnailQuality[candidate.id] = thumbnail.visionConfidence
                }
            } else if let carried = roomMemory.carriedThumbnails.first(where: { $0.candidateID == candidate.id }) {
                infos.append(carried)
            }
        }
        enqueueThumbnailWrites(images, of: room)
        enqueueSave(published, thumbnails: infos, of: room)
    }

    /// Thumbnails are camera images of the room. They are written only into the room's own
    /// candidate-thumbnails/ folder and never logged.
    private func enqueueThumbnailWrites(_ images: [(UUID, Data)], of room: RoomKey) {
        guard !images.isEmpty else { return }
        let previous = saveTask
        let store = store
        saveTask = Task {
            await previous?.value
            for (candidateID, data) in images {
                do {
                    try await store.saveCandidateThumbnail(data, candidateID: candidateID, projectID: room.projectID, roomID: room.roomID)
                } catch {
                    AppLog.hvac.error("A candidate thumbnail could not be saved: \(String(describing: error), privacy: .public)")
                }
            }
        }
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
    private func enqueueSave(_ candidates: [HVACCandidate], thumbnails: [HVACCandidateThumbnailInfo], of room: RoomKey) {
        let data: Data
        do {
            data = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: room.roomID, candidates: candidates, thumbnails: thumbnails))
        } catch {
            AppLog.hvac.error("hvac-candidates.json could not be encoded: \(String(describing: error), privacy: .public)")
            return
        }
        let previous = saveTask
        let store = store
        saveTask = Task { [weak self] in
            await previous?.value
            do {
                try await store.saveArtifact(data, kind: .hvacCandidates, projectID: room.projectID, roomID: room.roomID)
                self?.recordSave(succeeded: true)
            } catch {
                AppLog.hvac.error("hvac-candidates.json could not be saved: \(String(describing: error), privacy: .public)")
                self?.recordSave(succeeded: false)
            }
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
