import Foundation

/// What the CO2 chart draws: its line, its scale, its axis, its shading and its marks. The chart only
/// draws them. No colour and no line says whether a number is good or bad.
public enum CO2ChartRules {
    /// A chart with nothing but shading says nothing, so a reading with no readings shows none.
    public static func hasReadings(_ minutes: [CO2SessionMinute]) -> Bool {
        minutes.contains { $0.reading != nil }
    }

    public struct Point: Equatable, Sendable {
        public var time: Date
        public var ppm: Int
    }

    /// The readings as lines, split wherever a minute has none: a line across a gap would be made up.
    /// A line of one reading is a dot.
    public static func lines(_ minutes: [CO2SessionMinute]) -> [[Point]] {
        var result: [[Point]] = []
        var current: [Point] = []
        for minute in minutes {
            if let ppm = minute.reading?.co2PPM {
                current.append(Point(time: minute.start.addingTimeInterval(30), ppm: ppm))
            } else if !current.isEmpty {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: The scale

    /// The scale with no readings yet.
    static let emptyDomain = 400...800
    /// Room above and below the readings: a tenth of their spread, at least this much.
    static let minimumMarginPPM = 10.0
    static let marginShare = 0.1
    static let roundingPPM = 50
    /// Never shorter than this, so a room whose CO2 sits still looks still.
    static let minimumSpanPPM = 200

    /// Build 82 (the owner): the scale fits the readings, so a change fills most of the chart. It used to reach
    /// down to 400 and up to 800 whatever the readings were, which squashed a rise from 900 to 1,100 into a
    /// quarter of the height.
    public static func yDomain(ppm: [Int]) -> ClosedRange<Int> {
        guard let low = ppm.min(), let high = ppm.max() else { return emptyDomain }
        let margin = max(Double(high - low) * marginShare, minimumMarginPPM)
        var lower = roundedDown(Double(low) - margin)
        var upper = roundedUp(Double(high) + margin)
        if upper - lower < minimumSpanPPM {
            lower = roundedDown(Double(lower + upper) / 2 - Double(minimumSpanPPM) / 2)
            upper = lower + minimumSpanPPM
        }
        if lower < 0 { (lower, upper) = (0, max(upper - lower, minimumSpanPPM)) }
        return lower...upper
    }

    /// The dashed outdoor air line only when it falls inside the scale; above or below it would sit off the chart.
    public static func showsOutdoorLine(in domain: ClosedRange<Int>) -> Bool {
        Double(domain.lowerBound) <= outdoorPPM && outdoorPPM <= Double(domain.upperBound)
    }

    private static func roundedDown(_ value: Double) -> Int {
        Int((value / Double(roundingPPM)).rounded(.down)) * roundingPPM
    }

    private static func roundedUp(_ value: Double) -> Int {
        Int((value / Double(roundingPPM)).rounded(.up)) * roundingPPM
    }

    /// Outdoor air, the level the answer's Air coming in row compares with. Build 105: until then CAiMIRA's own 440,
    /// which the chart named beside an answer of 430 "like outdoor air".
    public static let outdoorPPM = AirExchangeMethod.outdoorPPM

    /// Where the "Outdoor air" caption sits on its dashed line, always just above it.
    public enum OutdoorLabelPlace: String, Equatable, Sendable, CaseIterable {
        case leading, center, trailing
    }

    /// The share of the chart's width each place's caption is taken to cover (a little more than a third, so the curve
    /// just beside a caption counts too).
    static let outdoorLabelShare = 0.36

    /// The build 97 walk: the caption sat at the far end, where a finished reading's curve settles near outdoor air
    /// and ran right through it. Now it goes where the curve stays farthest above the line (a curve below the line
    /// never meets a caption above it); a place with no readings is clear. A tie keeps the far end, then the middle.
    public static func outdoorLabelPlace(lines: [[Point]], domain: ClosedRange<Date>) -> OutdoorLabelPlace {
        var best = OutdoorLabelPlace.trailing
        var bestClearance = outdoorLabelClearance(lines: lines, domain: domain, place: best)
        for place in [OutdoorLabelPlace.center, .leading] {
            let found = outdoorLabelClearance(lines: lines, domain: domain, place: place)
            if found > bestClearance {
                best = place
                bestClearance = found
            }
        }
        return best
    }

    /// How far above the outdoor line the curve stays under the caption at `place`, in ppm: infinity when no reading
    /// there is at or above the line.
    public static func outdoorLabelClearance(lines: [[Point]], domain: ClosedRange<Date>, place: OutdoorLabelPlace) -> Double {
        let length = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard length > 0 else { return .infinity }
        let span: ClosedRange<Double>
        switch place {
        case .leading: span = 0...outdoorLabelShare
        case .center: span = (0.5 - outdoorLabelShare / 2)...(0.5 + outdoorLabelShare / 2)
        case .trailing: span = (1 - outdoorLabelShare)...1
        }
        var lowest = Double.infinity
        for point in lines.joined() {
            let share = point.time.timeIntervalSince(domain.lowerBound) / length
            guard span.contains(share), Double(point.ppm) >= outdoorPPM else { continue }
            lowest = min(lowest, Double(point.ppm) - outdoorPPM)
        }
        return lowest
    }

    // MARK: The time axis

    public enum Ticks: Equatable, Sendable {
        case minutes(Int)
        case days
    }

    public static func ticks(hours: Double) -> Ticks {
        switch hours {
        case ..<0.2: return .minutes(2)
        case ...0.75: return .minutes(10)
        case ...3: return .minutes(30)
        case ...12: return .minutes(120)
        case ...48: return .minutes(360)
        default: return .days
        }
    }

    /// The labels' times, on round times of the clock: 3:00 and 3:30, not 3:02 and 3:32.
    public static func tickTimes(domain: ClosedRange<Date>, calendar: Calendar = .current) -> [Date] {
        let day = calendar.startOfDay(for: domain.lowerBound)
        let step: TimeInterval
        var first: Date
        switch ticks(hours: hours(of: domain)) {
        case .days:
            // By the calendar: a day with a clock change isn't 24 hours, and a label mustn't come twice.
            var days: [Date] = []
            var next = day
            while next <= domain.upperBound {
                if next >= domain.lowerBound { days.append(next) }
                guard let after = calendar.date(byAdding: .day, value: 1, to: next) else { break }
                next = after
            }
            return days
        case .minutes(let count) where count >= 60 && count % 60 == 0:
            // Audit SENS-9: whole hours by the clock, as days are by the calendar, so a day the clocks change keeps
            // its labels on round hours.
            var hours: [Date] = []
            var next = day
            while next <= domain.upperBound {
                for hour in stride(from: 0, to: 24, by: count / 60) {
                    guard let tick = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: next),
                          calendar.component(.hour, from: tick) == hour, domain.contains(tick) else { continue }
                    hours.append(tick)
                }
                guard let after = calendar.date(byAdding: .day, value: 1, to: next) else { break }
                next = after
            }
            return hours
        case .minutes(let count):
            step = Double(count) * 60
            let since = domain.lowerBound.timeIntervalSince(day)
            first = day.addingTimeInterval((since / step).rounded(.down) * step)
        }
        if first < domain.lowerBound { first = first.addingTimeInterval(step) }
        return Array(stride(from: first.timeIntervalSince1970, through: domain.upperBound.timeIntervalSince1970, by: step)).map(Date.init(timeIntervalSince1970:))
    }

    public static func hours(of domain: ClosedRange<Date>) -> Double {
        domain.upperBound.timeIntervalSince(domain.lowerBound) / 3600
    }

    static let shortestRunningDomainSeconds: TimeInterval = 30 * 60

    /// A running chart has room to grow into.
    public static func runningDomain(start: Date, now: Date) -> ClosedRange<Date> {
        start...max(now, start.addingTimeInterval(shortestRunningDomainSeconds))
    }

    public static func pastDomain(start: Date, stop: Date) -> ClosedRange<Date> {
        start...max(stop, start.addingTimeInterval(60))
    }

    public static func spansDays(_ domain: ClosedRange<Date>, calendar: Calendar = .current) -> Bool {
        !calendar.isDate(domain.lowerBound, inSameDayAs: domain.upperBound)
    }

    // MARK: Shading

    public struct Shade: Equatable, Identifiable, Sendable {
        public var start: Date
        public var end: Date
        /// Words for it, nil for the first minutes, which no screen names.
        public var reason: String?
        /// Wide enough to carry its words.
        public var showsReason: Bool
        public var id: Date { start }
    }

    /// A shade narrower than this has no room for its words.
    public static let shadeWordsShare = 0.06
    /// About two points on an iPad's chart, so a minute still shows on a 3 day reading.
    public static let thinnestShadeShare = 0.003

    private static let flagOrder: [CO2MinuteFlag] = [.stuck, .moved, .breath, .gap, .settling]

    /// Neighbouring minutes that aren't used are one shade. A running chart doesn't call minutes
    /// missing: the sensor keeps them, and they come in with the log.
    public static func shades(_ minutes: [CO2SessionMinute], running: Bool, domain: ClosedRange<Date>) -> [Shade] {
        let span = max(domain.upperBound.timeIntervalSince(domain.lowerBound), 1)
        var result: [Shade] = []
        var lastIndex: Int?
        var names: [String] = []

        func close() {
            guard var shade = result.last else { return }
            shade.reason = names.isEmpty ? nil : names.joined(separator: ", ")
            shade.showsReason = shade.reason != nil && shade.end.timeIntervalSince(shade.start) / span >= shadeWordsShare - 1e-9
            let thinnest = span * thinnestShadeShare
            if shade.end.timeIntervalSince(shade.start) < thinnest { shade.end = shade.start.addingTimeInterval(thinnest) }
            result[result.count - 1] = shade
            names = []
        }

        for minute in minutes {
            let flags = running ? minute.flags.subtracting([.gap]) : minute.flags
            guard let flag = flagOrder.first(where: flags.contains) else { continue }
            let end = minute.start.addingTimeInterval(60)
            if let lastIndex, lastIndex + 1 == minute.index {
                result[result.count - 1].end = end
            } else {
                close()
                result.append(Shade(start: minute.start, end: end, reason: nil, showsReason: false))
            }
            lastIndex = minute.index
            if flag != .settling {
                let name = CO2SessionText.name(of: flag)
                if !names.contains(name) { names.append(name) }
            }
        }
        close()
        return result
    }

    // MARK: Being away

    static let awayAfterSeconds: TimeInterval = 5 * 60

    /// A running reading's last reading is old: the iPad hasn't been near the sensor.
    public static func isAway(minutes: [CO2SessionMinute], start: Date, now: Date) -> Bool {
        let last = minutes.last { $0.reading != nil }?.reading?.time ?? start
        return now.timeIntervalSince(last) > awayAfterSeconds
    }

    // MARK: Marks

    public struct Mark: Equatable, Identifiable, Sendable {
        public var time: Date
        /// Nil when a neighbour's label already says it.
        public var label: String?
        public var id: Date { time }
    }

    /// Labels closer than this share of the width would sit on each other.
    static let labelShare = 0.08

    /// A rule at each change the form holds, inside the reading.
    public static func marks(peopleChanges: [CO2SessionAir.PeopleChange], airChangedAt: [Date], domain: ClosedRange<Date>) -> [Mark] {
        let span = max(domain.upperBound.timeIntervalSince(domain.lowerBound), 1)
        let all = peopleChanges.map { (time: $0.at, label: CO2SessionText.peopleLabel($0.people)) }
            + airChangedAt.map { (time: $0, label: CO2SessionText.airChangedMark) }
        let inside = all.filter { $0.time > domain.lowerBound && $0.time < domain.upperBound }.sorted { $0.time < $1.time }
        var result: [Mark] = []
        var labeled: Int?
        for mark in inside {
            if let labeled, mark.time.timeIntervalSince(result[labeled].time) / span < labelShare {
                let text = result[labeled].label ?? ""
                if !text.contains(mark.label) { result[labeled].label = text + ", " + mark.label }
                if result.last?.time == mark.time { continue }
                result.append(Mark(time: mark.time, label: nil))
            } else {
                if result.last?.time == mark.time { continue }
                result.append(Mark(time: mark.time, label: mark.label))
                labeled = result.count - 1
            }
        }
        return result
    }
}
