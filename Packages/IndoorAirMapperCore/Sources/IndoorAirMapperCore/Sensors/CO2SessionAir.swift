import Foundation

/// What the person says about a finished reading, and what the CO2 fit and the risk model make of it.
public struct CO2SessionAir: Codable, Equatable, Hashable, Sendable {
    /// From this time on, this many people were in the room. The first is the session's start.
    public struct PeopleChange: Codable, Equatable, Hashable, Sendable {
        public var at: Date
        public var people: Int

        public init(at: Date, people: Int) {
            self.at = at
            self.people = people
        }
    }

    public struct Estimate: Codable, Equatable, Hashable, Sendable {
        public var volumeCubicMeters: Double
        /// One per stretch between the times the air changed.
        public var airChangesPerHour: [Double]
        public var litersPerSecond: [Double]
        /// m3 per hour per person.
        public var exhalationRate: Double
        /// How far the fitted curve sits from the readings, in ppm.
        public var rootMeanSquarePPM: Double
        public var readingsUsed: Int
        public var fitsTheReadings: Bool
        /// The chance, in percent, for one other person, from one infected person.
        public var infectionRiskPercent: Double?
        public var exposedPeople: Int
        public var modelVersion: String
    }

    /// What the app asked afterwards about a fall of the CO2, and what the person said. The time the app
    /// suggested stays here whatever happens to the row it made, so a suggested time can be told from a typed one.
    public struct FallQuestion: Codable, Equatable, Hashable, Sendable {
        public enum Answer: String, Codable, Sendable {
            case everyoneLeft, airChanged, neither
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
    /// An air cleaner ran during the reading. CO2 can't see what it removes, so the fresh air leaves
    /// that out and no infection estimate is made. Nil in a file from before the question.
    public var airCleanerRunning: Bool?
    public var estimate: Estimate?
    /// Nil until the person answered, and in a file from before the question.
    public var fallQuestion: FallQuestion?

    public init(peopleChanges: [PeopleChange], airChangedAt: [Date] = [], airCleanerRunning: Bool? = nil, estimate: Estimate? = nil, fallQuestion: FallQuestion? = nil) {
        self.peopleChanges = peopleChanges
        self.airChangedAt = airChangedAt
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

    public enum Refusal: Error, Equatable {
        case noRoomSize, tooFewReadings, noPeople, tooLittleChange
    }

    /// The CO2 fit over the kept minutes, starting from the first kept reading.
    public static func estimate(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir,
                                volumeCubicMeters: Double?) throws -> CO2SessionAir.Estimate {
        if let refusal = roomRefusal(volumeCubicMeters) { throw refusal }
        guard let volumeCubicMeters else { throw Refusal.noRoomSize }
        let kept = keptReadings(minutes)
        guard let first = kept.first, let last = kept.last else { throw Refusal.tooFewReadings }
        let origin = first.time
        func hours(_ date: Date) -> Double { date.timeIntervalSince(origin) / 3600 }
        let end = hours(last.time)
        let ventilationTimes = ventilationHours(airChangedAt: air.airChangedAt, origin: origin, end: end)
        if let refusal = lengthRefusal(kept, ventilationTimes: ventilationTimes.count) { throw refusal }

        let changes = air.peopleChanges.sorted { $0.at < $1.at }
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
        let fits = (nobodyInTheseMinutes || plausibleExhalation.contains(fit.exhalationRate))
            && rootMeanSquare <= max(misfitAllowancePPM, rise * misfitShareOfTheRise)
        // A fit that doesn't match has no number to doubt, and its own words for the person.
        if fits, !airChangesArePinnedDown(model: model, fit: fit) { throw Refusal.tooLittleChange }
        let exposed = max((people.max() ?? 1) - 1, 1)
        return CO2SessionAir.Estimate(
            volumeCubicMeters: volumeCubicMeters,
            airChangesPerHour: fit.airChanges,
            litersPerSecond: fit.litersPerSecond,
            exhalationRate: fit.exhalationRate,
            rootMeanSquarePPM: rootMeanSquare,
            readingsUsed: measured.count,
            fitsTheReadings: fits,
            // Not a number can't be saved in JSON, and would cost the whole sessions file.
            infectionRiskPercent: (fits && !nobodyInTheseMinutes && air.airCleanerRunning != true ? try? infectionRisk(volume: volumeCubicMeters, ventilationTimes: ventilationTimes,
                                                            airChanges: fit.airChanges, hours: end, exposed: exposed) : nil).flatMap { $0.isFinite ? $0 : nil },
            exposedPeople: exposed,
            modelVersion: modelVersion)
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
    public static func whyNot(minutes: [CO2SessionMinute], volumeCubicMeters: Double?) -> Refusal? {
        roomRefusal(volumeCubicMeters) ?? readingRefusal(keptReadings(minutes))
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
        let kept = keptReadings(minutes)
        guard let origin = kept.first?.time, let last = kept.last?.time, last > origin else { return [] }
        let times = ventilationHours(airChangedAt: airChangedAt, origin: origin, end: last.timeIntervalSince(origin) / 3600)
        return zip(times, times.dropFirst()).map { start, end in
            DateInterval(start: origin.addingTimeInterval(start * 3600), end: origin.addingTimeInterval(end * 3600))
        }
    }

    /// A change of air leaves fewer readings on one side than one number needs.
    public static func hasShortStretch(minutes: [CO2SessionMinute], airChangedAt: [Date]) -> Bool {
        let kept = keptReadings(minutes)
        return stretches(minutes: minutes, airChangedAt: airChangedAt).contains { stretch in
            kept.filter { $0.time >= stretch.start && $0.time < stretch.end }.count < readingsPerFittedValue
        }
    }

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

    /// CAiMIRA's Monte Carlo: one infected person and the others in the room for the whole time, seated,
    /// talking a third of it, no masks, the fitted air, the original virus's distributions.
    public static func infectionRisk(volume: Double, ventilationTimes: [Double], airChanges: [Double], hours: Double, exposed: Int,
                                     samples: Int = riskSamples, seed: UInt64 = riskSeed) throws -> Double {
        typealias MC = Caimira.MonteCarlo
        guard let seated = MC.activityDistributions["Seated"], let noMask = MC.mask(named: "No mask"),
              let virus = MC.virusDistributions["SARS_CoV_2"],
              let expiration = MC.blendedExpiration(weights: ["Speaking": 1, "Breathing": 2]) else { return .nan }
        let present = Caimira.SpecificInterval([(0.0, hours)])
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
