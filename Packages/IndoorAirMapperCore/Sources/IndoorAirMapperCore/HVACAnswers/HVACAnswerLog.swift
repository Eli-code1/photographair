import Foundation

/// What the user answered about a thing the vent detection could have offered (Task 33).
public enum HVACAnswerOutcome: String, Codable, Sendable, CaseIterable {
    /// A candidate the user confirmed as a vent.
    case confirmed
    /// A candidate the user said is not a vent.
    case rejected
    /// A vent the user placed by hand: the detection missed it or did not offer it.
    case addedByHand
    /// Task 33b, "Bring Back": the user took back an earlier rejection of the same candidate.
    /// The rejection stays in the file; together they count as no answer.
    case rejectionTakenBack

    /// Confirmed and added by hand count as vents, rejected as no vent.
    public var isVent: Bool { self == .confirmed || self == .addedByHand }
}

/// Why a vent the user added by hand had not been offered.
public enum HVACAnswerHiddenReason: String, Codable, Sendable, CaseIterable {
    /// Seen, but not often or steadily enough to be offered.
    case tooFewSightings
    /// Offered only under "Less likely", or not listed because it scored low.
    case scoredLow
    /// Smaller than the smallest side the list offers.
    case tooSmall
    /// The user had rejected it before.
    case rejectedBefore
    /// It was offered, and the user placed the vent by hand anyway.
    case wasOffered
    /// Nothing within the match radius: the detection never saw it.
    case neverSeen
}

/// What was known about the thing when the user answered. Nil where it was not known.
public struct HVACAnswerFacts: Codable, Equatable, Sendable {
    public var surfaceContext: HVACSurfaceContext
    public var heightAboveFloorMeters: Double?
    public var widthMeters: Double?
    public var heightMeters: Double?
    /// The grille texture score 0...1 of the candidate.
    public var grilleScore: Double?
    /// Number of sightings.
    public var observationCount: Int?
    public var positionSpreadMeters: Double?
    public var planeFitErrorMeters: Double?
    /// Task 40: from the candidate's thumbnail. Nil without one, and in older entries.
    public var colorfulness: Double?
    public var hasFrame: Bool?
    /// Task 41: the labels and the feature print of the candidate's picture. The print of a
    /// confirmed or rejected candidate is a reference of `HVACLikeness`. Nil in older entries,
    /// which count as before and give no reference.
    public var visionLabels: [HVACVisionLabel]?
    public var featurePrint: HVACFeaturePrint?
    /// Task 52: how much the picture looked like an air vent to MobileCLIP, 0 to 1. Nil in older
    /// entries and without a model.
    public var ventLook: Double?
    /// Task 57: the shape the detection saw, rectangle or round. Nil in older entries and for a
    /// vent the detection never saw.
    public var shape: HVACCandidateShape?
    /// Task 59: the search that saw the candidate first, rectangle or detector, and how many of
    /// its sightings were boxes of the trained detector. Nil in older entries and for a vent the
    /// detection never saw.
    public var source: HVACCandidateSource?
    public var seenByDetector: Int?
    /// Task 60: the detector's best confidence for the candidate, 0 to 1. Nil in older entries and
    /// when the detector never saw it.
    public var detectorConfidence: Double?
    /// Task 65: where the corners of the detector's boxes came from (`HVACBoxSource`): `rectangle`
    /// for a rectangle of the rectangle search inside the box, `detectorPlane` for the box laid on
    /// the plane of its center. Nil in older entries and when the detector never saw it.
    public var boxSource: HVACBoxSource?
    /// Task 58: true for a candidate the user dismissed with the X on its outline during the scan.
    /// False when absent, so older files read as before.
    public var answeredDuringScan: Bool = false
    /// Audit VENT-9: why the room rules had set the candidate aside, for a vent placed by hand where they had.
    /// Nil otherwise, and in older entries.
    public var setAsideReason: HVACCandidateSetAsideReason?

    public init(
        surfaceContext: HVACSurfaceContext,
        heightAboveFloorMeters: Double? = nil,
        widthMeters: Double? = nil,
        heightMeters: Double? = nil,
        grilleScore: Double? = nil,
        observationCount: Int? = nil,
        positionSpreadMeters: Double? = nil,
        planeFitErrorMeters: Double? = nil
    ) {
        self.surfaceContext = surfaceContext
        self.heightAboveFloorMeters = heightAboveFloorMeters
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.grilleScore = grilleScore
        self.observationCount = observationCount
        self.positionSpreadMeters = positionSpreadMeters
        self.planeFitErrorMeters = planeFitErrorMeters
    }

    private enum CodingKeys: String, CodingKey {
        case surfaceContext, heightAboveFloorMeters, widthMeters, heightMeters, grilleScore, observationCount
        case positionSpreadMeters, planeFitErrorMeters, colorfulness, hasFrame, visionLabels, featurePrint, ventLook, shape
        case source, seenByDetector, detectorConfidence, boxSource, answeredDuringScan, setAsideReason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        surfaceContext = try container.decode(HVACSurfaceContext.self, forKey: .surfaceContext)
        heightAboveFloorMeters = try container.decodeIfPresent(Double.self, forKey: .heightAboveFloorMeters)
        widthMeters = try container.decodeIfPresent(Double.self, forKey: .widthMeters)
        heightMeters = try container.decodeIfPresent(Double.self, forKey: .heightMeters)
        grilleScore = try container.decodeIfPresent(Double.self, forKey: .grilleScore)
        observationCount = try container.decodeIfPresent(Int.self, forKey: .observationCount)
        positionSpreadMeters = try container.decodeIfPresent(Double.self, forKey: .positionSpreadMeters)
        planeFitErrorMeters = try container.decodeIfPresent(Double.self, forKey: .planeFitErrorMeters)
        colorfulness = try container.decodeIfPresent(Double.self, forKey: .colorfulness)
        hasFrame = try container.decodeIfPresent(Bool.self, forKey: .hasFrame)
        visionLabels = try container.decodeIfPresent([HVACVisionLabel].self, forKey: .visionLabels)
        featurePrint = try container.decodeIfPresent(HVACFeaturePrint.self, forKey: .featurePrint)
        ventLook = try container.decodeIfPresent(Double.self, forKey: .ventLook)
        shape = try container.decodeIfPresent(HVACCandidateShape.self, forKey: .shape)
        source = try container.decodeIfPresent(HVACCandidateSource.self, forKey: .source)
        seenByDetector = try container.decodeIfPresent(Int.self, forKey: .seenByDetector)
        detectorConfidence = try container.decodeIfPresent(Double.self, forKey: .detectorConfidence)
        boxSource = try container.decodeIfPresent(HVACBoxSource.self, forKey: .boxSource)
        answeredDuringScan = try container.decodeIfPresent(Bool.self, forKey: .answeredDuringScan) ?? false
        setAsideReason = try container.decodeIfPresent(HVACCandidateSetAsideReason.self, forKey: .setAsideReason)
    }

    /// Nil when neither side is known.
    public var longerSideMeters: Double? {
        [widthMeters, heightMeters].compactMap { $0 }.filter(\.isFinite).max()
    }
}

public struct HVACAnswerEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var projectID: UUID
    public var roomID: UUID
    public var outcome: HVACAnswerOutcome
    /// The type the user gave, for confirmed and added by hand.
    public var assignedType: HVACType?
    public var facts: HVACAnswerFacts
    /// The candidate the answer is about: the confirmed or rejected one, or for a vent added by
    /// hand the nearest candidate within the match radius. Nil when there was none.
    public var candidateID: UUID?
    /// For a vent added by hand only: why it had not been offered.
    public var hiddenReason: HVACAnswerHiddenReason?
    /// Task 33b: true for an answer the user gave before the answers file existed, taken over
    /// from the rooms on the iPad once. Nil for answers kept when they were given.
    public var takenOverFromBefore: Bool?

    public init(
        id: UUID = UUID(),
        date: Date,
        projectID: UUID,
        roomID: UUID,
        outcome: HVACAnswerOutcome,
        assignedType: HVACType?,
        facts: HVACAnswerFacts,
        candidateID: UUID? = nil,
        hiddenReason: HVACAnswerHiddenReason? = nil,
        takenOverFromBefore: Bool? = nil
    ) {
        self.id = id
        self.date = date
        self.projectID = projectID
        self.roomID = roomID
        self.outcome = outcome
        self.assignedType = assignedType
        self.facts = facts
        self.candidateID = candidateID
        self.hiddenReason = hiddenReason
        self.takenOverFromBefore = takenOverFromBefore
    }
}

/// Root of hvac-answers.json: every answer the user gave in any project on this iPad, oldest
/// first. The app only ever adds entries. "Forget what was learned" sets `countsFrom`; entries
/// from before that date stay in the file but are not learned from.
public struct HVACAnswerLog: Codable, Equatable, Sendable, SchemaVersionedDocument {
    public static let fileName = "hvac-answers.json"
    /// Task 52: version 2 adds the look of a picture to the facts. Task 58: version 3 adds
    /// `answeredDuringScan`. Older files are read as they are.
    public static let currentSchemaVersion = 3
    static let ventLookSchemaVersion = 2
    static let answeredDuringScanSchemaVersion = 3

    public var schemaVersion: Int
    /// An answer with a new fact raises an older file to the version of that fact, since it now
    /// holds it (the rule of tasks 41 and 52).
    public var entries: [HVACAnswerEntry] {
        didSet {
            if entries.contains(where: { $0.facts.ventLook != nil }) {
                schemaVersion = max(schemaVersion, Self.ventLookSchemaVersion)
            }
            if entries.contains(where: { $0.facts.answeredDuringScan }) {
                schemaVersion = max(schemaVersion, Self.answeredDuringScanSchemaVersion)
            }
        }
    }
    /// Answers from this date on count. Nil: all count.
    public var countsFrom: Date?
    /// Task 33b: when the answers given before the file existed were taken over from the rooms.
    /// Set once; while it is set the take-over never runs again.
    public var takenOverAt: Date?
    /// How many answers were taken over then.
    public var takenOverCount: Int?
    /// Review of task 96, M3: the entries of the file this build couldn't read (a word of a newer build), kept as they
    /// were and written back unchanged, so an answer given with an older build never loses them.
    public var unreadEntries: [HVACUnreadAnswerEntry] = []

    public init(schemaVersion: Int = HVACAnswerLog.currentSchemaVersion, entries: [HVACAnswerEntry] = [], countsFrom: Date? = nil, takenOverAt: Date? = nil, takenOverCount: Int? = nil) {
        self.schemaVersion = schemaVersion
        self.entries = entries
        self.countsFrom = countsFrom
        self.takenOverAt = takenOverAt
        self.takenOverCount = takenOverCount
    }

    /// The entries from the date on which answers count ("Forget" sets it).
    public var countedEntries: [HVACAnswerEntry] {
        guard let countsFrom else { return entries }
        return entries.filter { $0.date >= countsFrom }
    }

    /// The answers the app learns from: the counted entries without the rejections that were
    /// taken back (and without the entries that took them back). A candidate rejected again
    /// after being brought back counts again.
    public var effectiveEntries: [HVACAnswerEntry] {
        var result: [HVACAnswerEntry] = []
        for entry in countedEntries {
            guard entry.outcome == .rejectionTakenBack else {
                result.append(entry)
                continue
            }
            if let candidateID = entry.candidateID,
               let index = result.lastIndex(where: { $0.outcome == .rejected && $0.candidateID == candidateID }) {
                result.remove(at: index)
            }
        }
        return result
    }

    /// How many rejections were taken back, of the counted entries.
    public var takenBackCount: Int {
        countedEntries.filter { $0.outcome == .rejectionTakenBack }.count
    }

    /// Task 58, "Bring Back" of a candidate dismissed with the X during the scan: the newest
    /// rejection of it that was answered during the scan is removed. The one exception to "only
    /// ever adds": the X is a quick answer, and taking it back leaves no answer at all. Returns
    /// false when there was none.
    @discardableResult
    public mutating func removeRejectionAnsweredDuringScan(of candidateID: UUID) -> Bool {
        guard let index = indexOfRejectionAnsweredDuringScan(of: candidateID) else { return false }
        entries.remove(at: index)
        return true
    }

    /// Bug hunt 4: a vent the scan found was deleted in Review in 3D, so the newest confirmation of its candidate
    /// leaves the file, as the X's quick rejection does on Bring Back: the lab and the learning no longer take it for
    /// a vent. Returns the entry removed, nil when there was none.
    @discardableResult
    public mutating func removeConfirmation(of candidateID: UUID) -> HVACAnswerEntry? {
        guard let index = entries.lastIndex(where: { $0.outcome == .confirmed && $0.candidateID == candidateID }) else { return nil }
        return entries.remove(at: index)
    }

    /// The entry `removeRejectionAnsweredDuringScan(of:)` would remove (task 62, fix round 1: its
    /// picture goes with it).
    public func rejectionAnsweredDuringScan(of candidateID: UUID) -> HVACAnswerEntry? {
        indexOfRejectionAnsweredDuringScan(of: candidateID).map { entries[$0] }
    }

    private func indexOfRejectionAnsweredDuringScan(of candidateID: UUID) -> Int? {
        entries.lastIndex(where: { $0.outcome == .rejected && $0.facts.answeredDuringScan && $0.candidateID == candidateID })
    }

    public func entries(ofProject projectID: UUID) -> [HVACAnswerEntry] {
        entries.filter { $0.projectID == projectID }
    }
}

/// Where the answers are kept. A separate protocol, so `ProjectStoring` and every store written
/// against it stay as they are.
public protocol HVACAnswerLogStoring: Sendable {
    /// An empty log when there is no file yet. Throws for a file that cannot be read.
    func loadHVACAnswerLog() async throws -> HVACAnswerLog
    /// Adds the entry at the end. A file that cannot be read is never overwritten.
    func appendHVACAnswer(_ entry: HVACAnswerEntry) async throws
    /// "Forget what was learned": answers from `date` on count. The entries stay.
    func setHVACAnswersCountFrom(_ date: Date) async throws
    /// Task 33b: adds the answers taken over from before and sets the marker, in one write.
    /// Returns false, and adds nothing, when the marker is already set.
    func takeOverHVACAnswers(_ entries: [HVACAnswerEntry], at date: Date) async throws -> Bool
    /// Task 58: removes the rejection of `candidateID` answered during the scan (see
    /// `HVACAnswerLog.removeRejectionAnsweredDuringScan`). False, and nothing written, when there is none.
    func removeHVACAnswerRejectedDuringScan(candidateID: UUID) async throws -> Bool
    /// Bug hunt 4: removes the newest confirmation of `candidateID` (`HVACAnswerLog.removeConfirmation`). Nil, and
    /// nothing written, when there is none.
    func removeHVACAnswerConfirmed(candidateID: UUID) async throws -> HVACAnswerEntry?
}

public enum HVACAnswerLogStorage {
    /// The store's answer log, nil for a store that has none (a test double).
    public static func logStore(for store: any ProjectStoring) -> (any HVACAnswerLogStoring)? {
        ProjectStoreUnwrapping.innermost(store) as? any HVACAnswerLogStoring
    }
}

extension ProjectStore: HVACAnswerLogStoring {
    public func loadHVACAnswerLog() async throws -> HVACAnswerLog {
        try prepare()
        let url = disk.hvacAnswerLogFile
        guard let log = try disk.readIfPresent(HVACAnswerLog.self, from: url) else { return HVACAnswerLog() }
        guard log.schemaVersion <= HVACAnswerLog.currentSchemaVersion else {
            throw PersistenceError.unsupportedSchemaVersion(found: log.schemaVersion, file: HVACAnswerLog.fileName)
        }
        return log
    }

    /// Audit VENT-16: for a write. A file that can't be read is never written over; it is moved aside under a dated
    /// name, kept as it was, and a new one starts, so later answers and Forget work again. Reading alone (Settings, the
    /// export) still says the file can't be read and moves nothing.
    /// Review of task 96, M3: a file of a newer build is refused as before and never moved aside (the newer build,
    /// reinstalled, reads it again); an entry this build can't read is kept and written back (`unreadEntries`).
    private func loadHVACAnswerLogForWriting() async throws -> HVACAnswerLog {
        do {
            return try await loadHVACAnswerLog()
        } catch let error as PersistenceError {
            if case .unsupportedSchemaVersion = error { throw error }
            return try moveAside(after: error)
        } catch {
            return try moveAside(after: error)
        }
    }

    private func moveAside(after error: Error) throws -> HVACAnswerLog {
        let url = disk.hvacAnswerLogFile
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let aside = url.deletingLastPathComponent().appendingPathComponent("hvac-answers-unreadable-\(stamp).json")
        try FileManager.default.moveItem(at: url, to: aside)
        AppLog.record("hvac", "hvac-answers.json could not be read (\(error.localizedDescription)); kept as \(aside.lastPathComponent), a new one starts")
        return HVACAnswerLog()
    }

    public func appendHVACAnswer(_ entry: HVACAnswerEntry) async throws {
        var log = try await loadHVACAnswerLogForWriting()
        log.append(entry)
        try files.writeAtomically(log, to: disk.hvacAnswerLogFile)
    }

    public func setHVACAnswersCountFrom(_ date: Date) async throws {
        var log = try await loadHVACAnswerLogForWriting()
        log.countsFrom = date
        try files.writeAtomically(log, to: disk.hvacAnswerLogFile)
    }

    public func removeHVACAnswerRejectedDuringScan(candidateID: UUID) async throws -> Bool {
        var log = try await loadHVACAnswerLogForWriting()
        guard log.removeRejectionAnsweredDuringScan(of: candidateID) else { return false }
        try files.writeAtomically(log, to: disk.hvacAnswerLogFile)
        return true
    }

    public func removeHVACAnswerConfirmed(candidateID: UUID) async throws -> HVACAnswerEntry? {
        var log = try await loadHVACAnswerLogForWriting()
        guard let removed = log.removeConfirmation(of: candidateID) else { return nil }
        try files.writeAtomically(log, to: disk.hvacAnswerLogFile)
        return removed
    }

    public func takeOverHVACAnswers(_ entries: [HVACAnswerEntry], at date: Date) async throws -> Bool {
        var log = try await loadHVACAnswerLogForWriting()
        guard log.takenOverAt == nil else { return false }
        log.entries.append(contentsOf: entries)
        log.takenOverAt = date
        log.takenOverCount = entries.count
        try files.writeAtomically(log, to: disk.hvacAnswerLogFile)
        return true
    }
}

/// Audit VENT-16: the entries are read one by one, so an entry with a word this build doesn't know (an outcome, a shape
/// or a surface written by a newer build) costs only that entry, not the whole file.
extension HVACAnswerLog {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, entries, countsFrom, takenOverAt, takenOverCount
    }

    private struct OneEntry: Decodable {
        let entry: HVACAnswerEntry?
        let raw: HVACRawJSON?
        init(from decoder: Decoder) throws {
            entry = try? HVACAnswerEntry(from: decoder)
            raw = entry == nil ? try HVACRawJSON(from: decoder) : nil
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var entries: [HVACAnswerEntry] = []
        var unread: [HVACUnreadAnswerEntry] = []
        for one in try container.decodeIfPresent([OneEntry].self, forKey: .entries) ?? [] {
            if let entry = one.entry {
                entries.append(entry)
            } else if let raw = one.raw {
                unread.append(HVACUnreadAnswerEntry(after: entries.count, json: raw))
            }
        }
        self.init(
            schemaVersion: try container.decode(Int.self, forKey: .schemaVersion),
            entries: entries,
            countsFrom: try container.decodeIfPresent(Date.self, forKey: .countsFrom),
            takenOverAt: try container.decodeIfPresent(Date.self, forKey: .takenOverAt),
            takenOverCount: try container.decodeIfPresent(Int.self, forKey: .takenOverCount)
        )
        unreadEntries = unread
    }

    /// Review of task 96, M3: the unread entries go back where they were, after as many read entries as stood before them
    /// (or at the end, when entries were removed since).
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        var all = container.nestedUnkeyedContainer(forKey: .entries)
        var unread = unreadEntries[...]
        for (index, entry) in entries.enumerated() {
            while let next = unread.first, next.after <= index {
                try all.encode(next.json)
                unread = unread.dropFirst()
            }
            try all.encode(entry)
        }
        for rest in unread { try all.encode(rest.json) }
        try container.encodeIfPresent(countsFrom, forKey: .countsFrom)
        try container.encodeIfPresent(takenOverAt, forKey: .takenOverAt)
        try container.encodeIfPresent(takenOverCount, forKey: .takenOverCount)
    }
}

/// Review of task 96, M3: an answer of the file this build couldn't read, as it was, and how many of the entries this
/// build read stood before it.
public struct HVACUnreadAnswerEntry: Equatable, Sendable {
    public var after: Int
    public var json: HVACRawJSON

    public init(after: Int, json: HVACRawJSON) {
        self.after = after
        self.json = json
    }
}

/// Any JSON value, read and written back unchanged (numbers as doubles, which hold every number the app writes).
public indirect enum HVACRawJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([HVACRawJSON])
    case object([String: HVACRawJSON])

    public init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            self = .null
        } else if let value = try? single.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? single.decode(Double.self) {
            self = .number(value)
        } else if let value = try? single.decode(String.self) {
            self = .string(value)
        } else if let value = try? single.decode([HVACRawJSON].self) {
            self = .array(value)
        } else {
            self = .object(try single.decode([String: HVACRawJSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .null: try single.encodeNil()
        case .bool(let value): try single.encode(value)
        case .number(let value): try single.encode(value)
        case .string(let value): try single.encode(value)
        case .array(let value): try single.encode(value)
        case .object(let value): try single.encode(value)
        }
    }
}
