import Foundation
import simd

/// Task 130 (the AR testing plan, task A4, section 4e): the numbers that score the vent outlines of one scan, so each
/// build's vent behaviour on a real walk can be compared. They go only to the flight recorder, as one line at the
/// scan's end (`recorderLine`); no screen shows them.
///
/// What counts:
/// - `shown`: the outlines the app drew by itself during the scan, each candidate once. A vent the tracker split into
///   two candidates counts twice.
/// - `kept`, `rejected`, `takenBack`: of those, the ones still marked as a vent when the scan ended (a tap keeps it),
///   the ones the X dismissed, and the ones marked and then taken back with the check (not marked at the end).
/// - `added`: the outlines the person brought up by tapping again and again on a vent the app had not outlined
///   (`ScanTapBringUpRule`). One the app had outlined by itself before stays in `shown` as well.
/// - `cameBack`: of the outlines shown, the ones that went while their vent was still in the picture and were drawn
///   again later, each once however often it flickered. An outline that goes because the iPad turned away, or because
///   the X took it, is not counted.
/// - `secondsToOutline`, `secondsToOutlineMax`: the seconds from a candidate's first sighting to its first outline,
///   the middle value (median) and the largest, over the outlines shown whose first sighting is of this scan.
///
/// Times are the vent search's clock (`HVACCandidate.firstSeen`). The numbers are about the screen and the taps, not
/// about any building.
public struct VentOutlineScore: Equatable, Sendable {
    public static let linePrefix = "vent score:"

    /// The scan's numbers, as written in the line.
    public struct Summary: Equatable, Sendable {
        public var shown: Int
        public var kept: Int
        public var rejected: Int
        public var takenBack: Int
        public var added: Int
        public var cameBack: Int
        /// The seconds from first seen to outlined of each timed outline, in the order they were first drawn.
        public var timed: [Double]
        public var secondsToOutline: Double? { VentOutlineScore.median(timed) }
        public var secondsToOutlineMax: Double? { timed.max() }
    }

    /// When the scan's outlines started, on the vent search's clock. A first sighting before it is of an earlier scan.
    public let startedAt: TimeInterval
    /// The outlines the app drew by itself, in the order they were first drawn, with that time.
    private var shownOrder: [UUID] = []
    private var firstDrawn: [UUID: TimeInterval] = [:]
    private var secondsToOutline: [UUID: Double] = [:]
    private var addedIDs: Set<UUID> = []
    private var everMarked: Set<UUID> = []
    private var dismissedIDs: Set<UUID> = []
    /// The outlines of the newest refresh, and the last place of each candidate outlined, for a candidate no longer
    /// handed in.
    private var drawnNow: Set<UUID> = []
    private var lastCenters: [UUID: SIMD3<Float>] = [:]
    /// Went while in the picture and not drawn since.
    private var goneInView: Set<UUID> = []
    private var cameBackIDs: Set<UUID> = []

    public init(startedAt: TimeInterval) {
        self.startedAt = startedAt
    }

    /// One refresh of the outlines: what is drawn now (`VentHighlightPlanner.scanHighlights`), the candidates it was
    /// drawn from, the camera of that refresh, the outlines taps brought up, and the time of the refresh's picture.
    public mutating func drawn(
        _ highlights: [VentHighlight], candidates: [HVACCandidate], camera: ViewCamera, broughtUp: Set<UUID>, at time: TimeInterval
    ) {
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        addedIDs.formUnion(broughtUp)
        var drawnIDs: Set<UUID> = []
        for highlight in highlights {
            let id = highlight.candidateID
            guard drawnIDs.insert(id).inserted else { continue }
            if let candidate = byID[id] { lastCenters[id] = candidate.center.simd }
            if firstDrawn[id] == nil {
                // Brought up by taps before the app outlined it by itself: the taps decided when it showed.
                guard !broughtUp.contains(id) else { continue }
                firstDrawn[id] = time
                shownOrder.append(id)
                if let firstSeen = byID[id]?.firstSeen, firstSeen.isFinite, firstSeen >= startedAt, firstSeen <= time {
                    secondsToOutline[id] = time - firstSeen
                }
            } else if goneInView.remove(id) != nil {
                cameBackIDs.insert(id)
            }
        }
        for id in drawnNow.subtracting(drawnIDs) where firstDrawn[id] != nil && !dismissedIDs.contains(id) {
            if let center = byID[id]?.center.simd ?? lastCenters[id], Self.isInPicture(center, camera: camera) {
                goneInView.insert(id)
            }
        }
        drawnNow = drawnIDs
    }

    /// A tap that marked the outline as a vent.
    public mutating func marked(_ id: UUID) {
        everMarked.insert(id)
    }

    /// The X on the outline.
    public mutating func dismissed(_ id: UUID) {
        dismissedIDs.insert(id)
        goneInView.remove(id)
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

    /// The flight recorder's line at the scan's end: space separated `key=value` words in a fixed order, seconds with
    /// one decimal and a point, "none" for a time no outline gave.
    public func recorderLine(marked: [UUID]) -> String {
        let summary = summary(marked: marked)
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "none" }
        return "\(Self.linePrefix) shown=\(summary.shown) kept=\(summary.kept) rejected=\(summary.rejected) "
            + "takenBack=\(summary.takenBack) added=\(summary.added) cameBack=\(summary.cameBack) "
            + "secondsToOutline=\(seconds(summary.secondsToOutline)) secondsToOutlineMax=\(seconds(summary.secondsToOutlineMax))"
    }

    /// The middle value; of an even count, the middle of the two middle ones.
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// The candidate's middle shows inside the picture, as the planner asks of an outline.
    static func isInPicture(_ point: SIMD3<Float>, camera: ViewCamera) -> Bool {
        guard let screen = camera.project(point) else { return false }
        return screen.x >= 0 && screen.y >= 0 && screen.x <= camera.viewportSize.x && screen.y <= camera.viewportSize.y
    }
}
