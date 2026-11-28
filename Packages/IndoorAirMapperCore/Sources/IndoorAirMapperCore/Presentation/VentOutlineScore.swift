import Foundation
import simd

/// Task 130 (the AR testing plan, task A4, section 4e): the numbers that score the vent outlines of one scan, so each
/// build's vent behaviour on a real walk can be compared. They go only to the flight recorder, as one line at the
/// scan's end (`recorderLine`); no screen shows them.
///
/// What counts:
/// - `shown`: the outlines the app drew by itself during the scan, each candidate once, only candidates first seen in
///   this scan (review 1: on a Scan Again the capture before is not counted). A vent the tracker split into two
///   candidates counts twice.
/// - `kept`, `rejected`, `takenBack`: of those, the ones still marked as a vent when the scan ended (a tap keeps it),
///   the ones the X dismissed, and the ones marked and then taken back with the check (not marked at the end).
/// - `added`: the outlines the person brought up by tapping again and again on a vent the app had not outlined
///   (`ScanTapBringUpRule`). One the app had outlined by itself before stays in `shown` as well.
/// - `cameBack`: of the outlines shown, the ones that went while they could still be drawn in the picture and were
///   drawn again later, each once however often it flickered. Not counted: going because the iPad turned away,
///   because of the X or a mark taken back, or because another outline took its spot (one outline per spot, review 1).
///   An outline the cap of six pushed out does count: it really goes off the screen.
/// - `secondsToOutline`, `secondsToOutlineMax`: the seconds from a candidate's first sighting to its first outline,
///   the middle value (median) and the largest, over the outlines shown.
///
/// Times are the vent search's clock (`HVACCandidate.firstSeen`). The numbers are about the screen and the taps, not
/// about any building.
public struct VentOutlineScore: Equatable, Sendable {
    public static let linePrefix = "vent score:"

    /// How the capture ended, so a cancelled one can be told from a full walk.
    public enum CaptureEnd: String, Equatable, Sendable {
        case finished, cancelled, failed
    }

    /// The scan's numbers, as written in the line.
    public struct Summary: Equatable, Sendable {
        public var shown: Int
        public var kept: Int
        public var rejected: Int
        public var takenBack: Int
        public var added: Int
        public var cameBack: Int
        /// The seconds from first seen to outlined of each outline shown, in the order they were first drawn.
        public var timed: [Double]
        public var secondsToOutline: Double? { VentOutlineScore.median(timed) }
        public var secondsToOutlineMax: Double? { timed.max() }
    }

    /// When the scan's outlines started, on the vent search's clock. A first sighting before it is of an earlier scan.
    public let startedAt: TimeInterval
    /// The outlines the app drew by itself, in the order they were first drawn, and the seconds each took.
    private var shownOrder: [UUID] = []
    private var secondsToOutline: [UUID: Double] = [:]
    private var addedIDs: Set<UUID> = []
    private var everMarked: Set<UUID> = []
    private var dismissedIDs: Set<UUID> = []
    /// A mark taken back: the outline may go on the next refresh because of the tap, until it is drawn again.
    private var wentByTap: Set<UUID> = []
    /// The outlines of the newest refresh, with their corners on the screen, and each outlined candidate as last
    /// handed in, for one no longer handed in.
    private var drawnNow: [UUID: [SIMD2<Float>]] = [:]
    private var lastCandidates: [UUID: HVACCandidate] = [:]
    /// Went while it could be drawn in the picture, and not drawn since.
    private var goneInView: Set<UUID> = []
    private var cameBackIDs: Set<UUID> = []

    public init(startedAt: TimeInterval) {
        self.startedAt = startedAt
    }

    /// The archive's own build number, or for a dev copy (which says build 1) the newest release notes entry's, the
    /// same rule as the visit score line of task 127, so the scorer ties both lines to one build.
    public static func buildNumber(bundleBuild: String?, newestNotesBuild: Int?) -> Int? {
        let own = bundleBuild.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if let own, own > 1 { return own }
        return newestNotesBuild ?? own
    }

    /// Review 2, minor 1: which copy the scan ran on, the same rule as the visit score line of task 127. A dev copy is
    /// installed from the same code right after a build is archived and takes that build's number, so `copy=dev` keeps
    /// it apart from the archive (`copy=release`).
    public enum Copy: String, Equatable, Sendable { case dev, release }

    public static func copy(bundleBuild: String?) -> Copy {
        let own = bundleBuild.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return (own ?? 0) > 1 ? .release : .dev
    }

    /// One refresh of the outlines: what is drawn now (`VentHighlightPlanner.scanHighlights`), the candidates it was
    /// drawn from, the camera of that refresh, the outlines taps brought up, and the time of the refresh's picture.
    public mutating func drawn(
        _ highlights: [VentHighlight], candidates: [HVACCandidate], camera: ViewCamera, broughtUp: Set<UUID>, at time: TimeInterval
    ) {
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        addedIDs.formUnion(broughtUp)
        var drawnIDs: [UUID: [SIMD2<Float>]] = [:]
        for highlight in highlights where drawnIDs[highlight.candidateID] == nil {
            let id = highlight.candidateID
            drawnIDs[id] = highlight.screenCorners
            wentByTap.remove(id)
            if let candidate = byID[id] { lastCandidates[id] = candidate }
            if secondsToOutline[id] == nil {
                // Brought up by taps before the app outlined it by itself: the taps decided when it showed.
                guard !broughtUp.contains(id) else { continue }
                // Review 1, important 1: only a candidate first seen in this scan, on this clock.
                guard let firstSeen = byID[id]?.firstSeen, firstSeen.isFinite, firstSeen >= startedAt, firstSeen <= time else { continue }
                secondsToOutline[id] = time - firstSeen
                shownOrder.append(id)
            } else if goneInView.remove(id) != nil {
                cameBackIDs.insert(id)
            }
        }
        for (id, corners) in drawnNow where drawnIDs[id] == nil && secondsToOutline[id] != nil {
            guard !dismissedIDs.contains(id), !wentByTap.contains(id) else { continue }
            // Review 1, important 2: another outline on the same spot took its place, so one stood there all along.
            guard !drawnIDs.values.contains(where: { VentHighlightPlanner.coversTheSameSpot(corners, $0) }) else { continue }
            // Review 1, minor 3: the planner's own test of whether it could be drawn from this camera.
            if let candidate = byID[id] ?? lastCandidates[id], VentHighlightPlanner.isDrawable(candidate, camera: camera) {
                goneInView.insert(id)
            }
        }
        drawnNow = drawnIDs
    }

    /// A tap that marked the outline as a vent.
    public mutating func marked(_ id: UUID) {
        everMarked.insert(id)
    }

    /// A mark taken back (the check, or a second tap). The outline may go because of it, which is not a flicker.
    public mutating func unmarked(_ id: UUID) {
        wentByTap.insert(id)
    }

    /// The X on the outline.
    public mutating func dismissed(_ id: UUID) {
        dismissedIDs.insert(id)
        goneInView.remove(id)
    }

    /// Repeated taps brought up a hidden candidate's outline (review 1, minor 7: counted at once, not at the next
    /// refresh).
    public mutating func broughtUp(_ id: UUID) {
        addedIDs.insert(id)
    }

    /// The numbers, with the outlines still marked when the scan ended.
    public func summary(marked: [UUID]) -> Summary {
        let shown = Set(shownOrder)
        let marks = Set(marked)
        let kept = shown.intersection(marks)
        let rejected = shown.intersection(dismissedIDs).subtracting(marks)
        let takenBack = shown.intersection(everMarked).subtracting(marks).subtracting(dismissedIDs)
        return Summary(
            shown: shown.count, kept: kept.count, rejected: rejected.count, takenBack: takenBack.count, added: addedIDs.count,
            cameBack: cameBackIDs.count, timed: shownOrder.compactMap { secondsToOutline[$0] }
        )
    }

    /// The flight recorder's line at the scan's end: space separated `key=value` words in a fixed order, as the visit
    /// score line of task 127 writes them: the build first (left out when unknown), the copy, how the capture ended, the counts,
    /// then the seconds with one decimal, a point and "s" (left out when no outline gave one).
    public func recorderLine(marked: [UUID], build: Int?, copy: Copy, ended: CaptureEnd) -> String {
        let summary = summary(marked: marked)
        var fields: [String] = []
        if let build { fields.append("build=\(build)") }
        fields.append("copy=\(copy.rawValue)")
        fields.append("ended=\(ended.rawValue)")
        fields += [
            "shown=\(summary.shown)", "kept=\(summary.kept)", "rejected=\(summary.rejected)", "takenBack=\(summary.takenBack)",
            "added=\(summary.added)", "cameBack=\(summary.cameBack)",
        ]
        if let median = summary.secondsToOutline { fields.append("secondsToOutline=\(String(format: "%.1f", median))s") }
        if let largest = summary.secondsToOutlineMax { fields.append("secondsToOutlineMax=\(String(format: "%.1f", largest))s") }
        return Self.linePrefix + " " + fields.joined(separator: " ")
    }

    /// The middle value; of an even count, the middle of the two middle ones.
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
