import Foundation

/// Task 126 (with task 130): the vent outlines of one scan, from the "vent score:" line a build writes in the hvac
/// area at the end of a scan's outlines:
/// `vent score: shown=5 kept=3 rejected=1 takenBack=0 added=1 cameBack=2 secondsToOutline=1.4 secondsToOutlineMax=3.9`.
/// A value of `none` (no outline gave a time) or one that isn't a number stays nil and prints as "not logged".
/// Scans are kept apart from the camera visits (`VisitScore`).
public struct ScanVentScore: Equatable, Sendable {
    /// The first 8 characters of the scan's room id, from the scan's "beginRoom" line, or else from the next "endRoom".
    public var roomID: String?
    public var at: Date?
    public var shown: Int?
    public var kept: Int?
    public var rejected: Int?
    public var takenBack: Int?
    public var added: Int?
    public var cameBack: Int?
    public var secondsToOutline: Double?
    public var secondsToOutlineMax: Double?

    public init() {}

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
        /// Scans read since the last beginRoom with no room of their own yet, waiting for an endRoom.
        var waiting: [Int] = []
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            guard let line = VisitScorer.Line(raw) else { continue }
            let message = line.message
            if message.hasPrefix("launch version") {
                scanRoom = nil
                waiting = []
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

    /// Better is a higher kept share, fewer outlines that came back, and a shorter time to an outline.
    static let scanFeatures: [ScanFeature] = [
        ScanFeature(name: "Vent outlines kept (share of shown)", unit: "", lowerIsBetter: false) { $0.keptShare },
        ScanFeature(name: "Vent outlines that came back", unit: "", lowerIsBetter: true) { $0.cameBack.map(Double.init) },
        ScanFeature(name: "Seconds to a vent outline", unit: "s", lowerIsBetter: true) { $0.secondsToOutline },
    ]

    static func compare(_ feature: ScanFeature, now: [ScanVentScore], before: [ScanVentScore],
                        rooms names: VisitRoomNames = VisitRoomNames()) -> Comparison {
        compareRooms(name: feature.name, unit: feature.unit, lowerIsBetter: feature.lowerIsBetter,
                     now: now.map { ($0.roomID, feature.value($0)) }, before: before.map { ($0.roomID, feature.value($0)) },
                     rooms: names, what: "scan")
    }

    /// The vents table, one row per scan in order, and the scan lines against the previous build's scans.
    static func ventsMarkdown(scans: [ScanVentScore], previous: [ScanVentScore]?, rooms: inout VisitRoomNames) -> [String] {
        var lines = ["", "Vent outlines, from each scan's vent score line: \(scans.count) scans.", ""]
        if !scans.isEmpty {
            lines.append("| Scan | Room | Shown | Kept | Rejected | Taken back | Added | Came back | Seconds to outline | Longest |")
            lines.append("|" + String(repeating: "---|", count: 10))
            for (index, scan) in scans.enumerated() {
                func count(_ value: Int?) -> String { value.map(String.init) ?? notLogged }
                func seconds(_ value: Double?) -> String { value.map { number($0, digits: 1) + " s" } ?? notLogged }
                let room = scan.roomID == nil ? notLogged : rooms.name(for: scan.roomID)
                let cells = [String(index + 1), room, count(scan.shown), count(scan.kept), count(scan.rejected),
                             count(scan.takenBack), count(scan.added), count(scan.cameBack),
                             seconds(scan.secondsToOutline), seconds(scan.secondsToOutlineMax)]
                lines.append("| " + cells.joined(separator: " | ") + " |")
            }
        }
        if let previous {
            for scan in previous { _ = rooms.name(for: scan.roomID) }
            lines += ["", "Vent outlines compared with the previous build, room by room (each verdict needs two rooms that agree):", ""]
            lines += scanFeatures.map { compare($0, now: scans, before: previous, rooms: rooms).line }
        }
        return lines
    }
}
