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
/// Same, Worse, Can't tell or Not logged.
///
/// The comparison rule (plan section 5, review 1 of task 126), room by room:
/// - For each room with the number in both builds, each build's value is the middle value (the median) of that
///   room's visits. The room's band is the spread (largest minus smallest) of the same room's visits within one
///   build: the larger of the two builds, counting only a build where the room has two or more visits.
/// - A room moved when its change is bigger than its band; it is inside its band otherwise. A room with one visit in
///   each build has no band, so nothing can be said of it.
/// - Better (or Worse) when at least two rooms moved that way and none moved the other way.
/// - Same when at least two rooms stayed inside their bands, none moved past them and none has one visit in each
///   build (review 2: one room alone is as thin for Same as for Better).
/// - Can't tell otherwise: a room with one visit in each build (unless two other rooms agree on Better or Worse),
///   rooms that moved but not two of them the same way, or a single room, whichever way it went.
/// - Not logged when a build has no visit with the number; Can't tell when no room has it in both builds.
public enum VisitReportCard {
    /// The keys of the "visit score:" line the card shows as columns (plan section 4f).
    public static let summaryKeys = [
        "greenSupport", "overhang", "spotError", "ghostMoves", "arrowsOnFurniture", "arrowsPastWalls", "noWayShown",
    ]

    public struct Feature: Sendable {
        public let name: String
        public let unit: String
        public let lowerIsBetter: Bool
        /// Task 134: a yes or no answer. A room's value in a build is the share of its visits that said yes, and the
        /// room is judged only when its visits agree within each build (review 1, I1).
        public var isAnswer = false
        public let value: @Sendable (VisitScore) -> Double?
    }

    /// The features compared build to build. Room found and Placing open leave out a room set by Line Up by Corners
    /// (both count from the start of the come back, through the whole corner walk, not from finding the saved map). The distance at the closest phase change is not
    /// compared: it is where a phase changed, not how close the person came.
    public static let features: [Feature] = [
        Feature(name: "Room found", unit: "s", lowerIsBetter: true) { $0.roomFoundByCorners ? nil : $0.roomFoundSeconds },
        Feature(name: "Placing open", unit: "s", lowerIsBetter: true) { $0.roomFoundByCorners ? nil : $0.placingOpenSeconds },
        Feature(name: "Shift at the check", unit: "cm", lowerIsBetter: true) { $0.shiftMeters.map { abs($0) * 100 } },
        Feature(name: "Ghost moves", unit: "", lowerIsBetter: true) { $0.ghostMoves.map(Double.init) },
        Feature(name: "Ghost moves in the busiest 10 s", unit: "", lowerIsBetter: true) { $0.ghostMostIn10Seconds.map(Double.init) },
        Feature(name: "Largest base jump", unit: "cm", lowerIsBetter: true) { $0.largestBaseJumpMeters.map { $0 * 100 } },
        Feature(name: "Green support", unit: "", lowerIsBetter: false) { VisitReportCard.summaryNumber("greenSupport", of: $0) },
        Feature(name: "Overhang", unit: "m", lowerIsBetter: true) { VisitReportCard.summaryNumber("overhang", of: $0) },
        Feature(name: "Error at the spot", unit: "m", lowerIsBetter: true) { VisitReportCard.summaryNumber("spotError", of: $0) },
        Feature(name: "Ghost moves by the visit score line", unit: "", lowerIsBetter: true) { VisitReportCard.summaryNumber("ghostMoves", of: $0) },
        Feature(name: "Arrows on furniture", unit: "", lowerIsBetter: true) { VisitReportCard.summaryNumber("arrowsOnFurniture", of: $0) },
        Feature(name: "Arrows past walls", unit: "", lowerIsBetter: true) { VisitReportCard.summaryNumber("arrowsPastWalls", of: $0) },
        // Task 134 (task 131, review 1, M8): the walk's card covers part of the screen, so what the guide counts as in
        // view differs on a walk. Walk visits are compared only with walk visits, the others only with the others.
        Feature(name: "Time with no way shown, walk visits", unit: "s", lowerIsBetter: true) {
            $0.isTestWalk && $0.walk?.closedEarly != true ? VisitReportCard.summaryNumber("noWayShown", of: $0) : nil
        },
        Feature(name: "Time with no way shown, other visits", unit: "s", lowerIsBetter: true) {
            $0.isTestWalk ? nil : VisitReportCard.summaryNumber("noWayShown", of: $0)
        },
        // Task 134: the owner's own answers on the walk, as the share of walk visits that said so (plan section 5).
        Feature(name: "Green on the Top (share of walk visits)", unit: "", lowerIsBetter: false, isAnswer: true) {
            VisitReportCard.walkAnswer($0) { $0.green.map { $0 == .onTheTop } }
        },
        Feature(name: "Sensor Still (share of walk visits)", unit: "", lowerIsBetter: false, isAnswer: true) {
            VisitReportCard.walkAnswer($0) { $0.sensor.map { $0 == .still } }
        },
    ]

    /// Task 134, review 1, I2: a tap on a corner varies by about this much, so a change of a room's corner spread up to
    /// this is inside (the spread is one number per room and build, so it has no spread of its own to judge by).
    public static let cornerTapToleranceCentimeters = 2.0

    /// Task 134, review 1, I2 (plan section 5, Mark Corner): per room, how far the marks of the same corner lie apart
    /// over a build's walk visits, seen from above, in cm: corner 1 with corner 1 and corner 2 with corner 2, on the
    /// same box. The box of a frozen room never moves, so that spread is the come back's own variation. The room's
    /// value is the larger of its corners'; a room with no corner marked twice has none. Walk visits closed early
    /// don't count.
    public static func cornerSpreads(_ visits: [VisitScore]) -> [String: Double] {
        struct Key: Hashable { let room: String; let corner: Int; let box: String }
        var marks: [Key: [VisitScore.TestWalkAnswers.Corner]] = [:]
        for visit in visits {
            guard let room = visit.roomID, let walk = visit.walk, !walk.closedEarly else { continue }
            for corner in walk.corners {
                guard let box = corner.box else { continue }
                marks[Key(room: room, corner: corner.index, box: box), default: []].append(corner)
            }
        }
        var spreads: [String: Double] = [:]
        for (key, list) in marks where list.count >= 2 {
            var most = 0.0
            for (i, a) in list.enumerated() {
                for b in list[(i + 1)...] {
                    most = max(most, ((a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z)).squareRoot() * 100)
                }
            }
            spreads[key.room] = max(spreads[key.room] ?? 0, most)
        }
        return spreads
    }

    /// Per room, the walk visits that marked a corner on a box (not closed early): what a room's spread is over.
    public static func cornerSpreadVisits(_ visits: [VisitScore]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for visit in visits {
            guard let room = visit.roomID, let walk = visit.walk, !walk.closedEarly,
                  walk.corners.contains(where: { $0.box != nil }) else { continue }
            counts[room, default: 0] += 1
        }
        return counts
    }

    /// The corners' spread compared between builds, lower is better, by the two room rule, with the tap tolerance as
    /// each room's band. Review 2, M2: more visits give a spread more chances to grow, so a room is judged only when
    /// both builds have the same number of walk visits behind its spread.
    public static func compareCornerSpread(now: [VisitScore], before: [VisitScore],
                                           rooms names: VisitRoomNames = VisitRoomNames()) -> Comparison {
        let nowCounts = cornerSpreadVisits(now)
        let beforeCounts = cornerSpreadVisits(before)
        var unjudged: [String: String] = [:]
        for (room, count) in nowCounts {
            if let earlier = beforeCounts[room], earlier != count {
                unjudged[room] = "the counts of walk visits differ (\(count) and \(earlier))"
            }
        }
        return compareRooms(name: "Corner marks spread", unit: "cm", lowerIsBetter: true,
                            now: cornerSpreads(now).sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
                            before: cornerSpreads(before).sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
                            rooms: names, what: "build", fixedBand: cornerTapToleranceCentimeters, unjudged: unjudged)
    }

    /// The larger corner to box distance of a walk visit, in cm (the "Mark to box" column): how far RoomPlan's box
    /// sits from the real top. Shown, never compared (the plan, section 5).
    static func boxOffCentimeters(_ visit: VisitScore) -> Double? {
        guard let meters = visit.walk?.cornerOffTheBoxMeters, meters.isFinite else { return nil }
        return meters * 100
    }

    /// Task 134: per room, how far the marked corners spread over this build's walk visits. Empty when no corner
    /// with a box was marked.
    static func cornerSpreadLines(_ visits: [VisitScore], rooms: inout VisitRoomNames) -> [String] {
        let spreads = cornerSpreads(visits)
        let counts = cornerSpreadVisits(visits)
        var order: [String] = []
        for visit in visits {
            guard let id = visit.roomID, let walk = visit.walk, !walk.closedEarly, walk.corners.contains(where: { $0.box != nil }),
                  !order.contains(id) else { continue }
            order.append(id)
        }
        guard !order.isEmpty else { return [] }
        var lines = ["", "How far the marked corners spread (the farthest two marks of the same corner lie apart over this "
            + "build's walk visits, seen from above; the box of a frozen room never moves, so this is the come back's own "
            + "variation):", ""]
        for id in order {
            let room = rooms.name(for: id)
            let over = "over \(VisitReportCard.count(counts[id] ?? 0, "walk visit"))"
            guard let spread = spreads[id] else {
                lines.append("- \(room): each corner marked once so far, so no spread yet, \(over)")
                continue
            }
            lines.append("- \(room): \(number(spread, digits: 1)) cm \(over)")
        }
        return lines
    }

    /// 1 or 0 for a walk visit's answer, nil when it wasn't answered or the walk visit closed early (`visit=none`).
    static func walkAnswer(_ visit: VisitScore, _ answer: (VisitScore.TestWalkAnswers) -> Bool?) -> Double? {
        guard let walk = visit.walk, !walk.closedEarly, let yes = answer(walk) else { return nil }
        return yes ? 1 : 0
    }

    static func summaryNumber(_ key: String, of visit: VisitScore) -> Double? {
        visit.summary?[key].flatMap(VisitScorer.number)
    }

    public enum Verdict: String, Sendable {
        case better = "Better"
        case same = "Same"
        case worse = "Worse"
        case cannotTell = "Can't tell"
        case notLogged = "Not logged"
    }

    /// One room's part of a comparison.
    public struct RoomChange: Sendable {
        public let room: String
        public let now: Double
        public let before: Double
        /// Nil when the room has one visit in each build.
        public let band: Double?
        /// Nil inside the band or without a band.
        public let better: Bool?
        /// Why the room has no band, when it has none.
        public var noBand: String?
    }

    public struct Comparison: Sendable {
        public let feature: String
        public let verdict: Verdict
        public let rooms: [RoomChange]
        public let line: String
    }

    /// `rooms` only names the rooms in the line; pass the card's names so they match its tables.
    public static func compare(_ feature: Feature, now: [VisitScore], before: [VisitScore],
                               rooms names: VisitRoomNames = VisitRoomNames()) -> Comparison {
        compareRooms(name: feature.name, unit: feature.unit, lowerIsBetter: feature.lowerIsBetter,
                     now: now.map { ($0.roomID, feature.value($0)) }, before: before.map { ($0.roomID, feature.value($0)) },
                     rooms: names, what: "visit", answers: feature.isAnswer)
    }

    /// The room by room rule (see the type's comment) on (room id, value) pairs, for visits and for scans alike.
    static func compareRooms(name: String, unit: String, lowerIsBetter: Bool, now: [(String?, Double?)],
                             before: [(String?, Double?)], rooms names: VisitRoomNames, what: String,
                             answers: Bool = false, fixedBand: Double? = nil, unjudged: [String: String] = [:]) -> Comparison {
        func middle(_ values: [Double]) -> Double? { answers ? mean(values) : median(values) }
        var names = names
        func byRoom(_ pairs: [(String?, Double?)]) -> [(id: String, values: [Double])] {
            var order: [String] = []
            var values: [String: [Double]] = [:]
            for pair in pairs {
                guard let id = pair.0, let value = pair.1, value.isFinite else { continue }
                if values[id] == nil { order.append(id) }
                values[id, default: []].append(value)
            }
            return order.map { ($0, values[$0] ?? []) }
        }
        func text(_ value: Double) -> String { number(value, digits: 2) + (unit.isEmpty ? "" : " " + unit) }
        func made(_ verdict: Verdict, _ changes: [RoomChange], _ detail: String) -> Comparison {
            Comparison(feature: name, verdict: verdict, rooms: changes, line: "- \(name): \(verdict.rawValue) (\(detail))")
        }
        let nowRooms = byRoom(now)
        let beforeRooms = byRoom(before)
        if nowRooms.isEmpty, beforeRooms.isEmpty { return made(.notLogged, [], "in neither build") }
        if nowRooms.isEmpty { return made(.notLogged, [], "in this build") }
        if beforeRooms.isEmpty { return made(.notLogged, [], "in the previous build") }

        var changes: [RoomChange] = []
        for room in nowRooms {
            guard let earlier = beforeRooms.first(where: { $0.id == room.id })?.values,
                  let middleNow = middle(room.values), let middleBefore = middle(earlier) else { continue }
            var band = [room.values, earlier].filter { $0.count >= 2 }.map { ($0.max() ?? 0) - ($0.min() ?? 0) }.max()
            var why = "one \(what) in each build"
            if answers, band != nil {
                // Review 1, I1: an answer judges a room only when its visits agree in each build.
                let agree = Set(room.values).count == 1 && Set(earlier).count == 1
                band = agree ? 0 : nil
                if !agree { why = "the answers differ within a build" }
            }
            if let fixedBand { band = fixedBand }
            if let reason = unjudged[room.id] {
                band = nil
                why = reason
            }
            let change = middleNow - middleBefore
            var better: Bool?
            if let band, abs(change) > band { better = lowerIsBetter ? change < 0 : change > 0 }
            changes.append(RoomChange(room: names.name(for: room.id), now: middleNow, before: middleBefore, band: band, better: better,
                                      noBand: band == nil ? why : nil))
        }
        guard !changes.isEmpty else { return made(.cannotTell, [], "no room has it in both builds") }

        let detail = changes.map { change -> String in
            let values = "\(change.room) \(text(change.now)), was \(text(change.before))"
            guard let band = change.band else { return values + ", " + (change.noBand ?? "one \(what) in each build") }
            let moved = change.better.map { $0 ? "better" : "worse" } ?? "inside"
            return values + (fixedBand == nil ? ", spread " : ", within ") + "\(text(band)), \(moved)"
        }.joined(separator: "; ")
        let better = changes.filter { $0.better == true }.count
        let worse = changes.filter { $0.better == false }.count
        if better >= 2, worse == 0 { return made(.better, changes, detail) }
        if worse >= 2, better == 0 { return made(.worse, changes, detail) }
        let inside = changes.filter { $0.band != nil && $0.better == nil }.count
        // Review 2, M1: Same needs two rooms too; one room alone, whichever way it went, can't tell.
        if inside >= 2, better + worse == 0, !changes.contains(where: { $0.band == nil }) { return made(.same, changes, detail) }
        return made(.cannotTell, changes, detail)
    }

    public static func markdown(title: String, visits: [VisitScore], previous: [VisitScore]?, rooms: inout VisitRoomNames,
                                notes: [String] = [], scans: [ScanVentScore] = [], previousScans: [ScanVentScore]? = nil) -> String {
        var lines: [String] = ["## \(title)", ""]
        let comeBacks = visits.filter { $0.kind == .comeBack }.count
        let cutOff = visits.filter { !$0.isComplete }.count
        lines.append("Visits: \(visits.count). Come backs: \(comeBacks). Cut off before they closed: \(cutOff).")
        lines += notes
        lines.append("")

        var visitNumbers: [String: Int] = [:]
        var names: [String] = []
        for visit in visits {
            let name = rooms.name(for: visit.roomID)
            visitNumbers[name, default: 0] += 1
            names.append("\(name) | \(visitNumbers[name] ?? 1)")
        }

        lines.append("| Room | Visit | Kind | Copy | Ended | Length | Found | Placing open | Check | Shift | Turn | Correction "
            + "| Walls seen | Phases reached | Distance at the closest phase change | Ghost moves (switches, aim over 10 cm) "
            + "| Most in 10 s | Base jump | Arrow paths | Hidden because | Light | Test walk | Owner said | Mark to box |")
        lines.append("|" + String(repeating: "---|", count: 24))
        for (visit, name) in zip(visits, names) {
            let cells = [
                name,
                kindText(visit.kind),
                visit.copy ?? notLogged,
                visit.isComplete ? "closed" : "cut off",
                visit.lengthSeconds.map { number($0, digits: 1) + " s" } ?? notLogged,
                foundText(visit),
                visit.placingOpenSeconds.map { number($0, digits: 1) + " s" } ?? notLogged,
                checkText(visit),
                visit.shiftMeters.map { number($0 * 100, digits: 1) + " cm" + (visit.shiftFromEstimate ? " measured, not applied" : "") } ?? notLogged,
                turnText(visit),
                correctionText(visit),
                wallsText(visit),
                visit.phases.isEmpty ? notLogged : visit.phases.joined(separator: ", "),
                visit.closestPhaseChangeMeters.map { number($0, digits: 2) + " m" } ?? notLogged,
                visit.ghostMoves.map(String.init) ?? notLogged,
                visit.ghostMostIn10Seconds.map(String.init) ?? notLogged,
                visit.largestBaseJumpMeters.map { number($0 * 100, digits: 1) + " cm" } ?? notLogged,
                visit.pathLengthsMeters.isEmpty ? notLogged : visit.pathLengthsMeters.map { number($0, digits: 2) }.joined(separator: ", ") + " m",
                visit.hiddenBecause.map { $0.isEmpty ? "none" : $0.joined(separator: ", ") } ?? notLogged,
                lightText(visit),
                walkText(visit),
                visit.saidText ?? notLogged,
                boxOffCentimeters(visit).map { number($0, digits: 1) + " cm" } ?? notLogged,
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }

        lines += cornerSpreadLines(visits, rooms: &rooms)
        if visits.contains(where: \.isTestWalk) {
            // Review 1, M1.
            lines += ["", "Walk visits closed before placing opened (visit none) are listed and left out of the walk's own "
                + "lines; like any visit closed early they still count in Room found, the check and the ghost numbers."]
        }

        lines += ["", "From the visit score line:", ""]
        lines.append("| Room | Visit | " + summaryKeys.joined(separator: " | ") + " |")
        lines.append("|" + String(repeating: "---|", count: summaryKeys.count + 2))
        for (visit, name) in zip(visits, names) {
            // Only the known keys, and only values that start with a number (`VisitScorer.summaryValues`).
            let known = summaryKeys.map { visit.summary?[$0] ?? notLogged }
            lines.append("| " + ([name] + known).joined(separator: " | ") + " |")
        }

        if let previous {
            for visit in previous { _ = rooms.name(for: visit.roomID) }
            lines += ["", "Compared with the previous build, room by room (Better, Same or Worse each need two rooms that "
                + "agree, judged against the spread of each room's own visits in one build):", ""]
            lines += features.map { compare($0, now: visits, before: previous, rooms: rooms).line }
            lines.append(compareCornerSpread(now: visits, before: previous, rooms: rooms).line)
            if visits.contains(where: \.isTestWalk) || previous.contains(where: \.isTestWalk) {
                // Review 1, M3 (task 131's M8 names only the time with no way shown and the big arrow).
                lines += ["", "Walk and ordinary visits are pooled on every line but the time with no way shown, so compare a "
                    + "walk build with a walk build."]
            }
        }
        lines += ventsMarkdown(scans: scans, previous: previousScans, rooms: &rooms)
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

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// "visit 1", "visit none" (closed before placing opened), "on" (the visit line says so, no walk line), "off"
    /// (a visit line without it), or not logged.
    static func walkText(_ visit: VisitScore) -> String {
        if let walk = visit.walk {
            if let number = walk.visit { return "visit \(number)" }
            return walk.closedEarly ? "visit none" : "visit not logged"
        }
        if visit.isTestWalk { return "on" }
        return visit.summary == nil ? notLogged : "off"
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
        if let turn = visit.turnDegrees { parts.append(number(turn, digits: 2) + " degrees" + (visit.shiftFromEstimate ? " measured, not applied" : "")) }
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
