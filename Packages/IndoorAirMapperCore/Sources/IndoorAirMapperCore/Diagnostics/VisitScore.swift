import Foundation

/// Task 126: the numbers of one camera visit, read from a flight log (`VisitScorer`). A visit runs from the
/// "prepare" or "come back started" line to the "close" or "endRoom" line. Every number is what a line said; a
/// number no line gave stays nil, and the report card prints it as "not logged". Nothing is guessed.
public struct VisitScore: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        /// The camera came back to a saved room ("prepare ... comesBack=true" or "come back started").
        case comeBack
        /// The camera stayed on right after a scan ("prepare roomActive=true comesBack=false").
        case afterScan
        /// The visit's first line didn't say.
        case unknown
    }

    /// The last position check of the visit: its "position check <outcome>:" line and the lines that follow it.
    public struct Check: Equatable, Sendable {
        public var outcome: String
        public var verdict: String?
        public var reason: String?
        public var directions: Int?
        /// The wall directions the check saw, in degrees, from its "position check direction facing=" lines.
        public var facings: [Int] = []
        public var findings: String?

        public init(outcome: String) {
            self.outcome = outcome
        }
    }

    public var kind: Kind = .unknown
    /// The first 8 characters of the room's id.
    public var roomID: String?
    public var startedAt: Date?
    public var endedAt: Date?
    /// False when the log ended (or the app launched again, or a new visit began) before the visit closed.
    public var isComplete = false

    public var roomFoundSeconds: Double?
    /// The room was set by Line Up by Corners; `roomFoundSeconds` then counts from the start of the come back.
    public var roomFoundByCorners = false
    public var placingOpenSeconds: Double?

    public var check: Check?
    public var checksRun = 0
    /// "applied" or "none", with ", taken back", ", confirmed" or ", kept" added when a later line said so.
    public var correction: String?
    public var correctionReason: String?
    /// The shift the come back measured, applied or not.
    public var shiftMeters: Double?
    public var turnDegrees: Double?
    /// A turn the check measured but left out, because its error was too large to trust.
    public var turnLeftOutDegrees: Double?

    /// The guide's phases in the order first reached.
    public var phases: [String] = []
    /// The smallest "distance=" of the guide's phase lines.
    public var closestMeters: Double?

    /// Switches between `at=atTheAim` and `at=atTheSpot` in the "co2 guide sensor heights" lines.
    public var ghostMoves: Int?
    /// The most of those switches in any 10 s of the visit.
    public var ghostMostIn10Seconds: Int?
    /// The largest change of `base=` between two "co2 guide sensor heights" lines in a row.
    public var largestBaseJumpMeters: Double?

    /// The lengths of the arrows' paths, one per "co2 guide path made" line.
    public var pathLengthsMeters: [Double] = []
    /// The `hiddenBecause` reasons of the arrows' strip other than none, in the order first seen.
    public var hiddenBecause: [String] = []

    public var lightLowest: Double?
    public var lightHighest: Double?

    /// The keys of the "visit score:" summary line, when the build writes one (task 127), as written.
    public var summary: [String: String] = [:]

    public init() {}

    public var lengthSeconds: Double? {
        guard let startedAt, let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }
}

/// Task 126: turns the text of a flight log into one `VisitScore` per camera visit. Lines it doesn't know are
/// skipped; lines outside a visit don't count.
public enum VisitScorer {
    public static func visits(inLog text: String) -> [VisitScore] {
        var visits: [VisitScore] = []
        var open: Builder?
        /// A visit just closed by "close": a following "endRoom" may still give its room.
        var justClosed: Int?

        func finish(complete: Bool) {
            guard var builder = open else { return }
            builder.score.isComplete = complete
            visits.append(builder.finished())
            open = nil
            justClosed = complete ? visits.count - 1 : nil
        }

        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            guard let line = Line(raw) else { continue }
            let message = line.message
            if message.hasPrefix("launch version") {
                finish(complete: false)
                justClosed = nil
                continue
            }
            let isPrepare = line.category == "annotate" && message.hasPrefix("prepare ")
            let isComeBackStart = message.hasPrefix("come back started")
            if isPrepare || (isComeBackStart && open == nil) {
                finish(complete: false)
                justClosed = nil
                open = Builder(start: line)
            }
            let isClose = line.category == "annotate" && (message == "close" || message.hasPrefix("close "))
            let isEndRoom = message.hasPrefix("endRoom")
            if open == nil {
                if isEndRoom, let index = justClosed {
                    if visits[index].roomID == nil { visits[index].roomID = roomID(in: message) }
                    justClosed = nil
                }
                continue
            }
            open?.read(line)
            if isClose || isEndRoom { finish(complete: true) }
        }
        finish(complete: false)
        return visits
    }

    /// The leading number of a value such as "0.13m", "16.0s" or "-2"; nil when it doesn't start with one.
    public static func number(_ raw: String) -> Double? {
        let digits = raw.prefix { $0.isNumber || $0 == "." || $0 == "-" || $0 == "+" }
        return Double(digits)
    }

    /// The keys and values of a "visit score:" line, split on spaces.
    public static func summaryValues(_ message: String) -> [String: String] {
        var values: [String: String] = [:]
        for token in message.dropFirst("visit score:".count).split(separator: " ") {
            guard let equals = token.firstIndex(of: "="), equals != token.startIndex else { continue }
            values[String(token[..<equals])] = String(token[token.index(after: equals)...])
        }
        return values
    }

    // MARK: - Reading lines

    /// One recorder line: "<time> | <category> | <message>".
    struct Line {
        let time: Date?
        let category: String
        let message: String

        init?(_ raw: Substring) {
            let parts = raw.components(separatedBy: " | ")
            guard parts.count >= 3 else { return nil }
            time = VisitScorer.date(parts[0])
            category = parts[1].trimmingCharacters(in: .whitespaces)
            message = parts[2...].joined(separator: " | ").trimmingCharacters(in: .whitespaces)
        }
    }

    static func date(_ text: String) -> Date? {
        try? Date(text.trimmingCharacters(in: .whitespaces), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// The value of `key=` in a message, up to the next space.
    static func value(_ key: String, in message: String) -> String? {
        var searchFrom = message.startIndex
        while let range = message.range(of: key + "=", range: searchFrom..<message.endIndex) {
            let before = range.lowerBound == message.startIndex ? " " : message[message.index(before: range.lowerBound)]
            if before == " " || before == "[" || before == "(" {
                let rest = message[range.upperBound...]
                return String(rest.prefix { $0 != " " && $0 != "]" && $0 != ")" && $0 != "," })
            }
            searchFrom = range.upperBound
        }
        return nil
    }

    static func numberValue(_ key: String, in message: String) -> Double? {
        value(key, in: message).flatMap(number)
    }

    /// The number right after `prefix` in a message, as in "ROOM FOUND after 4.2 s".
    static func number(after prefix: String, in message: String) -> Double? {
        guard let range = message.range(of: prefix) else { return nil }
        return number(String(message[range.upperBound...].drop { $0 == " " }))
    }

    static func roomID(in message: String) -> String? {
        guard let id = value("room", in: message) else { return nil }
        let short = id.prefix { $0.isLetter || $0.isNumber }.prefix(8)
        return short.count == 8 ? String(short) : nil
    }

    /// The words after `reason=` up to the next `key=value`, as in "reason=cannotTell samplesDoNotAgree settleSamples=".
    static func reason(in message: String) -> String? {
        guard let range = message.range(of: "reason=") else { return nil }
        var words: [Substring] = []
        for (index, word) in message[range.upperBound...].split(separator: " ").enumerated() {
            if index > 0, word.contains("=") || word.hasPrefix("(") { break }
            words.append(word)
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    // MARK: - One visit

    struct Builder {
        var score = VisitScore()
        var ghostSwitchTimes: [Date] = []
        var ghostSwitchesWithoutTime = 0
        var lastAt: String?
        var lastBase: Double?
        var sawHeights = false

        init(start line: Line) {
            score.startedAt = line.time
            score.endedAt = line.time
        }

        mutating func read(_ line: Line) {
            let message = line.message
            if let time = line.time { score.endedAt = time }
            if score.roomID == nil, let id = VisitScorer.roomID(in: message) { score.roomID = id }
            // The summary line's own light is a number of its own, not one more reading of the range.
            if !message.hasPrefix("visit score:"), let light = VisitScorer.numberValue("light", in: message) {
                score.lightLowest = min(score.lightLowest ?? light, light)
                score.lightHighest = max(score.lightHighest ?? light, light)
            }

            if line.category == "annotate", message.hasPrefix("prepare ") {
                if message.contains("comesBack=true") { score.kind = .comeBack }
                else if message.contains("comesBack=false") { score.kind = .afterScan }
            } else if message.hasPrefix("come back started") {
                score.kind = .comeBack
            } else if message.hasPrefix("come back: ROOM FOUND after") {
                score.roomFoundSeconds = VisitScorer.number(after: "ROOM FOUND after", in: message)
                score.roomFoundByCorners = false
            } else if message.hasPrefix("corner line up: the room is set from the corners") {
                score.roomFoundByCorners = true
                if let range = message.range(of: "s since Line Up by Corners, ") {
                    score.roomFoundSeconds = VisitScorer.number(String(message[range.upperBound...]))
                }
            } else if message.hasPrefix("come back measures:") {
                score.placingOpenSeconds = VisitScorer.numberValue("placingOpened", in: message)
                if score.roomFoundSeconds == nil { score.roomFoundSeconds = VisitScorer.numberValue("foundAfter", in: message) }
            } else if message.hasPrefix("come back correction: applied") {
                score.correction = "applied"
                score.correctionReason = nil
                score.shiftMeters = VisitScorer.numberValue("shift", in: message)
                score.turnDegrees = VisitScorer.numberValue("turn", in: message)
            } else if message.hasPrefix("come back correction: none") {
                score.correction = "none"
                score.correctionReason = VisitScorer.reason(in: message)
                score.shiftMeters = VisitScorer.numberValue("shift", in: message)
                score.turnDegrees = VisitScorer.numberValue("turn", in: message)
            } else if message.hasPrefix("come back correction taken back") {
                score.correction = (score.correction ?? "applied") + ", taken back"
            } else if message.hasPrefix("come back correction confirmed") {
                score.correction = (score.correction ?? "applied") + ", confirmed"
            } else if message.hasPrefix("come back correction kept") || message.hasPrefix("come back correction stays") {
                score.correction = (score.correction ?? "applied") + ", kept"
            } else if message.hasPrefix("position check estimate:") {
                score.turnLeftOutDegrees = VisitScorer.number(after: "turn left out: measured", in: message)
            } else if message.hasPrefix("position check direction") {
                if let facing = VisitScorer.numberValue("facing", in: message) { score.check?.facings.append(Int(facing)) }
            } else if message.hasPrefix("position check findings") {
                score.check?.findings = VisitScorer.value("findings", in: message)
            } else if message.hasPrefix("position check "), message.contains("verdict="),
                      let colon = message.firstIndex(of: ":") {
                let outcome = message[message.index(message.startIndex, offsetBy: "position check ".count)..<colon]
                guard !outcome.isEmpty, !outcome.contains(" ") else { return }
                var check = VisitScore.Check(outcome: String(outcome))
                check.verdict = VisitScorer.value("verdict", in: message)
                check.reason = VisitScorer.value("reason", in: message)
                check.directions = VisitScorer.numberValue("directions", in: message).map { Int($0) }
                score.check = check
                score.checksRun += 1
            } else if line.category == "sensor", message.hasPrefix("co2 guide phase ") {
                readPhase(message)
            } else if line.category == "sensor", message.hasPrefix("co2 guide sensor heights") {
                readHeights(message, at: line.time)
            } else if line.category == "sensor", message.hasPrefix("co2 guide path made") {
                if let length = VisitScorer.numberValue("length", in: message) { score.pathLengthsMeters.append(length) }
            } else if line.category == "sensor", message.hasPrefix("co2 guide strip drawn") {
                if let why = VisitScorer.value("hiddenBecause", in: message), !why.isEmpty, why != "none",
                   !score.hiddenBecause.contains(why) {
                    score.hiddenBecause.append(why)
                }
            } else if message.hasPrefix("visit score:") {
                score.summary = VisitScorer.summaryValues(message)
            }
        }

        /// "co2 guide phase far to close distance=1.55"
        private mutating func readPhase(_ message: String) {
            let words = message.dropFirst("co2 guide phase ".count).split(separator: " ")
            guard words.count >= 3, words[1] == "to", let distance = VisitScorer.numberValue("distance", in: message) else { return }
            for phase in [String(words[0]), String(words[2])] where !score.phases.contains(phase) {
                score.phases.append(phase)
            }
            score.closestMeters = min(score.closestMeters ?? distance, distance)
        }

        /// "co2 guide sensor heights aboveFloor base=0.953 green=0.969 liveTop=0.949 reading=0.949 at=atTheSpot"
        private mutating func readHeights(_ message: String, at time: Date?) {
            let at = VisitScorer.value("at", in: message)
            let base = VisitScorer.numberValue("base", in: message)
            guard at != nil || base != nil else { return }
            sawHeights = true
            if let at, at == "atTheAim" || at == "atTheSpot" {
                if let lastAt, lastAt != at {
                    if let time { ghostSwitchTimes.append(time) } else { ghostSwitchesWithoutTime += 1 }
                }
                lastAt = at
            }
            if let base {
                if let lastBase {
                    let jump = abs(base - lastBase)
                    score.largestBaseJumpMeters = max(score.largestBaseJumpMeters ?? jump, jump)
                }
                lastBase = base
            }
        }

        func finished() -> VisitScore {
            var score = score
            guard sawHeights else { return score }
            score.ghostMoves = ghostSwitchTimes.count + ghostSwitchesWithoutTime
            var most = 0
            var first = 0
            for last in ghostSwitchTimes.indices {
                while ghostSwitchTimes[last].timeIntervalSince(ghostSwitchTimes[first]) > 10 { first += 1 }
                most = max(most, last - first + 1)
            }
            // A switch on a line without a readable time can't be placed in a 10 s stretch, so the most is not logged.
            score.ghostMostIn10Seconds = ghostSwitchesWithoutTime > 0 ? nil : most
            return score
        }
    }
}
