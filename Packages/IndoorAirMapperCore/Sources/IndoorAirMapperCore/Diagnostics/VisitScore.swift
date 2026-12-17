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
    /// The shift and turn came from the "position check estimate:" line, because no correction line gave them: what
    /// the check measured, not what was applied.
    public var shiftFromEstimate = false
    /// A turn the check measured but left out, because its error was too large to trust.
    public var turnLeftOutDegrees: Double?

    /// The guide's phases in the order first reached.
    public var phases: [String] = []
    /// The smallest "distance=" of the guide's phase change lines: where the person stood when a phase changed, not
    /// the closest they came (no line logs that yet), so the report card doesn't judge a build by it.
    public var closestPhaseChangeMeters: Double?

    /// Moves of the white sensor in the "co2 guide sensor heights" lines: a switch between `at=atTheAim` and
    /// `at=atTheSpot`, or the aim moving more than `aimMoveMeters` up or down between two aim lines in a row.
    public var ghostMoves: Int?
    /// The most of those moves in any 10 s of the visit.
    public var ghostMostIn10Seconds: Int?
    /// The largest change of `base=` between two "co2 guide sensor heights" lines in a row.
    public var largestBaseJumpMeters: Double?

    /// The lengths of the arrows' paths, one per "co2 guide path made" line.
    public var pathLengthsMeters: [Double] = []
    /// The `hiddenBecause` reasons of the arrows' strip other than none, in the order first seen. Nil when the visit
    /// had no "co2 guide strip drawn" line; empty when every one said none.
    public var hiddenBecause: [String]?

    public var lightLowest: Double?
    public var lightHighest: Double?

    /// The known keys of the "visit score:" summary line (task 127) with a number for a value, as written
    /// (`VisitScorer.summaryKeys`). Nil when the visit had no such line.
    public var summary: [String: String]?

    /// Task 134: what the test walk's own line (task 131, `TestWalk.recordLine`) says, written at close next to the
    /// visit line: the visit number, the step, the two answers, the two marked corners, the larger corner to box
    /// distance and the build and copy. The line's room id is never read. A corner's box id is kept only to pair the
    /// same corner across visits and is never printed.
    public struct TestWalkAnswers: Equatable, Sendable {
        /// A marked corner, in the scan's frame (the same frame for every visit of a frozen room).
        public struct Corner: Equatable, Sendable {
            /// 1 for the first corner tapped (the near left), 2 for the second (the near right).
            public var index: Int
            public var x: Double
            public var y: Double
            public var z: Double
            /// The first 8 characters of the box the corner was marked on, only to pair it; never printed.
            public var box: String?

            public init(index: Int, x: Double, y: Double, z: Double, box: String?) {
                self.index = index
                self.x = x
                self.y = y
                self.z = z
                self.box = box
            }
        }

        /// Which walk visit of the build to the room this was; nil for `visit=none` or when not logged.
        public var visit: Int?
        /// `visit=none`: the walk visit closed before placing opened. Listed, never compared. A missing or odd
        /// `visit=` is not logged, not closed early (review 1, M2).
        public var closedEarly = false
        public var corners: [Corner] = []
        public var step: String?
        public var green: TestWalkGreenAnswer?
        public var sensor: TestWalkSensorAnswer?
        /// The larger of `cornerToBox1` and `cornerToBox2`: how far a marked corner lies off the scan's box.
        public var cornerOffTheBoxMeters: Double?
        public var build: Int?
        public var copy: String?

        public init() {}
    }

    public var walk: TestWalkAnswers?

    public init() {}

    /// The visit was a test walk: its visit line says `testWalk=on`, or the walk wrote its own line.
    public var isTestWalk: Bool {
        summary?["testWalk"] == "on" || walk != nil
    }

    /// The plan's "Owner said" column, as "Partly Off, Jumpy"; nil when neither question was answered.
    public var saidText: String? {
        let parts = [walk?.green?.title, walk?.sensor?.title].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The release build the launch line names (`releaseBuild=103`); never its `build=`, which is the bundle's own
    /// number (1 for a dev copy).
    public var launchReleaseBuild: Int?

    /// The build the summary line names (`build=103`), or else the test walk line's, or else the launch line's
    /// release build.
    public var build: Int? {
        summaryBuild ?? walk?.build ?? launchReleaseBuild
    }

    /// The build the summary line itself names.
    public var summaryBuild: Int? {
        summary?["build"].flatMap(VisitScorer.number).flatMap(VisitScorer.whole)
    }

    /// Which copy of that build the summary line names: "dev" or "release". A visit stays under its build either way.
    public var copy: String? {
        summary?["copy"] ?? walk?.copy
    }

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
        var releaseBuild: Int?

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
                releaseBuild = launchReleaseBuild(message)
                continue
            }
            // Review 1, M8: a scan writes its own endRoom, so a visit that never closed ends where a scan begins, cut off.
            if message.hasPrefix("beginRoom") || (line.category == "scan" && message.hasPrefix("phase ")) {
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
                open?.score.launchReleaseBuild = releaseBuild
            }
            let isClose = line.category == "annotate" && (message == "close" || message.hasPrefix("close "))
            let isEndRoom = message.hasPrefix("endRoom")
            if open == nil {
                // Review 1, C1: the screen writes its summary line after "close" and before the session's endRoom.
                guard let index = justClosed else { continue }
                if message.hasPrefix("visit score:") { visits[index].summary = summaryValues(message) }
                // Task 134: the test walk's line comes right after the visit line, at close.
                if message.hasPrefix(TestWalkText.linePrefix) { visits[index].walk = walkAnswers(message) }
                if isEndRoom {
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

    /// The keys of the "visit score:" line the scorer keeps (task 127's, plan section 4f). Any other key, and any
    /// value that doesn't start with a number, is dropped, so nothing but numbers reaches a report card. The only words
    /// kept are `copy` ("dev" or "release") and `testWalk` ("on"), in `words`.
    public static let summaryKeys: Set<String> = [
        "build", "found", "placingOpen", "spotError", "greenSupport", "overhang", "ghostMoves",
        "arrowsOnFurniture", "arrowsPastWalls", "noWayShown", "light",
    ]

    /// The release build on a launch line: `releaseBuild=103` (task 127 on). A log from before task 127 has none; there
    /// a TestFlight copy's own `build=98` is its release number, so it counts when it is above 1 (a dev copy says 1).
    public static func launchReleaseBuild(_ message: String) -> Int? {
        if message.contains("releaseBuild=") { return numberValue("releaseBuild", in: message).flatMap(whole) }
        return numberValue("build", in: message).flatMap(whole).flatMap { $0 > 1 ? $0 : nil }
    }

    /// The copies a "visit score:" line may name.
    public static let copies: Set<String> = ["dev", "release"]

    /// Task 134: the words a "visit score:" line may carry, each with the only values kept (`copy` and `testWalk`).
    public static let words: [String: Set<String>] = ["copy": copies, "testWalk": ["on"]]

    /// Task 134, review 1, I2: `corner1=(x,y,z)` with its `box1=`, or nil for `none` or an odd value.
    static func corner(_ index: Int, in message: String) -> VisitScore.TestWalkAnswers.Corner? {
        guard let range = message.range(of: " corner\(index)=(") else { return nil }
        let numbers = message[range.upperBound...].prefix { $0 != ")" }.split(separator: ",").map { Double($0) }
        guard numbers.count == 3, let x = numbers[0], let y = numbers[1], let z = numbers[2],
              x.isFinite, y.isFinite, z.isFinite else { return nil }
        let box = value("box\(index)", in: message).map { $0.prefix { $0.isLetter || $0.isNumber }.prefix(8) }
        return .init(index: index, x: x, y: y, z: z, box: box.flatMap { $0.count == 8 ? String($0) : nil })
    }

    /// Task 134: the answers of a "test walk:" line. Its room id is never read; a box id only pairs corners.
    public static func walkAnswers(_ message: String) -> VisitScore.TestWalkAnswers {
        var walk = VisitScore.TestWalkAnswers()
        let visit = value("visit", in: message)
        walk.closedEarly = visit == "none"
        walk.visit = visit.flatMap(number).flatMap(whole)
        walk.corners = (1...TestWalkConstants.cornerCount).compactMap { corner($0, in: message) }
        walk.step = value("step", in: message).flatMap { step in TestWalk.Step(rawValue: step).map { _ in step } }
        walk.green = value("green", in: message).flatMap(TestWalkGreenAnswer.init(rawValue:))
        walk.sensor = value("sensor", in: message).flatMap(TestWalkSensorAnswer.init(rawValue:))
        let distances = ["cornerToBox1", "cornerToBox2"].compactMap { numberValue($0, in: message) }.filter(\.isFinite)
        walk.cornerOffTheBoxMeters = distances.max()
        walk.build = numberValue("build", in: message).flatMap(whole)
        walk.copy = value("copy", in: message).flatMap { copies.contains($0) ? $0 : nil }
        return walk
    }

    /// The known keys and their values of a "visit score:" line, split on spaces.
    public static func summaryValues(_ message: String) -> [String: String] {
        var values: [String: String] = [:]
        for token in message.dropFirst("visit score:".count).split(separator: " ") {
            guard let equals = token.firstIndex(of: "="), equals != token.startIndex else { continue }
            let key = String(token[..<equals])
            let value = String(token[token.index(after: equals)...])
            if let allowed = words[key] {
                if allowed.contains(value) { values[key] = value }
                continue
            }
            guard summaryKeys.contains(key), number(value) != nil else { continue }
            values[key] = value
        }
        return values
    }

    /// A whole number, or nil for a value no Int can hold (review 1, M1: never trap on an odd line).
    public static func whole(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        return Int(exactly: value.rounded())
    }

    /// The white sensor's aim counts as moved when its base changes by more than this between two aim lines.
    public static let aimMoveMeters = 0.10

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
        var estimateShiftMeters: Double?
        var estimateTurnDegrees: Double?

        init(start line: Line) {
            score.startedAt = line.time
            score.endedAt = line.time
        }

        mutating func read(_ line: Line) {
            let message = line.message
            if let time = line.time { score.endedAt = time }
            if score.roomID == nil, let id = VisitScorer.roomID(in: message) { score.roomID = id }
            if Self.lightBelongsToTheVisit(line), let light = VisitScorer.numberValue("light", in: message) {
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
                readEstimate(message)
            } else if message.hasPrefix("position check direction") {
                if let facing = VisitScorer.numberValue("facing", in: message).flatMap(VisitScorer.whole) {
                    score.check?.facings.append(facing)
                }
            } else if message.hasPrefix("position check findings") {
                score.check?.findings = VisitScorer.value("findings", in: message)
            } else if message.hasPrefix("position check "), message.contains("verdict="),
                      let colon = message.firstIndex(of: ":") {
                let outcome = message[message.index(message.startIndex, offsetBy: "position check ".count)..<colon]
                guard !outcome.isEmpty, !outcome.contains(" ") else { return }
                var check = VisitScore.Check(outcome: String(outcome))
                check.verdict = VisitScorer.value("verdict", in: message)
                check.reason = VisitScorer.value("reason", in: message)
                check.directions = VisitScorer.numberValue("directions", in: message).flatMap(VisitScorer.whole)
                score.check = check
                score.checksRun += 1
            } else if line.category == "sensor", message.hasPrefix("co2 guide phase ") {
                readPhase(message)
            } else if line.category == "sensor", message.hasPrefix("co2 guide sensor heights") {
                readHeights(message, at: line.time)
            } else if line.category == "sensor", message.hasPrefix("co2 guide path made") {
                if let length = VisitScorer.numberValue("length", in: message) { score.pathLengthsMeters.append(length) }
            } else if line.category == "sensor", message.hasPrefix("co2 guide strip drawn") {
                guard let why = VisitScorer.value("hiddenBecause", in: message), !why.isEmpty else { return }
                var reasons = score.hiddenBecause ?? []
                if why != "none", !reasons.contains(why) { reasons.append(why) }
                score.hiddenBecause = reasons
            } else if message.hasPrefix("visit score:") {
                score.summary = VisitScorer.summaryValues(message)
            } else if message.hasPrefix(TestWalkText.linePrefix) {
                score.walk = VisitScorer.walkAnswers(message)
            }
        }

        /// Review 1, M5: a light reading counts only when it was taken in this visit. The "prepare" line, and any line
        /// whose camera frame is more than a second old, still describe the last session's frame.
        static func lightBelongsToTheVisit(_ line: Line) -> Bool {
            let message = line.message
            if message.hasPrefix("visit score:") { return false }
            if line.category == "annotate", message.hasPrefix("prepare ") { return false }
            guard message.contains("frameAge=") else { return true }
            guard let age = VisitScorer.numberValue("frameAge", in: message) else { return false }
            return age <= 1
        }

        /// Review 1, I2: "position check estimate: turn=1.58 degrees turnError=0.07 degrees origin=(x y z) ...", or
        /// "position check estimate: unmeasured (reason); ...", which measured nothing.
        private mutating func readEstimate(_ message: String) {
            score.turnLeftOutDegrees = VisitScorer.number(after: "turn left out: measured", in: message)
            guard !message.hasPrefix("position check estimate: unmeasured") else {
                // Review 2, M2: the card follows the last check, and this one measured nothing.
                estimateTurnDegrees = nil
                estimateShiftMeters = nil
                return
            }
            estimateShiftMeters = nil
            estimateTurnDegrees = VisitScorer.numberValue("turn", in: message)
            if let range = message.range(of: "origin=(") {
                let numbers = message[range.upperBound...].prefix { $0 != ")" }.split(separator: " ").compactMap { Double($0) }
                if numbers.count == 3, numbers.allSatisfy(\.isFinite) {
                    estimateShiftMeters = (numbers[0] * numbers[0] + numbers[1] * numbers[1] + numbers[2] * numbers[2]).squareRoot()
                }
            }
        }

        /// "co2 guide phase far to close distance=1.55"
        private mutating func readPhase(_ message: String) {
            let words = message.dropFirst("co2 guide phase ".count).split(separator: " ")
            guard words.count >= 3, words[1] == "to", let distance = VisitScorer.numberValue("distance", in: message) else { return }
            for phase in [String(words[0]), String(words[2])] where !score.phases.contains(phase) {
                score.phases.append(phase)
            }
            score.closestPhaseChangeMeters = min(score.closestPhaseChangeMeters ?? distance, distance)
        }

        /// "co2 guide sensor heights aboveFloor base=0.953 green=0.969 liveTop=0.949 reading=0.949 at=atTheSpot"
        private mutating func readHeights(_ message: String, at time: Date?) {
            let at = VisitScorer.value("at", in: message)
            let base = VisitScorer.numberValue("base", in: message)
            guard at != nil || base != nil else { return }
            sawHeights = true
            if let at, at == "atTheAim" || at == "atTheSpot" {
                let switched = lastAt.map { $0 != at } ?? false
                // Review 1, M7: the aim moving from the floor to a chair is a move too.
                let aimMoved = !switched && at == "atTheAim" && lastAt == "atTheAim"
                    && base.flatMap { base in lastBase.map { abs(base - $0) > VisitScorer.aimMoveMeters } } == true
                if switched || aimMoved {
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
            if score.shiftMeters == nil, score.turnDegrees == nil, estimateShiftMeters != nil || estimateTurnDegrees != nil {
                score.shiftMeters = estimateShiftMeters
                score.turnDegrees = estimateTurnDegrees
                score.shiftFromEstimate = true
            }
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
