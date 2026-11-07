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
    /// A calibration step compares the medians of up to 10 readings on each side, at least 5 (judgment).
    static let stepSideReadings = 10
    static let stepMinimumSideReadings = 5
    /// The shift must be more than the sensor's stated error (30 ppm plus 3 percent), or it is only the sensor.
    /// Most of it (70 percent) happens between three readings and the next three (judgment): a room can't step.
    static let stepShareAtOnce = 0.7
    /// Both sides flat: their spread (robust standard deviation) under half the shift (judgment).
    static let stepFlatShare = 0.5
    /// "No matching change in temperature": under 1 C between the sides (judgment).
    static let stepTemperatureCelsius = 1.0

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

    static func calibrationSteps(_ readings: [AirExchangeReading], intervalSeconds: Double) -> [AirExchangeSetAside] {
        let kept = readings.compactMap { reading in reading.ppm.map { (time: reading.time, ppm: $0, celsius: reading.temperatureCelsius) } }
        let reach = Double(stepSideReadings) * intervalSeconds * 1.5
        func spread(_ values: [Double]) -> Double {
            let middle = AirExchangeBins.median(values)
            return 1.4826 * AirExchangeBins.median(values.map { abs($0 - middle) })
        }
        var found: [AirExchangeSetAside] = []
        var index = 1
        while index < kept.count {
            defer { index += 1 }
            guard kept[index].time.timeIntervalSince(kept[index - 1].time) <= 1.5 * intervalSeconds else { continue }
            let now: Date = kept[index].time
            let before: [(time: Date, ppm: Double, celsius: Double?)] = kept[max(index - stepSideReadings, 0)..<index].filter { now.timeIntervalSince($0.time) <= reach }
            let after: [(time: Date, ppm: Double, celsius: Double?)] = kept[index..<min(index + stepSideReadings, kept.count)].filter { $0.time.timeIntervalSince(now) <= reach }
            guard before.count >= stepMinimumSideReadings, after.count >= stepMinimumSideReadings else { continue }
            let beforeLevel = AirExchangeBins.median(before.map(\.ppm))
            let afterLevel = AirExchangeBins.median(after.map(\.ppm))
            let shift = afterLevel - beforeLevel
            guard abs(shift) > CO2AirRules.sensorErrorPPM(atAverage: beforeLevel) else { continue }
            // The step sits here: the last reading before on the old level, the first after on the new.
            let here: Double = kept[index].ppm
            let last: Double = kept[index - 1].ppm
            guard abs(here - afterLevel) < abs(here - beforeLevel), abs(last - beforeLevel) < abs(last - afterLevel) else { continue }
            let justBefore: Double = AirExchangeBins.median(before.suffix(3).map(\.ppm))
            let justAfter: Double = AirExchangeBins.median(after.prefix(3).map(\.ppm))
            let atOnce: Double = justAfter - justBefore
            let size: Double = abs(shift)
            guard atOnce * shift > 0, abs(atOnce) >= stepShareAtOnce * size else { continue }
            guard spread(before.map(\.ppm)) <= stepFlatShare * size, spread(after.map(\.ppm)) <= stepFlatShare * size else { continue }
            let beforeCelsius: [Double] = before.compactMap(\.celsius)
            let afterCelsius: [Double] = after.compactMap(\.celsius)
            if !beforeCelsius.isEmpty && !afterCelsius.isEmpty {
                let warmed: Double = AirExchangeBins.median(afterCelsius) - AirExchangeBins.median(beforeCelsius)
                if abs(warmed) >= stepTemperatureCelsius { continue }
            }
            found.append(AirExchangeSetAside(start: kept[index - 1].time, end: kept[index].time, reason: .calibrationStep))
            index += stepSideReadings - 1
        }
        return found
    }
}
