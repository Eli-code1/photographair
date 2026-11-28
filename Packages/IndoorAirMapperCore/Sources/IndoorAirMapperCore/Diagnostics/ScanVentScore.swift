import Foundation

/// Task 126 (with task 130): the vent outlines of one scan, from the "vent score:" line a build writes in the hvac
/// area at the end of a scan's outlines:
/// `vent score: build=103 ended=finished shown=5 kept=3 rejected=1 takenBack=0 added=1 cameBack=2 secondsToOutline=1.4s
/// secondsToOutlineMax=3.9s` (the seconds with or without the "s"; `build` and `ended` may be missing in an early form).
/// A value of `none` (no outline gave a time) or one that isn't a number stays nil and prints as "not logged".
/// Scans are kept apart from the camera visits (`VisitScore`). A scan that was cancelled or failed is listed but left
/// out of the comparisons.
public struct ScanVentScore: Equatable, Sendable {
    /// The first 8 characters of the scan's room id, from the scan's "beginRoom" line, or else from the next "endRoom".
    public var roomID: String?
    public var at: Date?
    /// The build the line names (`build=103`), like the visit score line's, or else the launch line's `releaseBuild=`.
    public var build: Int?
    /// The build came from the launch line, not from the scan's own line.
    public var buildFromLaunchLine = false
    /// How the scan ended: "finished", "cancelled" or "failed"; nil when the line doesn't say.
    public var ended: String?
    public var shown: Int?
    public var kept: Int?
    public var rejected: Int?
    public var takenBack: Int?
    public var added: Int?
    public var cameBack: Int?
    public var secondsToOutline: Double?
    public var secondsToOutlineMax: Double?

    public init() {}

    /// A scan that ended cancelled or failed doesn't count in the comparisons. One whose line doesn't say counts.
    public var countsInComparisons: Bool {
        ended != "cancelled" && ended != "failed"
    }

    /// Kept outlines out of the outlines shown; nil when none was shown.
    public var keptShare: Double? {
        guard let shown, shown > 0, let kept else { return nil }
        return Double(kept) / Double(shown)
    }
}

public enum ScanVentScorer {
    public static func scans(inLog text: String) -> [ScanVentScore] {
        var scans: [ScanVentScore] = []
        var scanRoom: String?
        var releaseBuild: Int?
        /// Scans read since the last beginRoom with no room of their own yet, waiting for an endRoom.
        var waiting: [Int] = []
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            guard let line = VisitScorer.Line(raw) else { continue }
            let message = line.message
            if message.hasPrefix("launch version") {
                scanRoom = nil
                waiting = []
                releaseBuild = VisitScorer.launchReleaseBuild(message)
            } else if message.hasPrefix("beginRoom") {
                scanRoom = VisitScorer.roomID(in: message)
                waiting = []
            } else if message.hasPrefix("endRoom") {
                let room = VisitScorer.roomID(in: message)
                for index in waiting where scans[index].roomID == nil { scans[index].roomID = room }
                waiting = []
            } else if line.category == "hvac", message.hasPrefix("vent score:") {
                var scan = read(message)
                scan.at = line.time
                scan.roomID = scanRoom
                if scan.build == nil, let releaseBuild {
                    scan.build = releaseBuild
                    scan.buildFromLaunchLine = true
                }
                scans.append(scan)
                if scanRoom == nil { waiting.append(scans.count - 1) }
            }
        }
        return scans
    }

    static func read(_ message: String) -> ScanVentScore {
        func count(_ key: String) -> Int? { VisitScorer.numberValue(key, in: message).flatMap(VisitScorer.whole) }
        func seconds(_ key: String) -> Double? { VisitScorer.numberValue(key, in: message).flatMap { $0.isFinite ? $0 : nil } }
        var scan = ScanVentScore()
        scan.build = count("build")
        if let ended = VisitScorer.value("ended", in: message), ["finished", "cancelled", "failed"].contains(ended) {
            scan.ended = ended
        }
        scan.shown = count("shown")
        scan.kept = count("kept")
        scan.rejected = count("rejected")
        scan.takenBack = count("takenBack")
        scan.added = count("added")
        scan.cameBack = count("cameBack")
        scan.secondsToOutline = seconds("secondsToOutline")
        scan.secondsToOutlineMax = seconds("secondsToOutlineMax")
        return scan
    }
}

/// Task 126 (with task 130): the vents table of a card and its Better, Same or Worse lines, by the same room by room
/// rule as the visits (`VisitReportCard`): each verdict needs at least two rooms that agree, else Can't tell.
public extension VisitReportCard {
    struct ScanFeature: Sendable {
        public let name: String
        public let unit: String
        public let lowerIsBetter: Bool
        public let value: @Sendable (ScanVentScore) -> Double?
    }

    /// Better is a higher kept share, fewer outlines that came back, a shorter time to an outline, and fewer vents
    /// added by hand (the ones the outlines missed).
    static let scanFeatures: [ScanFeature] = [
        ScanFeature(name: "Vent outlines kept (share of shown)", unit: "", lowerIsBetter: false) { $0.keptShare },
        ScanFeature(name: "Vent outlines that came back", unit: "", lowerIsBetter: true) { $0.cameBack.map(Double.init) },
        ScanFeature(name: "Seconds to a vent outline", unit: "s", lowerIsBetter: true) { $0.secondsToOutline },
        // Review 3, M4: a build can keep a larger share of fewer outlines and miss vents; the ones added by hand say so.
        ScanFeature(name: "Vents added by hand", unit: "", lowerIsBetter: true) { $0.added.map(Double.init) },
    ]

    static func compare(_ feature: ScanFeature, now: [ScanVentScore], before: [ScanVentScore],
                        rooms names: VisitRoomNames = VisitRoomNames()) -> Comparison {
        let counted = { (scans: [ScanVentScore]) in scans.filter(\.countsInComparisons).map { ($0.roomID, feature.value($0)) } }
        return compareRooms(name: feature.name, unit: feature.unit, lowerIsBetter: feature.lowerIsBetter,
                            now: counted(now), before: counted(before), rooms: names, what: "scan")
    }

    /// The vents table, one row per scan in order, and the scan lines against the previous build's scans.
    static func ventsMarkdown(scans: [ScanVentScore], previous: [ScanVentScore]?, rooms: inout VisitRoomNames) -> [String] {
        var lines = ["", "Vent outlines, from each scan's vent score line. Scans: \(scans.count).", ""]
        if !scans.isEmpty {
            lines.append("| Scan | Room | Ended | Shown | Kept | Rejected | Taken back | Added | Came back | Seconds to outline | Longest |")
            lines.append("|" + String(repeating: "---|", count: 11))
            for (index, scan) in scans.enumerated() {
                func count(_ value: Int?) -> String { value.map(String.init) ?? notLogged }
                func seconds(_ value: Double?) -> String { value.map { number($0, digits: 1) + " s" } ?? notLogged }
                let room = scan.roomID == nil ? notLogged : rooms.name(for: scan.roomID)
                let cells = [String(index + 1), room, scan.ended ?? notLogged, count(scan.shown), count(scan.kept), count(scan.rejected),
                             count(scan.takenBack), count(scan.added), count(scan.cameBack),
                             seconds(scan.secondsToOutline), seconds(scan.secondsToOutlineMax)]
                lines.append("| " + cells.joined(separator: " | ") + " |")
            }
        }
        if let previous {
            for scan in previous { _ = rooms.name(for: scan.roomID) }
            lines += ["", "Vent outlines compared with the previous build, room by room (each verdict needs two rooms that agree; "
                + "cancelled and failed scans are left out). The test rooms are frozen, scanned once per series, so a room "
                + "rarely has two scans in one build and these lines usually read Can't tell. The held-out picture measure "
                + "in docs/VENT-DETECTOR.md stays the judge of vents.", ""]
            lines += scanFeatures.map { compare($0, now: scans, before: previous, rooms: rooms).line }
        }
        return lines
    }
}
