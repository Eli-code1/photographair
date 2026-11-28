import Foundation
import simd

/// One stable candidate as the review screen shows it (spec §34).
public struct HVACCandidateRow: Identifiable, Equatable, Sendable {
    public var candidate: HVACCandidate
    public var score: HVACCandidateScore
    public var contextText: String
    /// Task 56, the first line of the row: "Ceiling, 0.6 by 0.6 m".
    public var placeAndSizeText: String
    /// One word: "Likely", "Possible", "Unlikely". Design A: for Settings, Diagnostics only, never on
    /// the list (CLAUDE.md: no scores on user screens).
    public var confidenceText: String
    /// The candidate's number on this screen, in the list, the pictures, and the 3D view.
    public var number: Int
    /// "Rejected before". Nil when there is nothing to add.
    public var note: String?
    /// Task 33: the rejection this row is, when the user rejected the thing before. Such a row is
    /// listed under "Less likely", is not counted as a possible vent, and can be brought back.
    public var rejectedBefore: UUID?
    /// Task 56: the strongest reasons for and against, folded under "Why" in the details only
    /// (`HVACCandidateWhy`). The pictures' facts, the answers, and the look of tasks 33, 40, 41
    /// and 52 speak here through their points.
    public var whyReasons: [String]
    public var id: UUID { candidate.id }

    /// The second line of the row: "Rejected before" for such a row, and nothing else. Design A
    /// (review D, I3): the word of confidence left the list.
    public var secondLineText: String? { note }

    public init(candidate: HVACCandidate, score: HVACCandidateScore, contextText: String, placeAndSizeText: String, confidenceText: String, number: Int = 0, note: String? = nil, rejectedBefore: UUID? = nil, whyReasons: [String] = []) {
        self.candidate = candidate
        self.score = score
        self.contextText = contextText
        self.placeAndSizeText = placeAndSizeText
        self.confidenceText = confidenceText
        self.number = number
        self.note = note
        self.rejectedBefore = rejectedBefore
        self.whyReasons = whyReasons
    }
}

public struct HVACCandidateList: Equatable, Sendable {
    /// Medium and high, best first.
    public var likely: [HVACCandidateRow]
    /// Low, and what did not fit in the first list, shown in a collapsed "Less likely" section.
    public var lessLikely: [HVACCandidateRow]
    /// Task 36: stable candidates that were seen but are not offered, with the reason. Not shown.
    public var setAside: [HVACSetAsideCandidate]
    /// Task 58: what the user dismissed with the X during the scan, in a folded group at the
    /// bottom, each with "Bring Back". Not offered and not counted.
    public var dismissed: [HVACCandidateRow]

    public init(likely: [HVACCandidateRow] = [], lessLikely: [HVACCandidateRow] = [], setAside: [HVACSetAsideCandidate] = [], dismissed: [HVACCandidateRow] = []) {
        self.likely = likely
        self.lessLikely = lessLikely
        self.setAside = setAside
        self.dismissed = dismissed
    }

    /// Task 58: the group is shown only when it has a row.
    public var hasDismissedGroup: Bool { !dismissed.isEmpty }

    /// Task 66: set by `HVACScanMarks.group`, whose rest keeps the count of the whole list.
    public var countOverride: Int?

    /// Possible vents: the rows the user has not rejected before.
    public var count: Int { countOverride ?? (likely + lessLikely).filter { $0.rejectedBefore == nil }.count }
    /// No row at all, not even one rejected before.
    public var isEmpty: Bool { likely.isEmpty && lessLikely.isEmpty }
        /// Design A (review D, I1): the screen's title, "Possible Vents (3)". No count in a box of its own.
    public var headline: String { HVACCandidateText.listTitle(count: count) }

    public func row(for candidateID: UUID) -> HVACCandidateRow? {
        (likely + lessLikely).first { $0.id == candidateID }
    }
}

/// Numbers candidates in the order they first appear and keeps each number for as long as the
/// screen is open, so resolving candidate 2 does not turn candidate 3 into 2.
public struct HVACCandidateNumbering: Equatable, Sendable {
    private var numbers: [UUID: Int] = [:]
    private var next = 1

    public init() {}

    public mutating func assign(_ ids: [UUID]) {
        for id in ids where numbers[id] == nil {
            numbers[id] = next
            next += 1
        }
    }

    public func number(for id: UUID) -> Int? {
        numbers[id]
    }
}

/// Decides which candidates the review screen lists and in which section. Scoring happens here,
/// when the screen opens, because the floor and ceiling heights of the room exist only after the scan.
public enum HVACCandidateListBuilder {
    /// `annotations`: the room's saved annotations. A candidate near a rejected spot or near ANY
    /// saved HVAC feature (confirmed or placed by hand) is not listed, so a resolved vent is never
    /// offered twice, even when hvac-candidates.json could not be updated (spec §33, §166).
    public static func build(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        annotations: RoomAnnotations,
        geometry: RoomGeometry? = nil,
        levels: RoomLevelParts? = nil,
        roomScanCompletedAt: Date? = nil,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        locale: Locale = .current,
        dismissedDuringScan: [HVACCandidate] = [],
        marked: Set<UUID> = []
    ) -> HVACCandidateList {
        var numbering = HVACCandidateNumbering()
        return build(
            candidates: candidates, context: context, annotations: annotations, geometry: geometry, levels: levels, numbering: &numbering,
            roomScanCompletedAt: roomScanCompletedAt, scorer: scorer, locale: locale, dismissedDuringScan: dismissedDuringScan,
            marked: marked
        )
    }

    /// Task b120: faces down and lies under the room's known ceiling. Without the ceiling's height nothing is said.
    static func isUnderTheCeiling(_ candidate: HVACCandidate, context: RoomSpatialContext) -> Bool {
        guard let ceilingY = context.ceilingY, candidate.normal.y < -0.8 else { return false }
        return candidate.center.y < ceilingY
    }

    /// Rules (Task 18, from the owner's real scans): one whose position spread is above
    /// `maximumPositionSpreadMeters` got a note and went to "Less likely" (since Task 36 neither); the main section lists ceiling
    /// candidates first, then upper wall, then the rest by score.
    ///
    /// Task 36: which candidates may be offered at all is `HVACCandidateSelection`'s (size, the
    /// room model in `geometry`, the same thing seen twice). The main section lists at most
    /// `maximumLikelyCandidates`; the rest goes to "Less likely".
    public static func build(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        annotations: RoomAnnotations,
        geometry: RoomGeometry? = nil,
        levels: RoomLevelParts? = nil,
        numbering: inout HVACCandidateNumbering,
        roomScanCompletedAt: Date? = nil,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        locale: Locale = .current,
        dismissedDuringScan: [HVACCandidate] = [],
        marked: Set<UUID> = []
    ) -> HVACCandidateList {
        // Task 58: a candidate dismissed during the scan is listed only in its own group.
        let dismissedIDs = Set(dismissedDuringScan.map(\.id))
        let candidates = candidates.filter { !dismissedIDs.contains($0.id) }
        // Task 33, the room remembers. A candidate at a saved vent is not offered. A candidate at
        // a spot the user rejected (same place, facing the same way, same scan) is not offered as
        // new: it is listed as "Rejected before". A rejection whose thing the detector does not
        // list any more (it leaves hvac-candidates.json when rejected) is listed from its record.
        // Task 142: `levels` are the level parts of the floor and the ceiling the mesh measured (level-points.json).
        let rules = HVACCandidateRoomRules(geometry: geometry, levels: levels)
        let roomHeights = geometry?.spatialContext
        let unresolved = candidates
            // Task b119: a candidate the person tapped is listed even when a save set it aside.
            .filter { ($0.status == .stable || marked.contains($0.id)) && isFinite($0) }
            .filter { !HVACRoomMemory.isNearSavedVent($0, in: annotations) }
        let selection = HVACCandidateSelection.select(unresolved, rules: rules, marked: marked)
        let listable = selection.kept
        // Task 67: the wall vents kept behind furniture, for their Why.
        var behindFurniture = selection.behindFurniture
        var matchedRejections = Set<UUID>()
        var entries: [(candidate: HVACCandidate, rejection: UUID?)] = listable.map { candidate in
            let rejection = HVACRoomMemory.rejection(near: candidate, in: annotations, roomScanCompletedAt: roomScanCompletedAt)
            if let rejection { matchedRejections.insert(rejection.id) }
            return (candidate, rejection?.id)
        }
        let listedIDs = Set(entries.map(\.candidate.id))
        for rejection in annotations.rejectedHVACCandidates where !matchedRejections.contains(rejection.id) {
            guard rejection.isComparable(withScanCompletedAt: roomScanCompletedAt), let recorded = rejection.candidate,
                  !listedIDs.contains(recorded.id), isFinite(recorded),
                  !HVACRoomMemory.isNearSavedVent(recorded, in: annotations),
                  case let reselected = HVACCandidateSelection.select([recorded], rules: rules),
                  var snapshot = reselected.kept.first else { continue }
            behindFurniture.formUnion(reselected.behindFurniture)
            snapshot.status = .stable
            entries.append((snapshot, rejection.id))
        }
        func row(_ candidate: HVACCandidate, rejection: UUID?) -> HVACCandidateRow {
            // Task 142: scored at the floor under it and the ceiling over it when they aren't the room's own heights (a
            // lowered part of the ceiling, a raised part of the floor); otherwise with `context`, as before.
            let local = rules?.spatialContext(for: candidate)
            let placeContext = local.flatMap { $0 == roomHeights ? nil : $0 } ?? context
            let score = scorer.score(candidate, context: placeContext)
            // Task 36: no note for an unsteady position any more. The owner's real vents were
            // seen in parts and read unsteady; the note worried about a vent that was there,
            // and a calm row has two lines.
            let note = rejection != nil ? HVACAnswerText.rejectedBeforeNote : nil
            return HVACCandidateRow(
                candidate: candidate,
                score: score,
                contextText: HVACCandidateText.context(score.surfaceContext),
                placeAndSizeText: HVACCandidateText.placeAndSize(
                    score.surfaceContext, facesDown: isUnderTheCeiling(candidate, context: placeContext),
                    widthMeters: Double(candidate.widthMeters), heightMeters: Double(candidate.heightMeters)
                ),
                confidenceText: HVACCandidateText.confidence(score.level),
                note: note,
                rejectedBefore: rejection,
                whyReasons: HVACCandidateWhy.reasons(for: score, isBehindFurniture: behindFurniture.contains(candidate.id))
            )
        }
        let rows = entries
            .map { row($0.candidate, rejection: $0.rejection) }
            .sorted(by: isListedBefore)
        // Task 36: an unsteady position is said in the note but no longer moves the candidate:
        // a vent seen in parts wanders within its own size.
        let isLessLikely: (HVACCandidateRow) -> Bool = { $0.score.level == .low || $0.rejectedBefore != nil }
        let ranked = rows.filter { !isLessLikely($0) }.sorted {
            locationRank($0) != locationRank($1) ? locationRank($0) < locationRank($1) : isListedBefore($0, $1)
        }
        var likely = Array(ranked.prefix(HVACDetectionConstants.maximumLikelyCandidates))
        // What did not fit comes first under "Less likely": it is still better than the low ones.
        var lessLikely = Array(ranked.dropFirst(HVACDetectionConstants.maximumLikelyCandidates)) + rows.filter(isLessLikely)
        // Task 58: the same two lines, as the user saw them during the scan, in the order dismissed.
        var dismissed = dismissedDuringScan.filter(isFinite).map { row($0, rejection: nil) }
        numbering.assign((likely + lessLikely + dismissed).map(\.id))
        for index in likely.indices { likely[index].number = numbering.number(for: likely[index].id) ?? 0 }
        for index in lessLikely.indices { lessLikely[index].number = numbering.number(for: lessLikely[index].id) ?? 0 }
        for index in dismissed.indices { dismissed[index].number = numbering.number(for: dismissed[index].id) ?? 0 }
        return HVACCandidateList(likely: likely, lessLikely: lessLikely, setAside: selection.setAside, dismissed: dismissed)
    }

    /// Vents are mostly on ceilings and high on walls (spec §30). Within a rank the score decides.
    private static func locationRank(_ row: HVACCandidateRow) -> Int {
        switch row.score.surfaceContext {
        case .ceiling: return 0
        case .upperWall: return 1
        case .lowerWall, .floor, .furnitureHeightSurface, .unknown: return 2
        }
    }

    /// Best score first. Ties go to the candidate seen more often, then to the id, so the order
    /// never jumps around between two openings of the screen.
    private static func isListedBefore(_ a: HVACCandidateRow, _ b: HVACCandidateRow) -> Bool {
        if a.score.total != b.score.total { return a.score.total > b.score.total }
        if a.candidate.observationCount != b.candidate.observationCount {
            return a.candidate.observationCount > b.candidate.observationCount
        }
        return a.id.uuidString < b.id.uuidString
    }

    private static func isFinite(_ candidate: HVACCandidate) -> Bool {
        let vectors = [candidate.center.simd, candidate.normal.simd]
        return vectors.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
            && candidate.widthMeters.isFinite && candidate.heightMeters.isFinite
            && candidate.widthMeters > 0 && candidate.heightMeters > 0
    }
}

/// Every text of the HVAC candidate review screen. Spec texts are verbatim.
public enum HVACCandidateText {
    public struct Choice<Value: Sendable & Equatable>: Equatable, Sendable {
        public var title: String
        public var value: Value

        public init(title: String, value: Value) {
            self.title = title
            self.value = value
        }
    }

    /// Task b107 (the owner, 2026-11-18): "Vents Found (4)" read as four vents found, when it meant four
    /// possible vents still to answer. The one name of the list, read by the room screen's row, the
    /// camera screen's tool and the scan-finished screen, so a change of words is one line here.
    public static let title = "Possible Vents"
    public static let confirmSheetTitle = "Is This a Vent?"
    public static let noPicture = "No picture"
    public static let showInRoom = "Show in Room"
    public static let unsteadyNote = "Position was unsteady"
    public static let roomViewTitle = "Vents in the Room"
    public static let noRoomModel = "This room has no saved room model, so the vents can't be shown in 3D."

    public static func candidateTitle(_ number: Int) -> String {
        "Vent \(number)"
    }
    /// Design E (review D, N1, N2): the title says what failed; the text is one paragraph.
    public static let errorTitle = AlertTitles.changeNotSaved
    public static let saveFailedMessage = "Couldn't save that change; try again. Your project is still saved."
    public static let loadFailedMessage = "Couldn't load the possible vents. Your project is still saved, and you can still add vents by hand."
    public static let detectionStoppedMessage = "Finding vents has stopped, but you can still add them by hand."
    public static let detectionPausedMessage = "Finding vents is paused because the saved samplers and vents couldn't be read."
    /// Review of task 96, L1: hvac-candidates.json, not the samplers and vents, couldn't be read (audit PIPE-6).
    public static let listUnreadableMessage = "Finding vents is paused because the list of possible vents couldn't be read. You can still add vents by hand."
    // Spec §139, verbatim.
    public static let emptyTitle = "No vents were found."
    public static let emptyMessage = "You can add them by hand."
    public static let addFeature = "Add a Vent"
    // Spec §36.
    public static let addMissedFeature = "Add a Vent"
    /// Design A (review D, I5): the rows the app is unsure of, folded at the bottom.
    public static let lessLikelySection = "Others"

    public static func othersTitle(count: Int) -> String {
        "\(lessLikelySection) (\(count))"
    }

    /// Design A (review D, I4): what the user decides, in his words.
    public static let ventButton = "Vent"
    public static let notAVentButton = "Not a Vent"

    public static func listTitle(count: Int) -> String {
        "\(title) (\(count))"
    }
    /// Task 58: the folded group of what the X dismissed during the scan.
    public static let dismissedSection = "Dismissed during the scan"
    public static let alignmentWarning = "The room model may not line up with the camera view, so the possible vents from this scan may sit in the wrong place."

    public static let typeChoices: [Choice<HVACType>] = [
        // Task b102: the lab's ontology's labels (OntologyScreenWordsTests); the saved words don't change.
        Choice(title: "Supply Air", value: .supply),
        Choice(title: "Return Air", value: .returnAir),
        Choice(title: "Exhaust Air", value: .exhaust),
        // Fix round: Title Case like the other choices of this control; "Not sure" stays in sentences.
        Choice(title: AppWords.notSureChoice, value: .unknown),
    ]
    public static let defaultType = HVACType.unknown

    /// Spec §41: the way the air blows is asked, and kept, only for supplies.
    public static func asksDischargePattern(for type: HVACType) -> Bool {
        type == .supply
    }

    public static func context(_ context: HVACSurfaceContext) -> String {
        switch context {
        case .ceiling: return "Ceiling"
        case .upperWall: return "Upper wall"
        case .lowerWall: return "Lower wall"
        case .floor: return "Floor"
        case .furnitureHeightSurface: return "Furniture height surface"
        case .unknown: return "Location unknown"
        }
    }

    /// Task 56, the first line of a row: where and how big. Display only; files keep meters (spec §80).
    /// Task b80 (item 14): the size in the one spelling of screens, "Ceiling, 61 × 61 cm".
    public static func placeAndSize(_ place: HVACSurfaceContext, widthMeters: Double, heightMeters: Double) -> String {
        "\(context(place)), \(VentSizeText.onScreen(widthMeters: widthMeters, heightMeters: heightMeters))"
    }

    /// Task b120: a down-facing one the scorer can't put on the ceiling (a register on a duct, 0.44 m under the
    /// ceiling in Eli's build 92 test) is "Under the ceiling", not "Location unknown". Display only: the saved
    /// surface context stays unknown.
    public static let underCeiling = "Under the ceiling"

    public static func placeAndSize(_ place: HVACSurfaceContext, facesDown: Bool, widthMeters: Double, heightMeters: Double) -> String {
        guard place == .unknown, facesDown else { return placeAndSize(place, widthMeters: widthMeters, heightMeters: heightMeters) }
        return "\(underCeiling), \(VentSizeText.onScreen(widthMeters: widthMeters, heightMeters: heightMeters))"
    }

    /// Spec §31: a level, never a number. Task 56: one word.
    public static let confidenceWords = ["Likely", "Possible", "Unlikely"]

    public static func confidence(_ level: HVACConfidenceLevel) -> String {
        switch level {
        case .high: return confidenceWords[0]
        case .medium: return confidenceWords[1]
        case .low: return confidenceWords[2]
        }
    }
}

/// Task 58, "Bring Back" of a candidate dismissed during the scan: it leaves the dismissed ones and
/// is offered again, once.
public enum HVACDismissedCandidates {
    public static func bringBack(_ candidateID: UUID, from dismissed: inout [HVACCandidate], into candidates: inout [HVACCandidate]) {
        guard let index = dismissed.firstIndex(where: { $0.id == candidateID }) else { return }
        var candidate = dismissed.remove(at: index)
        // Review of task 91, finding 7: offered at every later opening too.
        candidate.broughtBack = true
        if !candidates.contains(where: { $0.id == candidateID }) { candidates.append(candidate) }
    }
}
