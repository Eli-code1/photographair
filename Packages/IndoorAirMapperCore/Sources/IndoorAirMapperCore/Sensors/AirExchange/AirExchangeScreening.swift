import Foundation

/// A stretch of a monitor's log the air exchange fit leaves out, and why. The reason is for the export, the
/// flight recorder and Diagnostics; a screen says at most that a stretch was left out, never how it was found.
public struct AirExchangeSetAside: Codable, Equatable, Hashable, Sendable {
    public enum Reason: String, Codable, Sendable, CaseIterable {
        /// Someone breathed close to the monitor: a rise faster than the room can rise, then back down.
        case breathNearMonitor
        /// The monitor was carried outdoors (or into the cold): a sharp temperature drop with outdoor-like CO2, with
        /// or without lost readings.
        case monitorOutdoors
        /// The readings stopped for longer than three logging intervals.
        case missingReadings
        /// The sensor's level moved in one step with nothing else changing: it set itself again.
        case calibrationStep
        /// A file from a later build said something this build doesn't know: it still ends a fit window.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Reason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public var start: Date
    public var end: Date
    public var reason: Reason

    public init(start: Date, end: Date, reason: Reason) {
        self.start = start
        self.end = end
        self.reason = reason
    }

    /// Breath near the monitor only takes its own minutes out: the room's fall goes on around a plume. The
    /// others break the log, so no fit runs across them.
    public var endsAFitWindow: Bool { reason != .breathNearMonitor }

    public func covers(_ time: Date) -> Bool { time >= start && time <= end }
}

/// The screening rules of the research report ("Screening rules from physics and sensor specifications"). Each
/// number says where it comes from. None was set from the owner's rooms, which are a test set only; they still
/// need checking in other buildings.
public enum AirExchangeScreening {
    /// What the screening needs to know about the room and the monitor.
    public struct Room: Codable, Equatable, Hashable, Sendable {
        public var volumeCubicMeters: Double?
        /// The most people the person named for the reading. Fewer than one counts as one.
        public var people: Int
        /// The monitor sat within a metre of a seat or a bed (`MonitorPlacementCheck.monitorNearPeople`).
        public var monitorNearPeople: Bool

        public init(volumeCubicMeters: Double?, people: Int, monitorNearPeople: Bool) {
            self.volumeCubicMeters = volumeCubicMeters
            self.people = people
            self.monitorNearPeople = monitorNearPeople
        }
    }

    // MARK: Breath near the monitor

    /// A well-mixed room with no air exchange rises at most 60,000 x N x G / V ppm a minute (the mass balance,
    /// G in L/s, V in m3), with G = 0.0053 L/s, NIST's highest residential adult value (TN 2213, Table 3).
    static let ceilingPPMPerMinutePerLiterPerSecondPerCubicMeter = 60_000.0
    /// The report's margin over that ceiling: a rise 1.5 times faster than the room could rise is a plume.
    static let ceilingMargin = 1.5
    /// With the monitor within a metre of a seat or bed the margin goes (judgment, not measured): the ceiling
    /// itself already assumes no air exchange at all, so any rise past it is a plume.
    static let nearPeopleCeilingMargin = 1.0
    /// The report reads the rise over 5 minutes.
    static let riseMinutes = 5.0
    /// Each reading is read through a running median of five, so one odd reading isn't a rise.
    static let smoothingReadings = 5
    /// A rise must also stand clear of the noise: four standard deviations of the difference of two
    /// five-reading medians, which is about 3 times the minute-to-minute noise (judgment).
    static let riseNoiseMultiple = 3.0
    /// "A fall back to within about 30 ppm of the level before" (the report).
    static let backWithinPPM = 30.0
    /// The level before is the median of the 10 minutes before the rise (judgment).
    static let levelBeforeMinutes = 10.0
    /// The peak is the highest point in the 30 minutes after the rise is seen (judgment).
    static let peakSearchMinutes = 30.0
    /// The fall back must come within 2 hours of the peak, four of Few and Elwell's settling skips (judgment):
    /// a rise that stays longer is people in the room, not a plume.
    static let returnSearchMinutes = 120.0
    /// Set aside until 30 minutes after the peak or until the level is back, whichever is later: Few and
    /// Elwell's (2021) 30-minute settling skip.
    static let afterPeakMinutes = 30.0
    /// Near people, twice that (judgment): a cloud built up beside a person takes longer to mix away.
    static let nearPeopleAfterPeakMinutes = 60.0

    /// The fastest a well-mixed room can rise, in ppm a minute, with the report's margin (none near people).
    public static func breathCeilingPPMPerMinute(people: Int, volumeCubicMeters: Double, monitorNearPeople: Bool) -> Double {
        let margin = monitorNearPeople ? nearPeopleCeilingMargin : ceilingMargin
        return margin * ceilingPPMPerMinutePerLiterPerSecondPerCubicMeter * Double(max(people, 1)) * PersilyGeneration.manLightActivity / volumeCubicMeters
    }

    // MARK: The monitor outdoors

    /// "A temperature drop of 3 C or more within 10 minutes" (the report; inferred from physics, not validated). With
    /// outdoor-like CO2 near it that is enough (fix round 1, the review's note 17): the Aranet4 keeps its own
    /// history while carried, so a short trip often loses no reading. A lost reading nearby only moves the start.
    static let outdoorDropCelsius = 3.0
    static let outdoorDropMinutes = 10.0
    /// Outdoor air reads about 420 ppm; the report's band is 380 to 480.
    static let outdoorBandPPM = 380.0...480.0
    /// Or "more than 150 ppm below the room's usual floor": a house can't take a room below its own air.
    static let belowFloorPPM = 150.0
    /// The room's floor is the lowest running median over the day before (24 hours, judgment).
    static let floorLookbackHours = 24.0
    /// Signs this close together belong to one trip (the report's "nearby"; 10 minutes, judgment).
    static let nearbyMinutes = 10.0
    /// "From 10 minutes before the first sign until 30 minutes after temperature is back within 1 C."
    static let outdoorBeforeMinutes = 10.0
    static let outdoorAfterWarmMinutes = 30.0
    static let warmAgainWithinCelsius = 1.0

    // MARK: Missing readings and calibration steps

    /// "A gap longer than three logging intervals ends any fit window": readings more than three intervals apart.
    static let gapIntervals = 3.0
    /// Task b93 (the review's I5): a calibration step is judged against the local trend, not against flat sides. Build 84
    /// compared the medians of 10 readings on each side, so a smooth fall or rise steeper than about 5 ppm a minute read
    /// as a step in a fifth to over half of 3-hour stretches. Now a straight line is fitted to each side by least squares
    /// and the step is the jump between the two lines at the step, which a smooth curve through both sides can't make:
    /// on a curve that bends evenly the two lines' errors at the step are the same and cancel. Each side is read over up
    /// to 40 readings (judgment, from the task's development runs: a line reads its level at the step less well than a
    /// median reads a flat level, so it needs more readings to find a 60 ppm step as often as build 84 did when the noise
    /// carries; with 50 or 60 a fall of 1 an hour bends enough inside a side to read as steps), all within 1.5 times the
    /// time they take at the logging interval (`stepSideReach`), as build 84 read its 10.
    static let stepSideReadings = 40
    /// A side reaches back (or on) at most this many times the time its `stepSideReadings` take at the logging
    /// interval, so a lost reading or two doesn't shorten it, and a long gap does (build 84's 1.5).
    static let stepSideReach = 1.5
    /// The two readings at a step are at most this many logging intervals apart, so a step is never read across lost
    /// readings (build 84's 1.5; a longer gap is `missingReadings`).
    static let stepNeighbourIntervals = 1.5
    /// At least 5 on each side, as in build 84, so the running page can find a big step a few readings after it (a 150
    /// ppm step in the tests: 5 or 6). A short side reads its line less well, so its jump's noise is larger and it needs
    /// a bigger jump. So a step in a reading's first 40 minutes is found less often than build 84 found it when the noise
    /// carries (the review's M1: a 70 ppm step at minute 5, 136 of 200 against 192; at minute 40, 183 against 192); the
    /// start of a reading rarely holds the fall the answer reads.
    static let stepMinimumSideReadings = 5
    /// Two steps are at least 10 readings apart: the readings after a step are not tested again (build 84's spacing).
    static let stepSpacingReadings = 10
    /// The jump must stand more than this many of its own noises clear (judgment, from the task's development runs: about
    /// 170 places are tested in 3 hours, so each must be passed by chance well under once in 10,000 times, about 4
    /// standard deviations, and the noise is itself read from the reading with some error; alone, 4.3 let 5 percent of
    /// carried stretches through and 5 found a 60 ppm step less often than build 84 when the noise carries, so the bend
    /// test, `stepBendNoiseMultiple`, takes out the rest).
    static let stepNoiseMultiple = 4.3
    /// Most of it at once, right at the step: the `stepNearestReadings` readings on each side of it, each taken to the
    /// step along the slope of either side's line (the one that leaves less), differ by at least half the jump in their
    /// medians (judgment). A corner, where a rise begins or people leave, changes the slope but makes no jump at the step,
    /// so it gives about none. Fix round 1 (the review's I2): read from medians, not from the two single readings at the
    /// step, whose difference holds the noise of two readings and turned down 1 real 70 ppm step in about 70.
    static let stepShareAtOnce = 0.5
    /// The readings nearest the step on each side that "at once" (`stepShareAtOnce`) and "from each side"
    /// (`stepShareFromEachSide`) read, by their median: three, build 84's own number for its "at once" (judgment: few
    /// enough to sit right at the step, enough that one odd reading doesn't decide).
    static let stepNearestReadings = 3
    /// And seen from each side: each side's own line at the step, against the `stepNearestReadings` nearest readings of the other side
    /// taken back to the step along that line, shows at least half the jump the same way (judgment), so a corner inside
    /// one side, where that side's line misses, is no step.
    static let stepShareFromEachSide = 0.5
    /// No bend explains it: the jump is read again with a smooth curve that bends once (as CO2 does where a rise begins
    /// or people leave) fitted under it, a quadratic plus a bend, with the bend at every half interval across the two
    /// sides at least this many intervals from the step, and it must still stand `stepBendNoiseMultiple` of its own
    /// noises clear at every one. A side's line carried past a bend inside it misses by the slope's change times the
    /// distance, which longer sides don't shrink; a bend can't make a jump, so a real step stays. Closer bends are the
    /// two lines' own (they may change slope at the step) and `stepShareAtOnce` (judgment).
    static let stepBendIntervalsAway = 2.0
    /// The jump with a bend under it must stand this many of its own noises clear: fewer than `stepNoiseMultiple`,
    /// since the jump already stood that many clear of the two lines and this test only has to tell a bend's leftover,
    /// which is noise alone, from a step; with a bend near the step the jump is read much less well (judgment, from the
    /// task's development runs: with 3, a 60 ppm step in a fall with carried noise was found less often than build 84
    /// found it; with 2.5, 5 in 200 carried stretches kept a false step).
    static let stepBendNoiseMultiple = 2.75
    /// Both sides smooth: the spread (robust standard deviation) of each side about its own line under half the jump
    /// (build 84's flat share, now about a line instead of a level).
    static let stepFlatShare = 0.5
    /// "No matching change in temperature": under 1 C between the sides (judgment).
    static let stepTemperatureCelsius = 1.0
    /// The jump's noise comes from the whole reading's noise (`stepNoise`): second differences of the readings one
    /// interval apart and this many intervals apart, each over the sensor's stated error at its middle reading. A
    /// second difference cancels a slope and most of a bend, and 5 intervals apart it sees the noise that carries from
    /// one reading to the next, which the 1-interval ones miss (task b86's lesson; `AirExchangeBins.levelNoisePPM` reads
    /// 5 minutes apart for the same reason).
    static let stepNoiseLagReadings = 5
    /// The carry is read on a grid this fine, from 0 to `AirExchangeBins.largestCarry` (as `AirExchangeBins.meanNoise`
    /// reads its own; a finer grid moves the jump's noise by under a percent).
    static let stepCarryGrid = 0.01

    /// Every stretch to leave out, oldest first.
    public static func setAsides(_ readings: [AirExchangeReading], room: Room, loggingIntervalSeconds: Double = 60) -> [AirExchangeSetAside] {
        let sorted = readings.sorted { $0.time < $1.time }
        var found = missingReadings(sorted, intervalSeconds: loggingIntervalSeconds)
        found += monitorOutdoors(sorted, intervalSeconds: loggingIntervalSeconds)
        found += calibrationSteps(sorted, intervalSeconds: loggingIntervalSeconds)
        if let volume = room.volumeCubicMeters, volume > 0 {
            found += breathNearMonitor(sorted, room: room, volumeCubicMeters: volume, intervalSeconds: loggingIntervalSeconds)
        }
        return found.sorted { (first: AirExchangeSetAside, second: AirExchangeSetAside) -> Bool in
            first.start != second.start ? first.start < second.start : first.reason.rawValue < second.reason.rawValue
        }
    }

    private static func present(_ readings: [AirExchangeReading]) -> [(time: Date, ppm: Double)] {
        readings.compactMap { reading in reading.ppm.map { (reading.time, $0) } }
    }

    /// Audit SENS-2: a breath plume rises in a few minutes; people filling a room raise it for as long as they stay. A
    /// stretch set aside as breath whose level took this long to climb from a tenth to nine tenths of its rise, and
    /// climbed faster than the people named could make it (`morePeopleLikely`), is people, more than were named.
    static let peopleRiseMinutes = 15.0

    /// Whether a stretch set aside as breath near the monitor rose the way a room full of people does: more people
    /// were likely in the room than were named. Both must hold: the level took `peopleRiseMinutes` or more to climb
    /// from a tenth to nine tenths of its rise (a plume does it in a few), and from half to nine tenths it climbed on
    /// average faster than the people named could make the room rise (`breathCeilingPPMPerMinute`; review 2, M2: one
    /// person at a desk beside the sensor jumps it at once, then the room's own climb is slow, well under the ceiling).
    /// `setAsides`: the screening already worked out, when there is one. `fallFrom` and `fallUntil`: the fall that gave
    /// no answer; only a stretch that overlaps it counts (review 2, M2: a morning meeting says nothing about an
    /// afternoon fall).
    public static func morePeopleLikely(_ readings: [AirExchangeReading], room: Room, loggingIntervalSeconds: Double = 60,
                                        setAsides known: [AirExchangeSetAside]? = nil, fallFrom: Date? = nil, fallUntil: Date? = nil) -> Bool {
        guard let volume = room.volumeCubicMeters, volume > 0 else { return false }
        let breath = (known ?? setAsides(readings, room: room, loggingIntervalSeconds: loggingIntervalSeconds)).filter { stretch in
            guard stretch.reason == .breathNearMonitor else { return false }
            if let fallFrom, stretch.end < fallFrom { return false }
            if let fallUntil, stretch.start > fallUntil { return false }
            return true
        }
        guard !breath.isEmpty else { return false }
        let ceiling = breathCeilingPPMPerMinute(people: room.people, volumeCubicMeters: volume, monitorNearPeople: room.monitorNearPeople)
        let kept = present(readings.sorted { $0.time < $1.time })
        return breath.contains { stretch in
            let inside = kept.filter { $0.time >= stretch.start && $0.time <= stretch.end }
            guard inside.count > smoothingReadings else { return false }
            let smooth = runningMedians(inside.map(\.ppm))
            guard let peak = smooth.indices.max(by: { smooth[$0] < smooth[$1] }), let base = smooth[...peak].min(), smooth[peak] > base else { return false }
            let rise = smooth[peak] - base
            guard let low = smooth[...peak].firstIndex(where: { $0 >= base + 0.1 * rise }),
                  let half = smooth[...peak].firstIndex(where: { $0 >= base + 0.5 * rise }),
                  let high = smooth[...peak].firstIndex(where: { $0 >= base + 0.9 * rise }) else { return false }
            guard inside[high].time.timeIntervalSince(inside[low].time) >= peopleRiseMinutes * 60 else { return false }
            let climbMinutes = inside[high].time.timeIntervalSince(inside[half].time) / 60
            // Half and nine tenths crossed together: a jump, not a room filling.
            guard climbMinutes > 0 else { return false }
            return (smooth[high] - smooth[half]) / climbMinutes > ceiling
        }
    }

    static func missingReadings(_ readings: [AirExchangeReading], intervalSeconds: Double) -> [AirExchangeSetAside] {
        let kept = present(readings)
        return zip(kept, kept.dropFirst()).compactMap { before, after in
            after.time.timeIntervalSince(before.time) > gapIntervals * intervalSeconds
                ? AirExchangeSetAside(start: before.time, end: after.time, reason: .missingReadings) : nil
        }
    }

    static func runningMedians(_ values: [Double]) -> [Double] {
        let reach = smoothingReadings / 2
        return values.indices.map { AirExchangeBins.median(Array(values[max($0 - reach, 0)...min($0 + reach, values.count - 1)])) }
    }

    static func breathNearMonitor(_ readings: [AirExchangeReading], room: Room, volumeCubicMeters: Double, intervalSeconds: Double) -> [AirExchangeSetAside] {
        let kept = present(readings)
        guard kept.count > smoothingReadings else { return [] }
        let smooth = runningMedians(kept.map(\.ppm))
        let noise = AirExchangeBins.minuteNoisePPM(kept.map(\.ppm))
        let ceiling = breathCeilingPPMPerMinute(people: room.people, volumeCubicMeters: volumeCubicMeters, monitorNearPeople: room.monitorNearPeople)
        let afterPeak = (room.monitorNearPeople ? nearPeopleAfterPeakMinutes : afterPeakMinutes) * 60
        // Each reading's index by its minute on the logging clock, to find the reading 5 minutes before.
        func slot(_ time: Date) -> Int { Int((time.timeIntervalSince1970 / intervalSeconds).rounded()) }
        var bySlot: [Int: Int] = [:]
        for (index, reading) in kept.enumerated() { bySlot[slot(reading.time)] = index }
        let back = Int((riseMinutes * 60 / intervalSeconds).rounded())
        var found: [AirExchangeSetAside] = []
        var index = 0
        while index < kept.count {
            defer { index += 1 }
            guard let earlier = bySlot[slot(kept[index].time) - back] else { continue }
            let rise = smooth[index] - smooth[earlier]
            guard rise > max(riseMinutes * ceiling, riseNoiseMultiple * noise) else { continue }
            let riseStart = kept[earlier].time
            let levelFrom: Date = riseStart.addingTimeInterval(-levelBeforeMinutes * 60)
            var levelReadings: [Double] = []
            for reading in kept where reading.time >= levelFrom && reading.time <= riseStart { levelReadings.append(reading.ppm) }
            let before: Double = AirExchangeBins.median(levelReadings)
            let peakEnd: Date = kept[index].time.addingTimeInterval(peakSearchMinutes * 60)
            var peak: Int = index
            var look: Int = index
            while look < kept.count && kept[look].time <= peakEnd {
                if smooth[look] > smooth[peak] { peak = look }
                look += 1
            }
            let returnEnd: Date = kept[peak].time.addingTimeInterval(returnSearchMinutes * 60)
            let backLevel: Double = before + backWithinPPM
            var backAt: Int?
            look = peak
            while look < kept.count && kept[look].time <= returnEnd {
                if smooth[look] <= backLevel { backAt = look; break }
                look += 1
            }
            guard let backAt else { continue }
            let end = max(kept[peak].time.addingTimeInterval(afterPeak), kept[backAt].time)
            // From a further 5 minutes back, so the rise's own start is in, wherever in it the rise was first seen.
            found.append(AirExchangeSetAside(start: riseStart.addingTimeInterval(-riseMinutes * 60), end: end, reason: .breathNearMonitor))
            index = kept.firstIndex { $0.time > end } ?? kept.count
            index -= 1
        }
        return found
    }

    static func monitorOutdoors(_ readings: [AirExchangeReading], intervalSeconds: Double) -> [AirExchangeSetAside] {
        let temperatures = readings.compactMap { reading in reading.temperatureCelsius.map { (time: reading.time, celsius: $0) } }
        let kept = present(readings)
        let smooth = runningMedians(kept.map(\.ppm))
        let window = max(Int((outdoorDropMinutes * 60 / intervalSeconds).rounded()), 1)
        var gaps: [(start: Date, end: Date)] = []
        for place in kept.indices.dropFirst() where kept[place].time.timeIntervalSince(kept[place - 1].time) > 1.5 * intervalSeconds {
            gaps.append((start: kept[place - 1].time, end: kept[place].time))
        }
        var found: [AirExchangeSetAside] = []
        var index = 1
        while index < temperatures.count {
            defer { index += 1 }
            // The window counts logged readings, so lost minutes don't count toward the 10: the sensor saw nothing then.
            let previous = temperatures[max(index - window, 0)..<index]
            guard let warm = previous.max(by: { $0.celsius < $1.celsius }),
                  warm.celsius - temperatures[index].celsius >= outdoorDropCelsius else { continue }
            let cold = temperatures[index]
            let from = warm.time.addingTimeInterval(-nearbyMinutes * 60)
            let to = cold.time.addingTimeInterval(nearbyMinutes * 60)
            let floorFrom = warm.time.addingTimeInterval(-floorLookbackHours * 3600)
            var floor: Double?
            for (place, reading) in kept.enumerated() where reading.time >= floorFrom && reading.time < warm.time {
                floor = min(floor ?? smooth[place], smooth[place])
            }
            let tooLow: Double = (floor ?? -Double.infinity) - belowFloorPPM
            var firstOutdoor: Date?
            for reading in kept where reading.time >= from && reading.time <= to {
                if outdoorBandPPM.contains(reading.ppm) || reading.ppm < tooLow { firstOutdoor = reading.time; break }
            }
            let firstGap: (start: Date, end: Date)? = gaps.first { (gap: (start: Date, end: Date)) -> Bool in gap.end >= from && gap.start <= to }
            guard let firstOutdoor else { continue }
            let firstSign: Date = min(warm.time, firstGap?.start ?? firstOutdoor, firstOutdoor)
            let start: Date = firstSign.addingTimeInterval(-outdoorBeforeMinutes * 60)
            let warmAgain = temperatures[index...].first { $0.celsius >= warm.celsius - warmAgainWithinCelsius }
            let end = warmAgain.map { $0.time.addingTimeInterval(outdoorAfterWarmMinutes * 60) } ?? (readings.last?.time ?? cold.time)
            found.append(AirExchangeSetAside(start: start, end: end, reason: .monitorOutdoors))
            index = temperatures.firstIndex { $0.time > end } ?? temperatures.count
            index -= 1
        }
        return found
    }

    /// A straight line through one side of a possible step, by least squares, in logging intervals from the step.
    struct StepLine {
        let center: Double
        let level: Double
        let slope: Double
        let timeSpread: Double
        let count: Int

        init?(_ points: [(at: Double, ppm: Double)]) {
            guard points.count >= 2 else { return nil }
            let count = Double(points.count)
            let center = points.map(\.at).reduce(0, +) / count
            let level = points.map(\.ppm).reduce(0, +) / count
            var timeSpread = 0.0, together = 0.0
            for point in points {
                timeSpread += (point.at - center) * (point.at - center)
                together += (point.at - center) * (point.ppm - level)
            }
            guard timeSpread > 0 else { return nil }
            self.center = center
            self.level = level
            self.slope = together / timeSpread
            self.timeSpread = timeSpread
            self.count = points.count
        }

        func value(at time: Double) -> Double { level + slope * (time - center) }

        /// How much the reading at `time` counts in the line's value at `target`.
        func weight(of time: Double, at target: Double) -> Double { 1 / Double(count) + (target - center) * (time - center) / timeSpread }
    }

    /// The two sides of a possible step between `index - 1` and `index`, each a line through up to `stepSideReadings`
    /// readings within 1.5 times the time they take, times in intervals from the moment halfway between the two readings.
    struct StepSides {
        let before: [(at: Double, ppm: Double)]
        let after: [(at: Double, ppm: Double)]
        let beforeLine: StepLine
        let afterLine: StepLine

        /// The after line less the before line, at the step.
        var jump: Double { afterLine.value(at: 0) - beforeLine.value(at: 0) }
    }

    static func stepSides(_ points: [(time: Date, ppm: Double)], at index: Int, intervalSeconds: Double) -> StepSides? {
        guard index > 0, index < points.count else { return nil }
        let moment = points[index - 1].time.addingTimeInterval(points[index].time.timeIntervalSince(points[index - 1].time) / 2)
        let reach = Double(stepSideReadings) * intervalSeconds * stepSideReach
        func at(_ point: (time: Date, ppm: Double)) -> (at: Double, ppm: Double) { (point.time.timeIntervalSince(moment) / intervalSeconds, point.ppm) }
        let before = points[max(index - stepSideReadings, 0)..<index].filter { points[index].time.timeIntervalSince($0.time) <= reach }.map(at)
        let after = points[index..<min(index + stepSideReadings, points.count)].filter { $0.time.timeIntervalSince(points[index].time) <= reach }.map(at)
        guard before.count >= stepMinimumSideReadings, after.count >= stepMinimumSideReadings,
              let beforeLine = StepLine(before), let afterLine = StepLine(after) else { return nil }
        return StepSides(before: before, after: after, beforeLine: beforeLine, afterLine: afterLine)
    }

    /// The size of a step whose first reading on the new level is `index`: the jump between its two sides' lines, as the
    /// step rule reads it (task b93, for `AirExchangeTurns.levelledAcrossSteps`). Nil when a side is too short.
    static func stepJump(_ points: [(time: Date, ppm: Double)], at index: Int, intervalSeconds: Double = 60) -> Double? {
        stepSides(points, at: index, intervalSeconds: intervalSeconds)?.jump
    }

    /// The noise the step rule reads a jump against, for the whole reading: its size as a share of the sensor's stated
    /// error (`CO2AirRules.sensorErrorPPM`) at each level, and how much of it carries from one reading to the next (an
    /// AR(1), between 0 and `AirExchangeBins.largestCarry`). An AR(1)'s second difference L readings apart has the
    /// variance 6 - 8 c^L + 2 c^2L times the reading's; the carry is the one whose ratio of the 1-reading to the
    /// `stepNoiseLagReadings` second differences matches the reading's, and the size follows from the latter. The
    /// stated error grows with the level as an NDIR sensor's noise does, so the share holds across a fall; it is read
    /// from the whole reading because a few hours are needed to read it well enough (judgment, from the task's port:
    /// read over an hour or two, its errors let 5 to 10 percent of stretches through). Nil with fewer than
    /// `AirExchangeBins.minimumPairsPerLag` second differences.
    struct StepNoise: Equatable {
        let share: Double
        let carry: Double
    }

    static func stepNoise(_ points: [(time: Date, ppm: Double)], intervalSeconds: Double) -> StepNoise? {
        func spread(lagReadings: Int) -> Double? {
            let lag = Double(lagReadings) * intervalSeconds
            let slack = min(20, intervalSeconds / 3)
            var differences: [Double] = []
            var middle = 0, far = 0
            for index in points.indices {
                middle = max(middle, index + 1)
                while middle < points.count && points[middle].time.timeIntervalSince(points[index].time) < lag - slack { middle += 1 }
                guard middle < points.count, points[middle].time.timeIntervalSince(points[index].time) <= lag + slack else { continue }
                far = max(far, middle + 1)
                while far < points.count && points[far].time.timeIntervalSince(points[index].time) < 2 * lag - slack { far += 1 }
                guard far < points.count, points[far].time.timeIntervalSince(points[index].time) <= 2 * lag + slack else { continue }
                let error = CO2AirRules.sensorErrorPPM(atAverage: points[middle].ppm)
                differences.append((points[far].ppm - 2 * points[middle].ppm + points[index].ppm) / error)
            }
            guard differences.count >= AirExchangeBins.minimumPairsPerLag else { return nil }
            let center = AirExchangeBins.median(differences)
            return 1.4826 * AirExchangeBins.median(differences.map { abs($0 - center) })
        }
        guard let near = spread(lagReadings: 1), let far = spread(lagReadings: stepNoiseLagReadings), far > 0 else { return nil }
        func shape(_ carry: Double, _ lag: Int) -> Double { 6 - 8 * pow(carry, Double(lag)) + 2 * pow(carry, Double(2 * lag)) }
        let ratio = (near / far) * (near / far)
        var best = (carry: 0.0, miss: Double.infinity)
        for place in 0...Int((AirExchangeBins.largestCarry / stepCarryGrid).rounded()) {
            let carry = Double(place) * stepCarryGrid
            let miss = abs(shape(carry, 1) / shape(carry, stepNoiseLagReadings) - ratio)
            if miss < best.miss { best = (carry, miss) }
        }
        return StepNoise(share: far / shape(best.carry, stepNoiseLagReadings).squareRoot(), carry: best.carry)
    }

    /// One standard deviation of a step's jump: the reading's noise at the step's level (or the two sides' own spread
    /// about their lines, when more), through the two lines' weights, with the noise carrying `carry` from one reading
    /// to the next, and never less than without the carry. Without the reading's noise (too few readings), the spread
    /// of the two sides about their lines with the most carry `AirExchangeBins.largestCarry`, so a short reading needs
    /// a bigger jump. Also gives the noise of one reading and the carry it used.
    static func jumpNoise(_ sides: StepSides, noise: StepNoise?) -> (jump: Double, unit: Double, carry: Double) {
        let times = sides.before.map(\.at) + sides.after.map(\.at)
        let weights = sides.before.map { -sides.beforeLine.weight(of: $0.at, at: 0) } + sides.after.map { sides.afterLine.weight(of: $0.at, at: 0) }
        let level = (sides.beforeLine.value(at: 0) + sides.afterLine.value(at: 0)) / 2
        let residuals = sides.before.map { $0.ppm - sides.beforeLine.value(at: $0.at) } + sides.after.map { $0.ppm - sides.afterLine.value(at: $0.at) }
        let middle = AirExchangeBins.median(residuals)
        let here = 1.4826 * AirExchangeBins.median(residuals.map { abs($0 - middle) })
        let unit: Double
        let carry: Double
        if let noise {
            // Never less than the two sides' own spread about their lines: a sensor's noise needn't grow with the level
            // exactly as its stated error does.
            unit = max(noise.share * CO2AirRules.sensorErrorPPM(atAverage: level), here, AirExchangeBins.noiseFloorPPM)
            carry = noise.carry
        } else {
            unit = max(here, AirExchangeBins.noiseFloorPPM)
            carry = AirExchangeBins.largestCarry
        }
        let carried = CarriedPowers(carry: carry)
        var together = 0.0
        for first in weights.indices {
            for second in weights.indices {
                together += weights[first] * weights[second] * carried.at(abs(times[first] - times[second]))
            }
        }
        // Never less than the same noise without any carry.
        let alone = weights.map { $0 * $0 }.reduce(0, +)
        return (unit * max(together, alone).squareRoot(), unit, carry)
    }

    /// The jump read with a bend under it (`stepBendIntervalsAway`): the least, over the bends, of the step's size in a
    /// fit of 1, the time, its square, the time past the bend and the step, over its own noise (as `jumpNoise` reads
    /// it, through that fit's weights), in the jump's own direction. Nil when no bend could be fitted.
    static func leastJumpPastABend(_ sides: StepSides, sign: Double, unit: Double, carry: Double) -> Double? {
        let points = sides.before + sides.after
        guard let first = points.first?.at, let last = points.last?.at else { return nil }
        let carried = CarriedPowers(carry: carry)
        var least: Double?
        for half in Int((2 * first).rounded(.up))...Int((2 * last).rounded(.down)) {
            let bend = Double(half) / 2
            guard abs(bend) >= stepBendIntervalsAway else { continue }
            func row(_ time: Double) -> [Double] { [1, time, time * time, max(time - bend, 0), time > 0 ? 1 : 0] }
            let rows = points.map { row($0.at) }
            var normal = [[Double]](repeating: [Double](repeating: 0, count: 5), count: 5)
            for terms in rows {
                for one in 0..<5 { for other in 0..<5 { normal[one][other] += terms[one] * terms[other] } }
            }
            // The step's weights: its row of the inverse, times each reading's terms.
            guard let column = solveLinear(normal, [0, 0, 0, 0, 1]) else { continue }
            let weights = rows.map { zip($0, column).map { $0 * $1 }.reduce(0, +) }
            let size = zip(weights, points).map { $0 * $1.ppm }.reduce(0, +) * sign
            var together = 0.0
            for one in weights.indices {
                for other in weights.indices { together += weights[one] * weights[other] * carried.at(abs(points[one].at - points[other].at)) }
            }
            let alone = weights.map { $0 * $0 }.reduce(0, +)
            let noise = unit * max(together, alone).squareRoot()
            guard noise > 0 else { continue }
            least = min(least ?? size / noise, size / noise)
        }
        return least
    }

    /// The carry's powers at whole intervals apart, found once; others by `pow`.
    final class CarriedPowers {
        let carry: Double
        private var powers: [Double] = [1]
        init(carry: Double) { self.carry = carry }
        func at(_ apart: Double) -> Double {
            let whole = apart.rounded()
            guard abs(apart - whole) < 1e-6, whole < 10_000 else { return pow(carry, apart) }
            let lag = Int(whole)
            while powers.count <= lag { powers.append(powers[powers.count - 1] * carry) }
            return powers[lag]
        }
    }

    /// Equations in as many unknowns, by elimination with the largest pivot; nil when they don't fix the unknowns.
    static func solveLinear(_ matrix: [[Double]], _ right: [Double]) -> [Double]? {
        let size = right.count
        var rows = zip(matrix, right).map { $0 + [$1] }
        for column in 0..<size {
            guard let pivot = (column..<size).max(by: { abs(rows[$0][column]) < abs(rows[$1][column]) }),
                  abs(rows[pivot][column]) > 1e-9 * max(abs(rows[column][column]), 1) else { return nil }
            rows.swapAt(column, pivot)
            for other in 0..<size where other != column {
                let factor = rows[other][column] / rows[column][column]
                for entry in 0...size { rows[other][entry] -= factor * rows[column][entry] }
            }
        }
        return (0..<size).map { rows[$0][size] / rows[$0][$0] }
    }

    static func calibrationSteps(_ readings: [AirExchangeReading], intervalSeconds: Double) -> [AirExchangeSetAside] {
        let kept = readings.compactMap { reading in reading.ppm.map { (time: reading.time, ppm: $0, celsius: reading.temperatureCelsius) } }
        let points = kept.map { (time: $0.time, ppm: $0.ppm) }
        let noise = stepNoise(points, intervalSeconds: intervalSeconds)
        func spread(_ values: [Double]) -> Double {
            let middle = AirExchangeBins.median(values)
            return 1.4826 * AirExchangeBins.median(values.map { abs($0 - middle) })
        }
        var found: [AirExchangeSetAside] = []
        var index = 1
        while index < kept.count {
            defer { index += 1 }
            guard kept[index].time.timeIntervalSince(kept[index - 1].time) <= stepNeighbourIntervals * intervalSeconds,
                  let sides = stepSides(points, at: index, intervalSeconds: intervalSeconds) else { continue }
            let jump = sides.jump
            let size = abs(jump)
            let sign: Double = jump < 0 ? -1 : 1
            guard size > 0 else { continue }
            let before = sides.beforeLine, after = sides.afterLine
            // Quickly first: the jump's noise is never less than the reading's at this level without any carry.
            if let noise {
                let level = (before.value(at: 0) + after.value(at: 0)) / 2
                let alone = 1 / Double(before.count) + before.center * before.center / before.timeSpread + 1 / Double(after.count) + after.center * after.center / after.timeSpread
                guard size > stepNoiseMultiple * max(noise.share * CO2AirRules.sensorErrorPPM(atAverage: level), AirExchangeBins.noiseFloorPPM) * alone.squareRoot() else { continue }
            }
            let last = sides.before[sides.before.count - 1], here = sides.after[0]
            let nearBefore = sides.before.suffix(stepNearestReadings), nearAfter = sides.after.prefix(stepNearestReadings)
            // At once: the nearest readings on each side, taken to the step along either line's slope, by their medians.
            func acrossTheStep(slope: Double) -> Double {
                (AirExchangeBins.median(nearAfter.map { $0.ppm - slope * $0.at }) - AirExchangeBins.median(nearBefore.map { $0.ppm - slope * $0.at })) * sign
            }
            guard min(acrossTheStep(slope: before.slope), acrossTheStep(slope: after.slope)) >= stepShareAtOnce * size else { continue }
            // From each side: its own line against the other side's nearest readings, taken to the step along it.
            let fromAfter = (after.value(at: 0) - AirExchangeBins.median(nearBefore.map { $0.ppm - after.slope * $0.at })) * sign
            let fromBefore = (AirExchangeBins.median(nearAfter.map { $0.ppm - before.slope * $0.at }) - before.value(at: 0)) * sign
            guard fromAfter >= stepShareFromEachSide * size, fromBefore >= stepShareFromEachSide * size else { continue }
            // The step sits here: the last reading before nearer the old line, the first after nearer the new.
            guard abs(here.ppm - after.value(at: here.at)) < abs(here.ppm - before.value(at: here.at)),
                  abs(last.ppm - before.value(at: last.at)) < abs(last.ppm - after.value(at: last.at)) else { continue }
            // Both sides smooth about their own lines.
            guard spread(sides.before.map { $0.ppm - before.value(at: $0.at) }) <= stepFlatShare * size,
                  spread(sides.after.map { $0.ppm - after.value(at: $0.at) }) <= stepFlatShare * size else { continue }
            let read = jumpNoise(sides, noise: noise)
            guard size > stepNoiseMultiple * read.jump else { continue }
            // No bend explains it.
            guard let least = leastJumpPastABend(sides, sign: sign, unit: read.unit, carry: read.carry), least > stepBendNoiseMultiple else { continue }
            let reach = Double(stepSideReadings) * intervalSeconds * stepSideReach
            let now = kept[index].time
            let beforeCelsius: [Double] = kept[max(index - stepSideReadings, 0)..<index].filter { now.timeIntervalSince($0.time) <= reach }.compactMap(\.celsius)
            let afterCelsius: [Double] = kept[index..<min(index + stepSideReadings, kept.count)].filter { $0.time.timeIntervalSince(now) <= reach }.compactMap(\.celsius)
            if !beforeCelsius.isEmpty && !afterCelsius.isEmpty {
                let warmed: Double = AirExchangeBins.median(afterCelsius) - AirExchangeBins.median(beforeCelsius)
                if abs(warmed) >= stepTemperatureCelsius { continue }
            }
            found.append(AirExchangeSetAside(start: kept[index - 1].time, end: kept[index].time, reason: .calibrationStep))
            index += stepSpacingReadings - 1
        }
        return found
    }
}
