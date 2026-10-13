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

    /// The X on a marked outline, or a vent saved from the mark.
    public static func removing(_ candidateID: UUID, from marks: [HVACScanMark]) -> [HVACScanMark] {
        marks.filter { $0.candidateID != candidateID }
    }

    /// The group "Marked during the scan (N)": the listed rows that were marked, in the order
    /// marked. A mark whose candidate is not listed (saved, rejected, or joined into a neighbour)
    /// has no row; a row rejected before is not marked again here.
    public static func group(_ list: HVACCandidateList, marks: [HVACScanMark]) -> HVACMarkedGroup {
        let rows = list.likely + list.lessLikely
        var marked: [HVACCandidateRow] = []
        for mark in marks {
            guard let row = rows.first(where: { $0.id == mark.candidateID && $0.rejectedBefore == nil }),
                  !marked.contains(where: { $0.id == row.id }) else { continue }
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

/// Reading and writing hvac-scan-marks.json through the store.
public enum HVACScanMarkFiles {
    /// Nil when there is no file, or the store has no files (the in-memory store).
    public static func read(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> [HVACScanMark]? {
        guard let url = await store.artifactURL(.scanMarks, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url),
              let document = try? HVACScanMarksDocument.decode(from: data) else { return nil }
        return document.marks(of: roomID)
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
            current = await read(store: store, projectID: projectID, roomID: roomID) ?? []
        }
        let marks = HVACScanMarks.toggled(current, candidateID, at: date)
        try await write(marks, store: store, projectID: projectID, roomID: roomID)
        return marks
    }
}
