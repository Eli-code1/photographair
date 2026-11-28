import Foundation

/// Task 126: names rooms Room A, Room B, ... in the order they first appear, so a report card never shows a room's id
/// or name. Keep one for a whole series of cards and Room A stays the same room from build to build.
public struct VisitRoomNames: Sendable {
    private var order: [String] = []

    public init() {}

    public mutating func name(for id: String?) -> String {
        guard let id else { return "Not logged" }
        if !order.contains(id) { order.append(id) }
        let index = order.firstIndex(of: id) ?? 0
        return "Room " + Self.letters(index)
    }

    /// A, B, ..., Z, AA, AB, ...
    static func letters(_ index: Int) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var number = index
        var text = ""
        repeat {
            text = String(alphabet[number % 26]) + text
            number = number / 26 - 1
        } while number >= 0
        return text
    }
}

/// Task 126: the report card of one build's visits, as plain Markdown: a table with one row per visit, a table of the
/// "visit score:" line's keys, and, when the previous build's visits are given, one line per feature saying Better,
/// Same or Worse.
///
/// The comparison rule, kept simple on purpose:
/// - Each build's value of a feature is the middle value (the median) of its visits that logged it.
/// - The band is the spread (largest minus smallest) of the visits of one build: the larger of the two builds'
///   spreads, counting only a build with at least two visits that logged it.
/// - The change is "Same" when it is no bigger than the band, otherwise "Better" or "Worse" by the feature's
///   direction. With one visit in each build there is no band, so the line says "Can't tell".
public enum VisitReportCard {
    /// The keys of the "visit score:" line the card shows as columns (plan section 4f).
    public static let summaryKeys = [
        "greenSupport", "overhang", "spotError", "ghostMoves", "arrowsOnFurniture", "arrowsPastWalls", "noWayShown",
    ]

    public struct Feature: Sendable {
        public let name: String
        public let unit: String
        public let lowerIsBetter: Bool
        public let value: @Sendable (VisitScore) -> Double?
    }

    public static let features: [Feature] = [
        Feature(name: "Room found", unit: "s", lowerIsBetter: true) { $0.roomFoundSeconds },
        Feature(name: "Placing open", unit: "s", lowerIsBetter: true) { $0.placingOpenSeconds },
        Feature(name: "Shift at the check", unit: "cm", lowerIsBetter: true) { $0.shiftMeters.map { abs($0) * 100 } },
        Feature(name: "Closest to the spot", unit: "m", lowerIsBetter: true) { $0.closestMeters },
        Feature(name: "Ghost moves", unit: "", lowerIsBetter: true) { $0.ghostMoves.map(Double.init) },
        Feature(name: "Ghost moves in the busiest 10 s", unit: "", lowerIsBetter: true) { $0.ghostMostIn10Seconds.map(Double.init) },
        Feature(name: "Largest base jump", unit: "cm", lowerIsBetter: true) { $0.largestBaseJumpMeters.map { $0 * 100 } },
        Feature(name: "Green support", unit: "", lowerIsBetter: false) { VisitReportCard.summaryNumber("greenSupport", of: $0) },
        Feature(name: "Overhang", unit: "m", lowerIsBetter: true) { VisitReportCard.summaryNumber("overhang", of: $0) },
        Feature(name: "Error at the spot", unit: "m", lowerIsBetter: true) { VisitReportCard.summaryNumber("spotError", of: $0) },
        Feature(name: "Ghost moves by the visit score line", unit: "", lowerIsBetter: true) { VisitReportCard.summaryNumber("ghostMoves", of: $0) },
        Feature(name: "Arrows on furniture", unit: "", lowerIsBetter: true) { VisitReportCard.summaryNumber("arrowsOnFurniture", of: $0) },
        Feature(name: "Arrows past walls", unit: "", lowerIsBetter: true) { VisitReportCard.summaryNumber("arrowsPastWalls", of: $0) },
        Feature(name: "Time with no way shown", unit: "s", lowerIsBetter: true) { VisitReportCard.summaryNumber("noWayShown", of: $0) },
    ]

    static func summaryNumber(_ key: String, of visit: VisitScore) -> Double? {
        visit.summary[key].flatMap(VisitScorer.number)
    }

    public enum Verdict: String, Sendable {
        case better = "Better"
        case same = "Same"
        case worse = "Worse"
        case cannotTell = "Can't tell"
        case notLogged = "Not logged"
    }

    public struct Comparison: Sendable {
        public let feature: String
        public let verdict: Verdict
        public let now: Double?
        public let before: Double?
        public let band: Double?
        public let line: String
    }

    public static func compare(_ feature: Feature, now: [VisitScore], before: [VisitScore]) -> Comparison {
        let nowValues = now.compactMap(feature.value)
        let beforeValues = before.compactMap(feature.value)
        func text(_ value: Double) -> String { number(value, digits: 2) + (feature.unit.isEmpty ? "" : " " + feature.unit) }
        func made(_ verdict: Verdict, _ now: Double?, _ before: Double?, _ band: Double?, _ detail: String) -> Comparison {
            Comparison(feature: feature.name, verdict: verdict, now: now, before: before, band: band,
                       line: "- \(feature.name): \(verdict.rawValue) (\(detail))")
        }
        guard !nowValues.isEmpty || !beforeValues.isEmpty else { return made(.notLogged, nil, nil, nil, "in neither build") }
        guard let middleNow = median(nowValues) else { return made(.notLogged, nil, median(beforeValues), nil, "in this build") }
        guard let middleBefore = median(beforeValues) else { return made(.notLogged, middleNow, nil, nil, "in the previous build") }
        let values = "\(text(middleNow)), was \(text(middleBefore))"
        let spreads = [nowValues, beforeValues].filter { $0.count >= 2 }.map { ($0.max() ?? 0) - ($0.min() ?? 0) }
        guard let band = spreads.max() else {
            return made(.cannotTell, middleNow, middleBefore, nil, "\(values); one visit in each build, so no spread to judge by")
        }
        let change = middleNow - middleBefore
        let detail = "\(values); one build's visits spread \(text(band))"
        if abs(change) <= band { return made(.same, middleNow, middleBefore, band, detail) }
        let better = feature.lowerIsBetter ? change < 0 : change > 0
        return made(better ? .better : .worse, middleNow, middleBefore, band, detail)
    }

    public static func markdown(title: String, visits: [VisitScore], previous: [VisitScore]?, rooms: inout VisitRoomNames,
                                notes: [String] = []) -> String {
        var lines: [String] = ["## \(title)", ""]
        let comeBacks = visits.filter { $0.kind == .comeBack }.count
        let cutOff = visits.filter { !$0.isComplete }.count
        lines.append("\(count(visits.count, "visit")), \(comeBacks) of them come backs, \(cutOff) cut off before they closed.")
        lines += notes
        lines.append("")

        var visitNumbers: [String: Int] = [:]
        var names: [String] = []
        for visit in visits {
            let name = rooms.name(for: visit.roomID)
            visitNumbers[name, default: 0] += 1
            names.append("\(name) | \(visitNumbers[name] ?? 1)")
        }

        lines.append("| Room | Visit | Kind | Ended | Length | Found | Placing open | Check | Shift | Turn | Correction "
            + "| Walls seen | Phases reached | Closest | Ghost moves | Most in 10 s | Base jump | Arrow paths | Hidden because | Light |")
        lines.append("|" + String(repeating: "---|", count: 20))
        for (visit, name) in zip(visits, names) {
            let cells = [
                name,
                kindText(visit.kind),
                visit.isComplete ? "closed" : "cut off",
                visit.lengthSeconds.map { number($0, digits: 1) + " s" } ?? notLogged,
                foundText(visit),
                visit.placingOpenSeconds.map { number($0, digits: 1) + " s" } ?? notLogged,
                checkText(visit),
                visit.shiftMeters.map { number($0 * 100, digits: 1) + " cm" } ?? notLogged,
                turnText(visit),
                correctionText(visit),
                wallsText(visit),
                visit.phases.isEmpty ? notLogged : visit.phases.joined(separator: ", "),
                visit.closestMeters.map { number($0, digits: 2) + " m" } ?? notLogged,
                visit.ghostMoves.map(String.init) ?? notLogged,
                visit.ghostMostIn10Seconds.map(String.init) ?? notLogged,
                visit.largestBaseJumpMeters.map { number($0 * 100, digits: 1) + " cm" } ?? notLogged,
                visit.pathLengthsMeters.isEmpty ? notLogged : visit.pathLengthsMeters.map { number($0, digits: 2) }.joined(separator: ", ") + " m",
                visit.hiddenBecause.isEmpty ? "none" : visit.hiddenBecause.joined(separator: ", "),
                lightText(visit),
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }

        lines += ["", "From the visit score line:", ""]
        lines.append("| Room | Visit | " + summaryKeys.joined(separator: " | ") + " | Other keys |")
        lines.append("|" + String(repeating: "---|", count: summaryKeys.count + 3))
        for (visit, name) in zip(visits, names) {
            let known = summaryKeys.map { visit.summary[$0] ?? notLogged }
            let others = visit.summary.keys.filter { !summaryKeys.contains($0) }.sorted().map { "\($0)=\(visit.summary[$0] ?? "")" }
            lines.append("| " + ([name] + known + [others.isEmpty ? "none" : others.joined(separator: " ")]).joined(separator: " | ") + " |")
        }

        if let previous {
            lines += ["", "Compared with the previous build (Same means inside the spread of one build's visits):", ""]
            lines += features.map { compare($0, now: visits, before: previous).line }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: - Cells

    static let notLogged = "not logged"

    /// "1 visit", "2 visits".
    public static func count(_ number: Int, _ thing: String) -> String {
        "\(number) \(thing)" + (number == 1 ? "" : "s")
    }

    static func number(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static func kindText(_ kind: VisitScore.Kind) -> String {
        switch kind {
        case .comeBack: "come back"
        case .afterScan: "after scan"
        case .unknown: notLogged
        }
    }

    static func foundText(_ visit: VisitScore) -> String {
        guard let seconds = visit.roomFoundSeconds else { return visit.roomFoundByCorners ? "by corners" : notLogged }
        return number(seconds, digits: 1) + " s" + (visit.roomFoundByCorners ? " by corners" : "")
    }

    static func checkText(_ visit: VisitScore) -> String {
        guard let check = visit.check else { return notLogged }
        var parts = [check.outcome]
        if let verdict = check.verdict { parts.append(verdict) }
        if let reason = check.reason, reason != "none" { parts.append(reason) }
        if let findings = check.findings, findings != "none" { parts.append(findings) }
        let text = parts.joined(separator: ", ")
        return visit.checksRun > 1 ? "\(text) (last of \(visit.checksRun))" : text
    }

    static func turnText(_ visit: VisitScore) -> String {
        var parts: [String] = []
        if let turn = visit.turnDegrees { parts.append(number(turn, digits: 2) + " degrees") }
        if let leftOut = visit.turnLeftOutDegrees { parts.append(number(leftOut, digits: 2) + " degrees left out") }
        return parts.isEmpty ? notLogged : parts.joined(separator: ", ")
    }

    static func correctionText(_ visit: VisitScore) -> String {
        guard let correction = visit.correction else { return notLogged }
        return visit.correctionReason.map { "\(correction), \($0)" } ?? correction
    }

    static func wallsText(_ visit: VisitScore) -> String {
        guard let check = visit.check else { return notLogged }
        if !check.facings.isEmpty {
            return "\(check.facings.count): " + check.facings.map(String.init).joined(separator: ", ") + " degrees"
        }
        return check.directions.map { "\($0) directions" } ?? notLogged
    }

    static func lightText(_ visit: VisitScore) -> String {
        guard let low = visit.lightLowest, let high = visit.lightHighest else { return notLogged }
        return low == high ? number(low, digits: 0) : "\(number(low, digits: 0)) to \(number(high, digits: 0))"
    }
}
