import Foundation
import simd

/// Task 33b: the answers the user gave before the answers file existed count. On the first launch
/// of a build with this code, the rooms on the iPad are read once and an entry is written for
/// every confirmed and every rejected candidate and every vent placed by hand, marked as taken
/// over. A marker in the answers file makes sure it never runs twice. The rooms are only read.
public enum HVACAnswerTakeOver {
    public enum Result: Equatable, Sendable {
        case takenOver(Int)
        case alreadyDone
        case noAnswerStore
        /// The answers file could not be read or written; it is tried again on the next launch.
        case failed
    }

    /// An answer in a room and an entry of the file within this time of each other, of the same
    /// room and kind, are the same answer (kept since task 33 when it was given).
    public static let sameAnswerWithinSeconds: TimeInterval = 10

    public static func runIfNeeded(store: any ProjectStoring, now: Date) async -> Result {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else { return .noAnswerStore }
        let log: HVACAnswerLog
        do {
            log = try await logStore.loadHVACAnswerLog()
        } catch {
            AppLog.hvac.error("Answers from before could not be taken over, the answers file cannot be read: \(String(describing: error), privacy: .public)")
            return .failed
        }
        guard log.takenOverAt == nil else { return .alreadyDone }
        let entries = await earlierAnswers(store: store).filter { !isAlreadyKept($0, in: log) }
        do {
            let done = try await logStore.takeOverHVACAnswers(entries, at: now)
            return done ? .takenOver(entries.count) : .alreadyDone
        } catch {
            AppLog.hvac.error("Answers from before could not be taken over: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// Every answer the rooms on the iPad hold, oldest first. Rooms that cannot be read are skipped.
    static func earlierAnswers(store: any ProjectStoring) async -> [HVACAnswerEntry] {
        var result: [HVACAnswerEntry] = []
        for project in (try? await store.listProjects()) ?? [] {
            let projectID = project.project.id
            for summary in (try? await store.roomSummaries(projectID: projectID)) ?? [] {
                let room = summary.room
                guard let annotations = try? await store.loadAnnotations(projectID: projectID, roomID: room.id) else { continue }
                let geometry = try? await store.loadGeometry(projectID: projectID, roomID: room.id)
                let candidates = await HVACAnswerRecording.savedCandidates(store: store, projectID: projectID, roomID: room.id)
                result += answers(in: annotations, room: room, context: geometry?.spatialContext ?? RoomSpatialContext(), candidates: candidates, projectID: projectID)
            }
        }
        return result.sorted { $0.date < $1.date }
    }

    static func answers(in annotations: RoomAnnotations, room: RoomRecord, context: RoomSpatialContext, candidates: [HVACCandidate], projectID: UUID) -> [HVACAnswerEntry] {
        let scorer = HVACCandidateScorer()
        var entries: [HVACAnswerEntry] = []
        for vent in annotations.hvac {
            let date = answerDate(vent.createdAt, room: room)
            switch vent.detectionMethod {
            case .visionAutomatic:
                // The candidate itself is gone; what the vent keeps of it is used.
                let seen = HVACAnswerEntryBuilder.ventAsCandidate(vent)
                let score = scorer.score(seen, context: context)
                var facts = HVACAnswerEntryBuilder.facts(of: seen, surface: score.surfaceContext, context: context)
                facts.observationCount = nil
                facts.positionSpreadMeters = nil
                facts.planeFitErrorMeters = nil
                facts.widthMeters = vent.widthMeters
                facts.heightMeters = vent.heightMeters
                entries.append(HVACAnswerEntry(date: date, projectID: projectID, roomID: room.id, outcome: .confirmed, assignedType: vent.type, facts: facts, takenOverFromBefore: true))
            case .manual:
                var entry = HVACAnswerEntryBuilder.addedByHand(
                    vent, candidates: candidates, annotations: annotations, context: context,
                    roomScanCompletedAt: room.scanCompletedAt, projectID: projectID, roomID: room.id, date: date
                )
                entry.takenOverFromBefore = true
                entries.append(entry)
            }
        }
        for rejection in annotations.rejectedHVACCandidates {
            let date = answerDate(rejection.rejectedAt, room: room)
            if let candidate = rejection.candidate {
                var entry = HVACAnswerEntryBuilder.rejected(candidate, score: scorer.score(candidate, context: context), context: context, projectID: projectID, roomID: room.id, date: date)
                entry.takenOverFromBefore = true
                entries.append(entry)
            } else {
                // Older records keep only the place and the size: which way it faced is not known.
                let surface: HVACSurfaceContext = rejection.normal.map { normal in
                    let seen = HVACCandidate(center: rejection.center, normal: normal, widthMeters: Float(rejection.widthMeters), heightMeters: Float(rejection.heightMeters),
                                             observationCount: 0, positionSpreadMeters: 0, meanPlaneFitErrorMeters: 0, firstSeen: 0, lastSeen: 0, status: .tracking)
                    return scorer.score(seen, context: context).surfaceContext
                } ?? .unknown
                let facts = HVACAnswerFacts(
                    surfaceContext: surface,
                    heightAboveFloorMeters: context.floorY.map { Double(rejection.center.y - $0) },
                    widthMeters: rejection.widthMeters,
                    heightMeters: rejection.heightMeters
                )
                entries.append(HVACAnswerEntry(date: date, projectID: projectID, roomID: room.id, outcome: .rejected, assignedType: nil, facts: facts, takenOverFromBefore: true))
            }
        }
        return entries
    }

    /// The date of the answer; a date that is not usable falls back to the date of the room's scan.
    static func answerDate(_ date: Date, room: RoomRecord) -> Date {
        date.timeIntervalSince1970 > 0 ? date : (room.scanCompletedAt ?? room.createdAt)
    }

    static func isAlreadyKept(_ entry: HVACAnswerEntry, in log: HVACAnswerLog) -> Bool {
        log.entries.contains { kept in
            kept.roomID == entry.roomID && kept.outcome == entry.outcome
                && ((kept.candidateID != nil && kept.candidateID == entry.candidateID && entry.outcome == .rejected)
                    || abs(kept.date.timeIntervalSince(entry.date)) <= sameAnswerWithinSeconds)
        }
    }
}
