import Foundation

/// What the person says about a finished reading, and what the CO2 fit and the risk model make of it.
public struct CO2SessionAir: Codable, Equatable, Hashable, Sendable {
    /// Where a time on the form came from, saved so a suggested time can be told from one a person chose.
    public enum TimeSource: String, Codable, Sendable {
        /// From one door's or window's own change in the room's log, untouched.
        case roomLog
        /// From the answer to the question about a fall, untouched.
        case fallAnswer
        /// The time a new row started with, which the person left as it was.
        case untouchedDefault
        /// The person set this time.
        case typed
        /// A file from a later build said something this build doesn't know.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = TimeSource(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// From this time on, this many people were in the room. The first is the session's start.
    public struct PeopleChange: Codable, Equatable, Hashable, Sendable {
        public var at: Date
        public var people: Int
        /// How this time came about. Nil for the start, and in a file from before it was saved.
        public var timeSource: TimeSource?

        public init(at: Date, people: Int, timeSource: TimeSource? = nil) {
            self.at = at
            self.people = people
            self.timeSource = timeSource
        }
    }

    public struct Estimate: Codable, Equatable, Hashable, Sendable {
        public var volumeCubicMeters: Double
        /// One per stretch between the times the air changed.
        public var airChangesPerHour: [Double]
        public var litersPerSecond: [Double]
        /// m3 per hour per person. 0 when nobody was in the kept minutes: the fit then has no breath to find,
        /// and what it would hand back means nothing.
        public var exhalationRate: Double
        /// How far the fitted curve sits from the readings, in ppm.
        public var rootMeanSquarePPM: Double
        public var readingsUsed: Int
        public var fitsTheReadings: Bool
        /// The chance, in percent, for one other person, from one infected person.
        public var infectionRiskPercent: Double?
        public var exposedPeople: Int
        public var modelVersion: String
        /// Where the fall after everyone left was levelling off, when that's well above outdoor air: someone
        /// may still have been there, so `fitsTheReadings` is false. Nil otherwise, and in older files.
        public var levelsOffAtPPM: Double?
    }

    /// What the app asked afterwards about a fall of the CO2, and what the person said. The time the app
    /// suggested stays here whatever happens to the row it made, so a suggested time can be told from a typed one.
    public struct FallQuestion: Codable, Equatable, Hashable, Sendable {
        public enum Answer: String, Codable, Sendable {
            case everyoneLeft, airChanged, neither
            /// A file from a later build said something this build doesn't know: not worth losing the file for.
            case unknown

            public init(from decoder: any Decoder) throws {
                self = Answer(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
            }
        }

        /// The fall's first minute, as the app suggested it. Never changes.
        public var suggestedAt: Date
        /// The running median at the top and the bottom of the fall.
        public var fromPPM: Double
        public var toPPM: Double
        public var answer: Answer
        public var answeredAt: Date
        /// Where the row the answer made stands: moved when it differs from `suggestedAt`. Nil for Neither,
        /// and after the row was removed.
        public var rowAt: Date?

        public init(suggestedAt: Date, fromPPM: Double, toPPM: Double, answer: Answer, answeredAt: Date, rowAt: Date?) {
            self.suggestedAt = suggestedAt
            self.fromPPM = fromPPM
            self.toPPM = toPPM
            self.answer = answer
            self.answeredAt = answeredAt
            self.rowAt = rowAt
        }
    }

    /// What Work out the fresh air last used, and so empty when only a question has been answered yet.
    public var peopleChanges: [PeopleChange]
    /// When a window, door or fan changed during the reading.
    public var airChangedAt: [Date]
    /// Where each of `airChangedAt` came from, in the same order. Nil in a file from before it was saved.
    public var airChangedSources: [TimeSource]?
    /// An air cleaner ran during the reading. CO2 can't see what it removes, so the fresh air leaves
    /// that out and no infection estimate is made. Nil in a file from before the question.
    public var airCleanerRunning: Bool?
    public var estimate: Estimate?
    /// Nil until the person answered, and in a file from before the question.
    public var fallQuestion: FallQuestion?
    /// Why Work out gave no number the last time, so the reason is still there after reopening: a
    /// `CO2AirRules.Refusal`'s raw value, or `CO2AirRules.notWorkedOut`. Nil with a number, and in older files.
    public var refusal: String?
    /// Task b85j: the fresh air by the free-background method (`CO2AirExchange.result`), the main result.
    /// `estimate` beside it is the CAiMIRA fit, kept for comparison. Nil until worked out, and in older files.
    /// Task b97: the answer the reading shows. The fall's result, or the rise's rough answer once the person tapped Use
    /// the Rough Answer (its `method` is `riseAfterPeopleCame` only then).
    public var exchange: AirExchangeResult?
    /// Task b97: the rise after people came in, its own result (a rough rate with its range, or why it gave none),
    /// saved by every Work Out whose form names people, also when a fall gave the answer, so the export can compare the
    /// two methods. Nil when it wasn't read, and in older files.
    public var riseAnswer: AirExchangeResult?
    /// Task b97: true while the person uses the rough answer; false when a rise was read and isn't used (offered and not
    /// used, left out, or replaced by a firm answer). Nil when no rise was ever read, and in older files: not used.
    public var roughAnswerUsed: Bool?
    /// Task b97: the fall's own result while the rough answer is used, so Leave It Out brings its reason back. Nil
    /// otherwise.
    public var fallAnswer: AirExchangeResult?

    public init(peopleChanges: [PeopleChange], airChangedAt: [Date] = [], airChangedSources: [TimeSource]? = nil, airCleanerRunning: Bool? = nil, estimate: Estimate? = nil, fallQuestion: FallQuestion? = nil, refusal: String? = nil, exchange: AirExchangeResult? = nil,
                riseAnswer: AirExchangeResult? = nil, roughAnswerUsed: Bool? = nil, fallAnswer: AirExchangeResult? = nil) {
        self.peopleChanges = peopleChanges
        self.exchange = exchange
        self.riseAnswer = riseAnswer
        self.roughAnswerUsed = roughAnswerUsed
        self.fallAnswer = fallAnswer
        self.airChangedAt = airChangedAt
        self.airChangedSources = airChangedSources
        self.refusal = refusal
        self.airCleanerRunning = airCleanerRunning
        self.estimate = estimate
        self.fallQuestion = fallQuestion
    }

    /// What's saved the moment the question is answered: the answer alone. The people and times stay what
    /// Work out last used, so a number never sits beside inputs it didn't come from, and nothing looks
    /// worked out that wasn't.
    public static func answered(_ question: FallQuestion?, to saved: CO2SessionAir?) -> CO2SessionAir {
        var air = saved ?? CO2SessionAir(peopleChanges: [])
        air.fallQuestion = question
        return air
    }
}

public enum CO2AirRules {
    /// A fit needs this long a stretch of kept minutes...
    public static let minimumHours = 0.5
    /// The length of a reading the screens promise. Measured from the first kept reading to the last, the
    /// fit's half hour takes the settle plus 31 minutes, 36 at the very least. A reading's seconds in its
    /// minute and a lost minute at either end can use up a little more, so the promise is 40: someone who
    /// stops when the screen said they could isn't turned away for being too short.
    public static let promisedMinutes = 40
    /// ...and this many readings for every number it finds.
    public static let readingsPerFittedValue = 6
    /// CAiMIRA's own range of breathing, seated at rest to heavy exercise (0.51 to 3.30), with room either side.
    public static let plausibleExhalation = 0.25...4.0
    /// The sensor is good to about 30 ppm plus 3 percent; a fit further off than this has missed something.
    public static let misfitAllowancePPM = 60.0
    public static let misfitShareOfTheRise = 0.25
    /// A smaller swing is within reach of the sensor's error (about 30 ppm plus 3 percent), and a flat line only
    /// gives breathing over air, not the two apart: the fit would stay near its starting guess.
    public static let minimumSwingPPM = 100.0
    /// The swing is read through a running median of this many kept readings: one odd reading isn't the room's air.
    public static let swingMedianReadings = 5
    /// The sensor's stated error, about 30 ppm plus 3 percent of the reading. Two curves closer than it are
    /// curves the sensor doesn't promise to tell apart. Set from the sensor's statement: docs/CAIMIRA.md.
    public static let sensorErrorFixedPPM = 30.0
    public static let sensorErrorShare = 0.03
    public static let riskSamples = 5_000
    public static let riskSeed: UInt64 = 20261031
    /// The port follows this version of CAiMIRA.
    public static let modelVersion = "CAiMIRA 4.19.0"

    public enum Refusal: String, Error, Equatable, Sendable {
        case noRoomSize, tooFewReadings, noPeople, tooLittleChange
        /// The reading is fine, but a marked change of air leaves too few readings for the numbers it asks for.
        case airChangesTooClose
        /// The reading is fine, but with the marked changes the numbers can't be told apart.
        case airChangesNotPinned
        /// Audit SENS-4: the sensor logged less often than every minute, and the method reads a reading a minute.
        case sensorInterval
        /// Audit SENS-8: the iPad's clock was moved during the reading, so its minutes can't be lined up with the start.
        case clockChanged
    }

    /// Audit SENS-8: first, since nothing the person can do afterwards puts it right.
    static func clockRefusal(_ clockMovedSeconds: Double?) -> Refusal? {
        abs(clockMovedSeconds ?? 0) > CO2ClockCheck.allowedSeconds ? .clockChanged : nil
    }

    /// Audit SENS-4: the interval the fresh air method is made for. An unknown interval counts as this one, as
    /// everywhere (`CO2SessionRules.expectedIntervalSeconds`).
    /// Review of task 93, F3: the log's own spacing decides when the reading has a log (the interval recorded at Start
    /// can be the sensor's old one, since its announcement lags a setup); the recorded interval only without one.
    static func intervalRefusal(minutes: [CO2SessionMinute], recorded sensorIntervalSeconds: Int?) -> Refusal? {
        if let logged = loggedIntervalSeconds(minutes) {
            return logged > loggedIntervalMargin * Double(CO2SessionRules.expectedIntervalSeconds) ? .sensorInterval : nil
        }
        guard let seconds = sensorIntervalSeconds, seconds > CO2SessionRules.expectedIntervalSeconds else { return nil }
        return .sensorInterval
    }

    /// A median spacing up to half again a minute is a minute sensor (the log's times are worked out to the second).
    static let loggedIntervalMargin = 1.5

    /// The median spacing of the reading's log readings, nil with fewer than three.
    static func loggedIntervalSeconds(_ minutes: [CO2SessionMinute]) -> Double? {
        let times = minutes.compactMap(\.reading).filter { $0.source == .history }.map(\.time).sorted()
        guard times.count >= 3 else { return nil }
        let gaps = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }.sorted()
        return gaps[gaps.count / 2]
    }

    /// Saved in `CO2SessionAir.refusal` when the work failed for any other reason than a refusal.
    public static let notWorkedOut = "notWorkedOut"

    // The check on a fall after everyone left. All four are judgment calls, not measurements, and none was
    // set from a room. The worked example and the reasons are in docs/CAIMIRA.md.
    /// A level this many of the sensor's stated errors above outdoor air is too far to be the sensor's own
    /// offset: at about 500 ppm that's about 90 ppm, so a sensor reading 50 to 70 ppm high passes.
    static let levelMarginInSensorErrors = 2.0
    /// A free level must fit the fall better than this, in ppm of curve between the two...
    static let levelGapFloorPPM = 5.0
    /// ...and by this many times what's left over after it, which is the noise.
    static let levelGapOverNoise = 2.0
    /// A level, a size and a rate: one number's worth of readings for each.
    static let levelFittedValues = 3

    /// The CO2 fit over the kept minutes, starting from the first kept reading.
    public static func estimate(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir,
                                volumeCubicMeters: Double?) throws -> CO2SessionAir.Estimate {
        if let refusal = clockRefusal(session.clockMovedSeconds) ?? roomRefusal(volumeCubicMeters)
            ?? intervalRefusal(minutes: minutes, recorded: session.sensorIntervalSeconds) { throw refusal }
        guard let volumeCubicMeters else { throw Refusal.noRoomSize }
        let kept = keptReadings(minutes)
        guard let first = kept.first, let last = kept.last else { throw Refusal.tooFewReadings }
        let origin = first.time
        func hours(_ date: Date) -> Double { date.timeIntervalSince(origin) / 3600 }
        let end = hours(last.time)
        let ventilationTimes = ventilationHours(airChangedAt: air.airChangedAt, origin: origin, end: end)
        // The reading alone first, then what the marked changes ask of it, each with its own true reason.
        if let refusal = lengthRefusal(kept, ventilationTimes: 2) { throw refusal }
        if lengthRefusal(kept, ventilationTimes: ventilationTimes.count) != nil
            || hasShortStretch(kept: kept, stretches: stretches(kept: kept, airChangedAt: air.airChangedAt)) { throw Refusal.airChangesTooClose }

        let changes = mergedAtOneTime(air.peopleChanges)
        var occupancyTimes = [0.0]
        var people = [changes.last { hours($0.at) <= 0 }?.people ?? changes.first?.people ?? 0]
        for change in changes where hours(change.at) > 0 && hours(change.at) < end {
            occupancyTimes.append(hours(change.at))
            people.append(change.people)
        }
        occupancyTimes.append(end)
        // Someone who left before the first kept minute still counts: the fall of the CO2 after they
        // left gives the fresh air, and no breath is in those minutes to work out.
        let nobodyInTheseMinutes = !people.contains { $0 > 0 }
        guard !nobodyInTheseMinutes || changes.contains(where: { hours($0.at) <= 0 && $0.people > 0 }) else { throw Refusal.noPeople }

        let measured = kept.map(\.ppm)
        let model = try Caimira.CO2DataModel(
            volume: volumeCubicMeters,
            occupancy: Caimira.IntPiecewiseConstant(transitionTimes: occupancyTimes, values: people),
            ventilationTransitionTimes: ventilationTimes,
            times: kept.map { hours($0.time) },
            concentrations: measured,
            startConcentration: first.ppm)
        let rise = swingPPM(measured)
        if let refusal = swingRefusal(measured) { throw refusal }
        let fit = model.fit()
        let rootMeanSquare = fit.misfit / Double(measured.count).squareRoot()
        let levelsOffAt = levelOfTheLastFall(kept: kept, origin: origin, occupancyTimes: occupancyTimes, people: people, ventilationTimes: ventilationTimes)
        let fits = levelsOffAt == nil && (nobodyInTheseMinutes || plausibleExhalation.contains(fit.exhalationRate))
            && rootMeanSquare <= max(misfitAllowancePPM, rise * misfitShareOfTheRise)
        // A fit that doesn't match has no number to doubt, and its own words for the person.
        if fits, !airChangesArePinnedDown(model: model, fit: fit) {
            throw ventilationTimes.count > 2 ? Refusal.airChangesNotPinned : Refusal.tooLittleChange
        }
        let exposed = max((people.max() ?? 1) - 1, 1)
        return CO2SessionAir.Estimate(
            volumeCubicMeters: volumeCubicMeters,
            airChangesPerHour: fit.airChanges,
            litersPerSecond: fit.litersPerSecond,
            exhalationRate: nobodyInTheseMinutes ? 0 : fit.exhalationRate,
            rootMeanSquarePPM: rootMeanSquare,
            readingsUsed: measured.count,
            fitsTheReadings: fits,
            // Not a number can't be saved in JSON, and would cost the whole sessions file.
            infectionRiskPercent: (fits && !nobodyInTheseMinutes && air.airCleanerRunning != true ? try? infectionRisk(volume: volumeCubicMeters, ventilationTimes: ventilationTimes,
                                                            airChanges: fit.airChanges, hours: end, exposed: exposed) : nil).flatMap { $0.isFinite ? $0 : nil },
            exposedPeople: exposed,
            modelVersion: modelVersion,
            levelsOffAtPPM: levelsOffAt)
    }

    /// Two rows at one instant say one thing: the last one stands. The model can't take two at one time.
    private static func mergedAtOneTime(_ changes: [CO2SessionAir.PeopleChange]) -> [CO2SessionAir.PeopleChange] {
        let sorted = changes.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        return sorted.reduce(into: []) { merged, change in
            if merged.last?.at == change.at { merged[merged.count - 1] = change } else { merged.append(change) }
        }
    }

    /// Where the fall after the last person left is levelling off, when that's well above outdoor air and
    /// the readings really do say so. Nil when there's no such fall to read, or it could reach outdoor air.
    private static func levelOfTheLastFall(kept: [(time: Date, ppm: Double)], origin: Date, occupancyTimes: [Double], people: [Int], ventilationTimes: [Double]) -> Double? {
        guard people.last == 0 else { return nil }
        let lastWithSomeone = people.lastIndex { $0 > 0 }
        let emptyFrom = lastWithSomeone.map { occupancyTimes[$0 + 1] } ?? 0
        // After the last change of air, so one rate holds across the whole of it.
        let lastAirChange = ventilationTimes.dropLast().last ?? 0
        let from = max(emptyFrom, lastAirChange)
        let fall = kept.map { (hours: $0.time.timeIntervalSince(origin) / 3600, ppm: $0.ppm) }.filter { $0.hours >= from }
        guard fall.count >= levelFittedValues * readingsPerFittedValue, swingPPM(fall.map(\.ppm)) >= minimumSwingPPM,
              let firstPPM = fall.first?.ppm, let lastPPM = fall.last?.ppm, firstPPM > lastPPM,
              let free = CO2FallLevel.fitFree(hours: fall.map { $0.hours - from }, ppm: fall.map(\.ppm)) else { return nil }
        let outdoor = Caimira.CO2DataModel.atmosphereConcentration
        guard free.level - outdoor > levelMarginInSensorErrors * sensorErrorPPM(atAverage: free.level) else { return nil }
        let heldAtOutdoor = CO2FallLevel.misfit(hours: fall.map { $0.hours - from }, ppm: fall.map(\.ppm), level: outdoor)
        let gap = gapPPM(held: heldAtOutdoor, best: free.misfit)
        return gap >= max(levelGapFloorPPM, levelGapOverNoise * free.misfit) ? free.level : nil
    }

    /// The minutes the fit uses, each with its time and CO2.
    public static func keptReadings(_ minutes: [CO2SessionMinute]) -> [(time: Date, ppm: Double)] {
        minutes.compactMap { minute in
            guard minute.isKept, let reading = minute.reading, let ppm = reading.co2PPM else { return nil }
            return (reading.time, Double(ppm))
        }
    }

    /// Long enough, with enough readings: what the fit asks first, and what the running page looks at.
    public static func hasEnoughToFit(hours: Double, readings: Int, ventilationTimes: Int) -> Bool {
        hours >= minimumHours && readings >= ventilationTimes * readingsPerFittedValue
    }

    // MARK: The guards, one place for the fit, the form and the running page

    /// Why a finished reading can't give the fresh air, whoever was in the room. Nil when it's worth asking.
    public static func whyNot(minutes: [CO2SessionMinute], volumeCubicMeters: Double?, sensorIntervalSeconds: Int? = nil, clockMovedSeconds: Double? = nil) -> Refusal? {
        clockRefusal(clockMovedSeconds) ?? roomRefusal(volumeCubicMeters) ?? intervalRefusal(minutes: minutes, recorded: sensorIntervalSeconds)
            ?? readingRefusal(keptReadings(minutes))
    }

    /// What the readings alone say, with no change of air marked: the fit has only their start and their end.
    static func readingRefusal(_ kept: [(time: Date, ppm: Double)]) -> Refusal? {
        lengthRefusal(kept, ventilationTimes: 2) ?? swingRefusal(kept.map(\.ppm))
    }

    private static func roomRefusal(_ volumeCubicMeters: Double?) -> Refusal? {
        guard let volumeCubicMeters, volumeCubicMeters > 0 else { return .noRoomSize }
        return nil
    }

    private static func lengthRefusal(_ kept: [(time: Date, ppm: Double)], ventilationTimes: Int) -> Refusal? {
        guard let first = kept.first, let last = kept.last,
              hasEnoughToFit(hours: last.time.timeIntervalSince(first.time) / 3600, readings: kept.count, ventilationTimes: ventilationTimes) else { return .tooFewReadings }
        return nil
    }

    private static func swingRefusal(_ measured: [Double]) -> Refusal? {
        swingPPM(measured) >= minimumSwingPPM ? nil : .tooLittleChange
    }

    /// The fit's times for the air, in hours from the first kept reading: its start, its end, and each
    /// change between them.
    private static func ventilationHours(airChangedAt: [Date], origin: Date, end: Double) -> [Double] {
        let airTimes = airChangedAt.map { $0.timeIntervalSince(origin) / 3600 }.filter { $0 > 0 && $0 < end }
        return Array(Set([0, end] + airTimes)).sorted()
    }

    /// The stretches the fit gives one number each, by the same times. `Estimate` doesn't save them.
    public static func stretches(minutes: [CO2SessionMinute], airChangedAt: [Date]) -> [DateInterval] {
        stretches(kept: keptReadings(minutes), airChangedAt: airChangedAt)
    }

    private static func stretches(kept: [(time: Date, ppm: Double)], airChangedAt: [Date]) -> [DateInterval] {
        guard let origin = kept.first?.time, let last = kept.last?.time, last > origin else { return [] }
        let times = ventilationHours(airChangedAt: airChangedAt, origin: origin, end: last.timeIntervalSince(origin) / 3600)
        return zip(times, times.dropFirst()).map { start, end in
            DateInterval(start: origin.addingTimeInterval(start * 3600), end: origin.addingTimeInterval(end * 3600))
        }
    }

    /// A change of air leaves fewer readings on one side than one number needs.
    public static func hasShortStretch(minutes: [CO2SessionMinute], airChangedAt: [Date]) -> Bool {
        let kept = keptReadings(minutes)
        return hasShortStretch(kept: kept, stretches: stretches(kept: kept, airChangedAt: airChangedAt))
    }

    private static func hasShortStretch(kept: [(time: Date, ppm: Double)], stretches: [DateInterval]) -> Bool {
        stretches.enumerated().contains { index, stretch in
            // The last stretch holds the last reading.
            kept.filter { $0.time >= stretch.start && (index == stretches.count - 1 ? $0.time <= stretch.end : $0.time < stretch.end) }.count < readingsPerFittedValue
        }
    }

    /// Whether the room's size has moved since this number was worked out: a room with nothing placed in it
    /// can be scanned again in place (`ScanRules.canRescanInPlace`). No size now says nothing either way.
    public static func roomSizeChanged(since estimate: CO2SessionAir.Estimate?, volumeCubicMeters: Double?) -> Bool {
        guard let estimate, let volumeCubicMeters else { return false }
        return abs(volumeCubicMeters - estimate.volumeCubicMeters) > roomSizeTolerance * estimate.volumeCubicMeters
    }

    /// Half a percent: a saved number and its scan read back the same, and a new scan never lands this close.
    static let roomSizeTolerance = 0.005

    /// The most people in the room during a stretch, by the fit's reading of the changes.
    public static func mostPeople(in stretch: DateInterval, changes: [CO2SessionAir.PeopleChange]) -> Int {
        let sorted = changes.sorted { $0.at < $1.at }
        let atStart = sorted.last { $0.at <= stretch.start }?.people ?? sorted.first?.people ?? 0
        return sorted.filter { $0.at > stretch.start && $0.at < stretch.end }.map(\.people).reduce(atStart, max)
    }

    /// Where a new row of the form starts: when CO2 moved most, or the middle of the kept minutes when it
    /// barely moved. Always between the first kept reading and the last, where the fit uses it. Nothing
    /// within a few minutes of a row already there, which would only say the same thing again.
    public static func defaultChangeTime(minutes: [CO2SessionMinute], avoiding: [Date] = []) -> Date? {
        let kept = keptReadings(minutes)
        guard kept.count > 2 else {
            guard let first = minutes.first, let last = minutes.last else { return nil }
            return first.start.addingTimeInterval(last.start.addingTimeInterval(60).timeIntervalSince(first.start) / 2)
        }
        let middle = kept[kept.count / 2].time
        let medians = runningMedians(kept.map(\.ppm))
        guard swingPPM(kept.map(\.ppm)) >= minimumSwingPPM else { return middle }
        // The jump across a stretch with no readings is only time passing, and the running median carries
        // it a few readings either side.
        let reach = swingMedianReadings / 2
        let afterGaps = (1..<kept.count).filter { kept[$0].time.timeIntervalSince(kept[$0 - 1].time) > defaultRowNeighbourSeconds }
        let free = (1..<(kept.count - 1)).filter { index in
            !afterGaps.contains { abs($0 - index) <= reach }
                && !avoiding.contains { abs($0.timeIntervalSince(kept[index].time)) <= defaultRowSpacingSeconds }
        }
        let most = free.max { abs(medians[$0] - medians[$0 - 1]) < abs(medians[$1] - medians[$1 - 1]) }
        return most.map { kept[$0].time } ?? middle
    }

    static let defaultRowSpacingSeconds: TimeInterval = 300
    static let defaultRowNeighbourSeconds: TimeInterval = 150

    /// The sensor's stated error at this average reading.
    public static func sensorErrorPPM(atAverage ppm: Double) -> Double {
        sensorErrorFixedPPM + sensorErrorShare * ppm
    }

    /// How far apart two curves sit, from the two root mean square misfits. Noise adds to a misfit in squares,
    /// so this stays about the same with or without noise, and one odd reading doesn't hide it.
    public static func gapPPM(held: Double, best: Double) -> Double {
        max(held * held - best * best, 0).squareRoot()
    }

    /// Highest less lowest of the running median. A window at either end is shorter.
    public static func swingPPM(_ readings: [Double]) -> Double {
        let medians = runningMedians(readings)
        return (medians.max() ?? 0) - (medians.min() ?? 0)
    }

    static func runningMedians(_ readings: [Double]) -> [Double] {
        let reach = swingMedianReadings / 2
        return readings.indices.map { index -> Double in
            let window = readings[max(index - reach, 0)...min(index + reach, readings.count - 1)].sorted()
            let middle = window.count / 2
            return window.count % 2 == 1 ? window[middle] : (window[middle - 1] + window[middle]) / 2
        }
    }

    /// Holds each fitted air change at half and at double, and searches the other fitted values again. Both
    /// ends have to sit further from the best curve than the sensor's stated error, or that air change could
    /// be anything in between and past it.
    static func airChangesArePinnedDown(model: Caimira.CO2DataModel, fit: Caimira.CO2DataModel.Fit) -> Bool {
        let count = Double(model.concentrations.count)
        let best = fit.misfit / count.squareRoot()
        let margin = sensorErrorPPM(atAverage: model.concentrations.reduce(0, +) / count)
        return fit.airChanges.indices.allSatisfy { index in
            [0.5, 2].allSatisfy { factor in
                let held = heldMisfit(model: model, fit: fit, index: index, airChange: fit.airChanges[index] * factor) / count.squareRoot()
                return gapPPM(held: held, best: best) > margin
            }
        }
    }

    /// The best misfit with one air change held: the exhalation and the other air changes stay free.
    private static func heldMisfit(model: Caimira.CO2DataModel, fit: Caimira.CO2DataModel.Fit, index: Int, airChange: Double) -> Double {
        var others = fit.airChanges
        others.remove(at: index)
        func misfit(_ x: [Double]) -> Double {
            // As in the fit: the search must reject a step onto no breath at all.
            if x[0] == 0 { return .nan }
            var airChanges = Array(x[1...])
            airChanges.insert(airChange, at: index)
            let curve = model.predicted(exhalationRate: x[0], airChanges: airChanges)
            return zip(model.concentrations, curve).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
        }
        return Caimira.PowellMinimizer.minimize(misfit, start: [fit.exhalationRate] + others, xtol: 1e-3).value
    }

    /// CAiMIRA's Monte Carlo: one infected person and the others in the room for each visit on the form (one stretch
    /// when `presence` is nil), seated, talking a third of it, no masks, the fitted air, the original virus's
    /// distributions. `presence` (task 97, the owner's
    /// choice "Separate visits"): the hours everyone was in the room, each visit its own (start, end) in hours, in
    /// order and apart, as CAiMIRA's `SpecificInterval` takes them, so the air clears between visits; nil is one
    /// stretch from 0 to `hours`. The air (`ventilationTimes`) must cover them.
    public static func infectionRisk(volume: Double, ventilationTimes: [Double], airChanges: [Double], hours: Double, exposed: Int,
                                     presence: [(Double, Double)]? = nil,
                                     samples: Int = riskSamples, seed: UInt64 = riskSeed) throws -> Double {
        typealias MC = Caimira.MonteCarlo
        guard let seated = MC.activityDistributions["Seated"], let noMask = MC.mask(named: "No mask"),
              let virus = MC.virusDistributions["SARS_CoV_2"],
              let expiration = MC.blendedExpiration(weights: ["Speaking": 1, "Breathing": 2]) else { return .nan }
        let present = Caimira.SpecificInterval(presence ?? [(0.0, hours)])
        let infected = MC.InfectedPopulation(number: .constant(1), presence: present, activity: seated, mask: noMask,
                                             hostImmunity: 0, virus: virus, expiration: expiration)
        let ventilation = Caimira.CustomVentilation(ventilationValue: try Caimira.PiecewiseConstant(transitionTimes: ventilationTimes, values: airChanges))
        let concentration = MC.ConcentrationModel(room: MC.Room(Caimira.Room(volume: Caimira.VectorisedFloat(volume))),
                                                  ventilation: ventilation, infected: infected)
        let people = MC.Population(number: .constant(exposed), presence: present, activity: seated, mask: noMask, hostImmunity: 0)
        var generator = Caimira.SeededGenerator(seed: seed)
        let model = try MC.ExposureModel(concentrationModel: concentration, exposed: people).build(samples, using: &generator)
        return model.individualInfectionProbability().mean
    }
}

/// A fall read on its own terms: level + size x e^(-rate x hours). For one rate the level and the size are a
/// straight line through the readings, so only the rate has to be searched for.
enum CO2FallLevel {
    private static let slowestRate = 0.02
    private static let fastestRate = 120.0
    private static let searchSteps = 240
    private static let refineSteps = 40

    /// The best level and rate, nil when the readings don't vary.
    static func fitFree(hours: [Double], ppm: [Double]) -> (level: Double, misfit: Double)? {
        guard hours.count >= 3 else { return nil }
        func fit(_ rate: Double) -> (level: Double, misfit: Double)? {
            let x = hours.map { exp(-rate * $0) }
            let count = Double(x.count)
            let meanX = x.reduce(0, +) / count
            let meanY = ppm.reduce(0, +) / count
            let spread = x.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
            guard spread > 1e-12 else { return nil }
            let size = zip(x, ppm).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / spread
            let level = meanY - size * meanX
            let squares = zip(x, ppm).reduce(0) { $0 + pow($1.1 - level - size * $1.0, 2) }
            return (level, (squares / count).squareRoot())
        }
        let logLow = log(slowestRate)
        let logHigh = log(fastestRate)
        func rate(_ step: Int) -> Double { exp(logLow + (logHigh - logLow) * Double(step) / Double(searchSteps)) }
        var bestStep: Int?
        var best: (level: Double, misfit: Double)?
        for step in 0...searchSteps {
            guard let tried = fit(rate(step)) else { continue }
            if best == nil || tried.misfit < (best?.misfit ?? .infinity) {
                best = tried
                bestStep = step
            }
        }
        guard let bestStep else { return nil }
        // Closer, between the neighbours of the best step.
        let low = rate(max(bestStep - 1, 0))
        let high = rate(min(bestStep + 1, searchSteps))
        for step in 0...refineSteps {
            guard let tried = fit(low + (high - low) * Double(step) / Double(refineSteps)) else { continue }
            if tried.misfit < (best?.misfit ?? .infinity) { best = tried }
        }
        return best
    }

    /// How well the fall fits with its level held, the size and rate free.
    static func misfit(hours: [Double], ppm: [Double], level: Double) -> Double {
        let count = Double(hours.count)
        func misfit(_ rate: Double) -> Double {
            let x = hours.map { exp(-rate * $0) }
            let across = x.reduce(0) { $0 + $1 * $1 }
            let size = zip(x, ppm).reduce(0) { $0 + $1.0 * ($1.1 - level) } / across
            return (zip(x, ppm).reduce(0) { $0 + pow($1.1 - level - size * $1.0, 2) } / count).squareRoot()
        }
        let logLow = log(slowestRate)
        let logHigh = log(fastestRate)
        var best = Double.infinity
        var bestRate = slowestRate
        for step in 0...searchSteps {
            let rate = exp(logLow + (logHigh - logLow) * Double(step) / Double(searchSteps))
            let tried = misfit(rate)
            if tried < best { best = tried; bestRate = rate }
        }
        let low = bestRate / exp((logHigh - logLow) / Double(searchSteps))
        let high = bestRate * exp((logHigh - logLow) / Double(searchSteps))
        for step in 0...refineSteps { best = min(best, misfit(low + (high - low) * Double(step) / Double(refineSteps))) }
        return best
    }
}
