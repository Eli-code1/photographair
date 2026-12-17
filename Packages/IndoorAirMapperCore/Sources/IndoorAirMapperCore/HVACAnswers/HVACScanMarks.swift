import Foundation

/// Task 66, point 2. The owner: "if something is overlayed and tapped as a vent during the initial
/// process it should be labeled as such in the later annotation and there should be an easier way
/// to classify the vent." A tap on an outline during the scan is stored at once, in the room's
/// files (hvac-scan-marks.json): the candidate and the time. Before task 66 the marks lived only in
/// the overlay's memory and were lost on Continue (review C, finding 5).
///
/// Design A (review D, change 22): the answer to the type question, when the person gave it in
/// the small chooser during the scan. Left out when not given; a file of task 66 has none and
/// reads as before, and an older app reads a file with answers and leaves them out.
public struct HVACScanMark: Codable, Equatable, Sendable {
    public var candidateID: UUID
    public var markedAt: Date
    public var answer: VentAirAnswer?

    public init(candidateID: UUID, markedAt: Date, answer: VentAirAnswer? = nil) {
        self.candidateID = candidateID
        self.markedAt = markedAt
        self.answer = answer
    }
}

/// Design A: what a row of "Marked during the scan" shows. A mark answered during the scan shows
/// its answer set, one tap to change it; a mark without an answer asks, with the suggested tile
/// preselected.
public enum HVACMarkedRowState: Equatable, Sendable {
    case answered(VentAirAnswer)
    case asks(preselected: VentAirAnswer?)

    /// The tiles as the row draws them.
    public var shownChoice: VentAirChoice {
        switch self {
        case .answered(let answer):
            return VentAirChoice(answer: answer.shown)
        case .asks(let preselected):
            var choice = VentAirChoice()
            choice.preselect(preselected)
            return choice
        }
    }
}

/// Root of hvac-scan-marks.json. Kept on the iPad, not exported: a vent saved from a mark says so
/// in its provenance (`markedDuringScan`).
public struct HVACScanMarksDocument: Codable, Equatable, Sendable, SchemaVersionedDocument {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var roomID: UUID
    /// In the order marked.
    public var marks: [HVACScanMark]

    public init(schemaVersion: Int = HVACScanMarksDocument.currentSchemaVersion, roomID: UUID, marks: [HVACScanMark]) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.marks = marks
    }

    /// A file copied from another room marks nothing here.
    public func marks(of roomID: UUID) -> [HVACScanMark] {
        self.roomID == roomID ? marks : []
    }

    /// Throws for unreadable data and for a file written by a newer app.
    public static func decode(from data: Data) throws -> HVACScanMarksDocument {
        let fileName = RoomArtifact.scanMarks.fileName
        let document: HVACScanMarksDocument
        do {
            document = try JSONCoding.decoder().decode(HVACScanMarksDocument.self, from: data)
        } catch {
            throw PersistenceError.corruptFile(file: fileName)
        }
        guard document.schemaVersion <= currentSchemaVersion else {
            throw PersistenceError.unsupportedSchemaVersion(found: document.schemaVersion, file: fileName)
        }
        return document
    }
}

/// The marked rows at the top of the list, and the list without them.
public struct HVACMarkedGroup: Equatable, Sendable {
    /// In the order marked.
    public var marked: [HVACCandidateRow]
    /// The list without the marked rows, so no row is shown twice. Its headline still counts
    /// every possible vent.
    public var rest: HVACCandidateList
}

public enum HVACScanMarks {
    public static let groupName = "Marked during the scan"

    public static func groupTitle(count: Int) -> String {
        "\(groupName) (\(count))"
    }

    /// Task 86 (the owner's build 96 test in room A, 2026-11-24: the vent they tapped during the scan was missing from Review in
    /// 3D, because the check after the scan said the walls did not line up and the tapped vent waited for Continue
    /// Anyway; their choice: "Always keep tapped vents"): a vent tapped during the scan is saved even while placing
    /// waits. Its place comes from the same scan as the room model. Every other candidate still waits for placing.
    public static func maySave(isMarkedDuringScan: Bool, placingAllowed: Bool) -> Bool {
        isMarkedDuringScan || placingAllowed
    }

    /// Task b120: while placing waits for a flagged scan, the vents tapped during it wait unsaved too. Said under
    /// the marked group and under Vents Kept. Nil when nothing waits.
    /// Audit VENT-18: since task 86 a tapped vent is saved while placing waits (`maySave`), so a marked row is left only
    /// when its save didn't happen (it failed, or the camera screen hadn't found the room yet), and Continue Anyway
    /// doesn't end that wait. The list's next opening (or its next change) tries again.
    public static func waitingNote(count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "The iPad couldn't save the vent you marked yet, so it tries again the next time this list opens."
        default: return "The iPad couldn't save the \(count) vents you marked yet, so it tries again the next time this list opens."
        }
    }

    /// A tap on an outline marks it, with the time; a second tap takes the mark back.
    public static func toggled(_ marks: [HVACScanMark], _ candidateID: UUID, at date: Date) -> [HVACScanMark] {
        if marks.contains(where: { $0.candidateID == candidateID }) { return removing(candidateID, from: marks) }
        return marks + [HVACScanMark(candidateID: candidateID, markedAt: date)]
    }

    /// Design A: a tile of the chooser during the scan. The answer is kept with the mark (its time
    /// of marking unchanged); a candidate not marked yet is marked with it.
    public static func answering(_ marks: [HVACScanMark], _ candidateID: UUID, _ answer: VentAirAnswer, at date: Date) -> [HVACScanMark] {
        guard let index = marks.firstIndex(where: { $0.candidateID == candidateID }) else {
            return marks + [HVACScanMark(candidateID: candidateID, markedAt: date, answer: answer)]
        }
        var next = marks
        next[index].answer = answer
        return next
    }

    /// The answer given during the scan for this candidate, if any.
    public static func answer(of candidateID: UUID, in marks: [HVACScanMark]) -> VentAirAnswer? {
        marks.first { $0.candidateID == candidateID }?.answer
    }

    /// The row of the group: its answer set, or the question with `likely` preselected.
    public static func rowState(of row: HVACCandidateRow, marks: [HVACScanMark], likely: VentAirAnswer?) -> HVACMarkedRowState {
        if let answer = answer(of: row.id, in: marks) { return .answered(answer.shown) }
        return .asks(preselected: likely)
    }

    /// Task b107, fix round 1 (review finding 3): the marks made since a capture started. A mark of a
    /// scan before (never saved, because placing waited for the room's check) is not carried into
    /// a new capture of the room: its candidate belongs to the scan that capture replaces.
    public static func ofCapture(_ marks: [HVACScanMark], startedAt: Date) -> [HVACScanMark] {
        marks.filter { $0.markedAt >= startedAt }
    }

    /// The X on a marked outline, or a vent saved from the mark.
    public static func removing(_ candidateID: UUID, from marks: [HVACScanMark]) -> [HVACScanMark] {
        marks.filter { $0.candidateID != candidateID }
    }

    /// The group "Marked during the scan (N)": the listed rows that were marked, in the order
    /// marked. A mark whose candidate is not listed (saved, rejected, or joined into a neighbour)
    /// has no row. A row rejected before is marked all the same (audit VENT-15).
    public static func group(_ list: HVACCandidateList, marks: [HVACScanMark]) -> HVACMarkedGroup {
        let rows = list.likely + list.lessLikely
        var marked: [HVACCandidateRow] = []
        for mark in marks {
            // Audit VENT-15: a tap during the scan is newer than any rejection it meets, so the mark wins and the old
            // rejection's match is dropped from its row.
            guard var row = rows.first(where: { $0.id == mark.candidateID }),
                  !marked.contains(where: { $0.id == row.id }) else { continue }
            row.rejectedBefore = nil
            marked.append(row)
        }
        let markedIDs = Set(marked.map(\.id))
        var rest = list
        rest.likely.removeAll { markedIDs.contains($0.id) }
        rest.lessLikely.removeAll { markedIDs.contains($0.id) }
        rest.countOverride = list.count
        return HVACMarkedGroup(marked: marked, rest: rest)
    }
}

/// Task b85, ruling 2: a vent confirmed during the scan, saved as it was. `type` from the answer
/// given in the chooser during the scan (unknown without one), `airAnswer` that answer itself.
public struct HVACKeptMark: Equatable, Sendable {
    public var row: HVACCandidateRow
    public var type: HVACType
    public var airAnswer: VentAirAnswer?
}

extension HVACScanMarks {
    /// Task b85, ruling 2. The owner (2026-11-06): "if someone confirmed that there was a vent
    /// during the initial scan don't even ask about it, just take it as it was." Every marked row
    /// of the list (`group`), in the order marked, with the type its answer gives. The guess of
    /// where it is and how it looks is never stored as an answer: without one the type is unknown
    /// and its air question waits in the Vents tab of Review in 3D.
    public static func keptAsTheyWere(_ list: HVACCandidateList, marks: [HVACScanMark]) -> [HVACKeptMark] {
        group(list, marks: marks).marked.map { row in
            let answer = answer(of: row.id, in: marks)
            return HVACKeptMark(row: row, type: VentAirAnswerRule.storedType(answer: answer, shape: row.candidate.shape), airAnswer: answer)
        }
    }
}

/// Task b85, ruling 3: what the scan-finished screen offers under the green check. The candidates
/// of the Possible Vents list that were not confirmed during the scan, in the same order and folds.
/// Task b107, ruling 2: above them, "Vents Kept" with the number of vents kept for this scan
/// (`keptCount`), so the list's count is never read as a count of every vent.
public struct ScanCompletionVentSection: Equatable, Sendable {
    /// The value of the "Vents Kept" row, "2"; nil at zero, when the row is not there.
    public var keptValue: String?
    /// "Possible Vents (2)": the rows still to answer, in the words of the room screen's row. Nil
    /// when every candidate is answered and only the kept row is left.
    public var title: String?
    public var likely: [HVACCandidateRow]
    /// Folded under "Others (N)", as on the list.
    public var others: [HVACCandidateRow]
}

public enum ScanCompletionVents {
    /// Task b107: the label of the row above the list.
    public static let keptLabel = "Vents Kept"

    /// Nil when there is nothing to say: no vent kept and no row to answer. No "no vents found"
    /// line (the search may still find some, and the rows fill in as they arrive).
    public static func section(list: HVACCandidateList, marks: [HVACScanMark], keptCount: Int = 0) -> ScanCompletionVentSection? {
        var rest = group(list, marks: marks)
        rest.countOverride = nil
        let keptValue = keptCount > 0 ? "\(keptCount)" : nil
        guard !rest.isEmpty || keptValue != nil else { return nil }
        return ScanCompletionVentSection(
            keptValue: keptValue,
            title: rest.isEmpty ? nil : HVACCandidateText.listTitle(count: rest.count),
            likely: rest.likely,
            others: rest.lessLikely
        )
    }

    /// Task b107: the vents kept for the scan that ended at `scanCompletedAt`. Fix round 1 (review
    /// finding 2, the controller): every vent saved from a candidate after the scan ended, the ones
    /// tapped during the scan and the ones saved with Vent (or from Show in Room) afterwards; not
    /// a vent placed by hand, not one kept in a scan before. `waitingToBeKept` (review finding 4):
    /// the vents tapped during the scan that wait unsaved while placing waits for the room's check;
    /// they are kept as soon as placing opens. Without a scan time every saved candidate counts.
    public static func keptCount(annotations: RoomAnnotations, scanCompletedAt: Date?, waitingToBeKept: Int = 0) -> Int {
        let saved = annotations.hvac.filter { vent in
            guard vent.detectionMethod == .visionAutomatic else { return false }
            guard let scanCompletedAt else { return true }
            return vent.createdAt >= scanCompletedAt
        }.count
        return saved + max(0, waitingToBeKept)
    }

    private static func group(_ list: HVACCandidateList, marks: [HVACScanMark]) -> HVACCandidateList {
        HVACScanMarks.group(list, marks: marks).rest
    }
}

/// Reading and writing hvac-scan-marks.json through the store.
public enum HVACScanMarkFiles {
    /// Nil when there is no file, or the store has no files (the in-memory store).
    public static func read(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> [HVACScanMark]? {
        guard let url = await store.artifactURL(.scanMarks, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url),
              let document = try? HVACScanMarksDocument.decode(from: data) else { return nil }
        return document.marks(of: roomID)
    }

    /// Audit VENT-17: nil only when there is no file; a file that exists and can't be read (damaged, or of a newer build)
    /// throws, so nothing writes a new list over the marks in it.
    public static func load(store: any ProjectStoring, projectID: UUID, roomID: UUID) async throws -> [HVACScanMark]? {
        guard let url = await store.artifactURL(.scanMarks, projectID: projectID, roomID: roomID) else { return nil }
        return try HVACScanMarksDocument.decode(from: Data(contentsOf: url)).marks(of: roomID)
    }

    public static func write(_ marks: [HVACScanMark], store: any ProjectStoring, projectID: UUID, roomID: UUID) async throws {
        let data = try JSONCoding.encoder().encode(HVACScanMarksDocument(roomID: roomID, marks: marks))
        try await store.saveArtifact(data, kind: .scanMarks, projectID: projectID, roomID: roomID)
    }

    /// One tap: the marks as they are now (`readBack`, the caller's copy, or the file), the mark
    /// toggled, and the file written at once. Returns the marks written.
    public static func toggle(_ candidateID: UUID, at date: Date, store: any ProjectStoring, projectID: UUID, roomID: UUID, readBack: [HVACScanMark]?) async throws -> [HVACScanMark] {
        let current: [HVACScanMark]
        if let readBack {
            current = readBack
        } else {
            current = try await load(store: store, projectID: projectID, roomID: roomID) ?? []
        }
        let marks = HVACScanMarks.toggled(current, candidateID, at: date)
        try await write(marks, store: store, projectID: projectID, roomID: roomID)
        return marks
    }
}
