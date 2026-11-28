import Foundation

/// Decides and writes the answer entries of the screens (Task 33b): the screens call one function
/// and show the outcome in the diagnostics. A failed write is reported, never thrown, because the
/// user's own save has already succeeded.
public enum HVACAnswerRecording {
    public enum Outcome: String, Equatable, Sendable {
        case recorded
        /// The answers file could not be written (or read before the append).
        case failed
        /// The store keeps no answers (a test double).
        case noAnswerStore
        /// The vent was not in the room's saved annotations.
        case ventNotFound
    }

    /// How a screen knows the vent it just saved.
    public enum VentReference: Equatable, Sendable {
        /// The 3D review knows the vent's id.
        case id(UUID)
        /// AR knows the transform it saved.
        case transform(SpatialTransform)
    }

    public static func record(_ entry: HVACAnswerEntry, store: any HVACAnswerLogStoring) async -> Outcome {
        do {
            try await store.appendHVACAnswer(entry)
            return .recorded
        } catch {
            AppLog.hvac.error("An answer about a vent could not be kept: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    public static func record(_ entry: HVACAnswerEntry, projectStore: any ProjectStoring) async -> Outcome {
        guard let logStore = HVACAnswerLogStorage.logStore(for: projectStore) else { return .noAnswerStore }
        return await record(entry, store: logStore)
    }

    /// Task 58, "Bring Back" of a candidate dismissed during the scan: its rejection leaves the file.
    /// Task 62, fix round 1: and so does the picture kept for that answer, with its sidecar.
    public static func removeRejectionDuringScan(of candidateID: UUID, projectStore: any ProjectStoring) async -> Outcome {
        guard let logStore = HVACAnswerLogStorage.logStore(for: projectStore) else { return .noAnswerStore }
        do {
            let answer = (try? await logStore.loadHVACAnswerLog())?.rejectionAnsweredDuringScan(of: candidateID)
            let removed = try await logStore.removeHVACAnswerRejectedDuringScan(candidateID: candidateID)
            if removed, let answer {
                let roomDirectory = await projectStore.roomDirectoryURL(projectID: answer.projectID, roomID: answer.roomID)
                if HVACAnsweredPictures.remove(answerID: answer.id, roomDirectory: roomDirectory) {
                    AppLog.record("hvac", HVACAnsweredPictures.removedLine(entry: answer))
                }
            }
            return .recorded
        } catch {
            AppLog.hvac.error("An answer about a vent could not be taken back: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// Bug hunt 4: a vent the scan found (`detectedBy` names its candidate) was deleted, so its confirmation leaves
    /// the answers and its answered picture and sidecar go too. `ventNotFound` for a vent placed by hand or saved
    /// before the candidate was recorded with it (nothing is taken back), `recorded` when the answers are as they
    /// should be.
    public static func takeBackConfirmation(of vent: HVACAnnotation, projectStore: any ProjectStoring) async -> Outcome {
        guard vent.detectionMethod == .visionAutomatic, let candidateID = vent.provenance.detectedBy?.candidateID else { return .ventNotFound }
        guard let logStore = HVACAnswerLogStorage.logStore(for: projectStore) else { return .noAnswerStore }
        do {
            if let answer = try await logStore.removeHVACAnswerConfirmed(candidateID: candidateID) {
                let roomDirectory = await projectStore.roomDirectoryURL(projectID: answer.projectID, roomID: answer.roomID)
                if HVACAnsweredPictures.remove(answerID: answer.id, roomDirectory: roomDirectory) {
                    AppLog.record("hvac", HVACAnsweredPictures.removedLine(entry: answer))
                }
            }
            return .recorded
        } catch {
            AppLog.hvac.error("The answer of a deleted vent could not be taken back: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// What was learned so far, nil without an answer store or when the file cannot be read.
    public static func model(store: any ProjectStoring) async -> HVACAnswerModel? {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else { return nil }
        return (try? await logStore.loadHVACAnswerLog()).map(HVACAnswerModel.init(log:))
    }

    /// Task 36: the user placed a vent by hand and took the picture and size of the candidate the
    /// app saw there. The app had found the vent, so the answer is "confirmed". Task 62:
    /// `keepingPicture` gets the answer before it is written, to keep the candidate's picture.
    public static func recordUsedSeenCandidate(
        _ candidate: HVACCandidate,
        type: HVACType,
        store: any ProjectStoring,
        projectID: UUID,
        roomID: UUID,
        date: Date,
        keepingPicture: (@Sendable (HVACAnswerEntry) async -> Void)? = nil
    ) async -> Outcome {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else { return .noAnswerStore }
        // Task 133: in the scan's frame, as the candidate and the list are.
        let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        let roomContext = geometry?.spatialContext ?? RoomSpatialContext()
        // Scored as the list scores it: on its surface of the room model, at its own floor and ceiling (task 142, with the
        // floor and ceiling parts the mesh measured).
        let rules = HVACCandidateRoomRules(geometry: geometry, levels: await LevelPointsFiles.readParts(store: store, projectID: projectID, roomID: roomID))
        let placed = HVACCandidateSelection.select([candidate], rules: rules).kept.first ?? candidate
        let context = rules?.scoringContext(for: placed, otherwise: roomContext) ?? roomContext
        let score = HVACCandidateScorer().score(placed, context: context)
        let entry = HVACAnswerEntryBuilder.confirmed(placed, score: score, type: type, context: context, projectID: projectID, roomID: roomID, date: date)
        await keepingPicture?(entry)
        return await record(entry, store: logStore)
    }

    /// A vent the user placed by hand, in AR or in the 3D review. `knownCandidates` are the
    /// candidates of the room the detection knows now; the saved ones in hvac-candidates.json
    /// are read here and added. Task 62: `keepingPicture` gets the answer before it is written,
    /// to keep the picture of the candidate it names.
    public static func recordAddedByHand(
        _ reference: VentReference,
        knownCandidates: [HVACCandidate],
        store: any ProjectStoring,
        projectID: UUID,
        roomID: UUID,
        date: Date,
        keepingPicture: (@Sendable (HVACAnswerEntry) async -> Void)? = nil
    ) async -> Outcome {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else { return .noAnswerStore }
        // Task 133: in the scan's frame, as the candidates it is matched with are.
        guard let annotations = try? await store.loadAnnotationsInTheScanFrame(projectID: projectID, roomID: roomID),
              let vent = vent(reference, in: annotations) else { return .ventNotFound }
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        // Task 142: the rules judge positions, so they read the model in the scan's frame, with the mesh's parts.
        let rules = HVACCandidateRoomRules(
            geometry: try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID),
            levels: await LevelPointsFiles.readParts(store: store, projectID: projectID, roomID: roomID)
        )
        let room = try? await store.loadRoom(projectID: projectID, roomID: roomID)
        var candidates = knownCandidates
        for saved in await savedCandidates(store: store, projectID: projectID, roomID: roomID) where !candidates.contains(where: { $0.id == saved.id }) {
            candidates.append(saved)
        }
        let answers = (try? await logStore.loadHVACAnswerLog()).map(HVACAnswerModel.init(log:))
        let entry = HVACAnswerEntryBuilder.addedByHand(
            vent,
            candidates: candidates,
            annotations: annotations,
            context: geometry?.spatialContext ?? RoomSpatialContext(),
            rules: rules,
            roomScanCompletedAt: room?.scanCompletedAt,
            scorer: HVACCandidateScorer(answers: answers),
            projectID: projectID,
            roomID: roomID,
            date: date
        )
        await keepingPicture?(entry)
        return await record(entry, store: logStore)
    }

    static func vent(_ reference: VentReference, in annotations: RoomAnnotations) -> HVACAnnotation? {
        switch reference {
        case .id(let id): return annotations.hvac.first { $0.id == id }
        case .transform(let transform): return annotations.hvac.last { $0.transform == transform }
        }
    }

    /// Every candidate of the room's hvac-candidates.json, of any status. Empty without a file.
    static func savedCandidates(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> [HVACCandidate] {
        guard let url = await store.artifactURL(.hvacCandidates, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url),
              let document = try? HVACCandidatesDocument.decode(from: data),
              document.roomID == roomID else { return [] }
        return document.candidates + document.unshownCandidates
    }
}
