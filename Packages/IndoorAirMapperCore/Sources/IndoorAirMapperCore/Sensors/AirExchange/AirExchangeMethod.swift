import Foundation

/// What the new fresh air method found for one fall, as a value the rest of the app can use: the exchange rate
/// with its range and quality, the level of the incoming air and whether it looks like outdoor air or house
/// air, and the stretch it came from. Reasons are for the export, the flight recorder and Diagnostics only.
public struct AirExchangeResult: Codable, Equatable, Hashable, Sendable {
    public enum Quality: String, Codable, Sendable, CaseIterable {
        /// A fall of at least one time constant, 200 ppm or more above a settled background, fitting well.
        case good
        /// A rate worth keeping with a wider doubt: shorter, smaller, or the background unsettled.
        case rough
        /// No rate: too little to read, or the curve isn't a fall.
        case none
        /// A file from a later build said something this build doesn't know: not worth losing the file for.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Quality(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public enum Reason: String, Codable, Sendable, CaseIterable {
        // Why there is no rate.
        case noFallReadings
        case tooShort
        case tooLittleChange
        case notAFall
        case poorFit
        case shorterThanHalfATimeConstant
        // Why the rate is rough.
        case shorterThanATimeConstant
        case smallExcess
        case backgroundUnsettled
        case rangeOpen
        /// The 95 percent range runs more than 20 percent either side of the rate.
        case wideRange
        /// The whole-reading fit's breathing sat on an end of the adult range.
        case breathingUnsettled
        /// Someone stayed, and their breath even at the lowest rate people have (0.002 L/s, a child or a sleeper)
        /// would need incoming air below 380 ppm (or below zero): the people count or the breathing doesn't fit the
        /// reading, so no level is said (task b86: it was an adult's rate at home, the re-review's M2).
        case breathingDoesNotFit
        /// More than three times the same day's good long fall: off the headline (the door question decides).
        case shortFastFall
        /// Task b92: the rate came from CO2 rising after people came in (`AirExchangeBuildUp`), which is rough by rule.
        case fromARise
        // Task b92: why the rise after people came in gave no rate. Never the saved answer's reason: when the rise
        // gives none, the fall's reason stays.
        /// No settled flat start before people came in, or no rise after it.
        case noSettledRise
        /// The rise's fit didn't rise.
        case notARise
        /// The rise hadn't bent toward its level: under one time constant, its range open or wider than 50 percent
        /// either side, or its level on a bound.
        case riseDidNotBend
        /// Fix round 1: the flat start sloped, and the tail of an earlier fall explained it better than a drifting
        /// incoming air, so the rise couldn't be read.
        case flatStartUnclear
        // A note that changes nothing by itself.
        /// The monitor sat within a metre of a seat or bed; the stricter breath screen ran.
        case monitorNearPeople
        /// Audit SENS-2: a rise far too big for the people named, held for tens of minutes, was set aside as breath:
        /// more people were likely there. The page asks; nothing is guessed.
        case morePeopleLikely
        /// A file from a later build said something this build doesn't know: not worth losing the file for.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Reason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// Which fit the rate came from.
    public enum Method: String, Codable, Sendable, CaseIterable {
        /// The fall after everyone left, the background free (the main method).
        case fallAfterEveryoneLeft
        /// The whole reading with the people named (Batterman's transient fit). Since fix round 1 never the answer:
        /// it rides along in `wholeReadingFit`, for the export and Diagnostics.
        case wholeReadingWithPeople
        /// Task b92: the rise after people came into a settled room, the level and the start free (`AirExchangeBuildUp`).
        /// Only when no fall gives a rate; always rough.
        case riseAfterPeopleCame
        /// A file from a later build said something this build doesn't know: not worth losing the file for.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Method(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// What the room traded air with, by the fitted background.
    public enum IncomingAir: String, Codable, Sendable, CaseIterable {
        /// Near outdoor levels: mostly outdoor air came in (through windows, supply vents or the whole house).
        case outdoorLike
        /// Well above outdoor air: mostly air from the rest of the house came in.
        case houseAir
        /// No settled background to say.
        case unclear
        /// A file from a later build said something this build doesn't know: not worth losing the file for.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = IncomingAir(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// Why no infection estimate goes with this answer (the owner, 2026-11-06: CAiMIRA's risk takes the incoming
    /// air as free of virus, so the new rate stands in for its rate only when the incoming air is outdoor-like).
    public enum RiskLeftOut: String, Codable, Sendable, CaseIterable {
        case noRate
        /// The room traded air with the rest of the house, which isn't free of what people breathe out.
        case houseAir
        case incomingAirUnclear
        /// CO2 can't see what an air cleaner removes.
        case airCleaner
        case nobodyInTheRoom
        case noRoomSize
        /// A file from a later build said something this build doesn't know: not worth losing the file for.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = RiskLeftOut(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public var quality: Quality
    public var reasons: [Reason]
    /// Air changes an hour with the room's surroundings. Nil with quality none.
    public var ratePerHour: Double?
    public var rateRange: ClosedRange<Double>?
    /// The incoming air's level in ppm. Nil with quality none.
    public var backgroundPPM: Double?
    public var incomingAir: IncomingAir
    /// The readings the fit used, first to last.
    public var stretch: DateInterval?
    /// The rate times the stretch's hours.
    public var timeConstantsCovered: Double?
    /// The fit itself, kept even with quality none, for the export and Diagnostics.
    public var fit: FreeBackgroundDecayFit?
    public var minuteNoisePPM: Double?
    /// The noise of a five-minute mean the poor-fit rule held the fit to, in ppm, from short lags of the minute
    /// readings less the fitted curve (task b86). Nil in results made before it, and where it couldn't be read.
    public var meanNoisePPM: Double?
    /// How much of one minute's noise carried into the next, as the short lags read it (0 to 0.9; task b86).
    public var minuteCarry: Double?
    public var settleSkipMinutes: Double
    /// Everything the screening left out of the whole log, with its reason.
    public var setAsides: [AirExchangeSetAside]
    public var monitorNearPeople: Bool
    public var method: Method = .fallAfterEveryoneLeft
    /// The whole-reading fit with the people named: the result itself for `wholeReadingWithPeople`, else the
    /// cross-check beside the fall's fit. For the export and Diagnostics.
    public var wholeReadingFit: TransientMassBalanceFit?
    /// Where the monitor sat, when it was placed in the scanned room.
    public var placement: MonitorPlacementCheck?
    /// People still in the room during the fall (0: everyone left).
    public var peopleDuringFall: Int = 0
    /// The room's size the answer was worked out with, so a scan since can mark it out of date.
    public var volumeCubicMeters: Double?
    /// With someone still in the room, the incoming air's level at the most and the least breathing people have
    /// (0.0053 to 0.002 L/s each); `backgroundPPM` is at an adult's rate at home. Nil when everyone left.
    public var incomingAirSpanPPM: ClosedRange<Double>?
    /// The chance, in percent, for one other person, from one infected person, by CAiMIRA's Monte Carlo with this
    /// rate (`CO2AirExchange.withRisk`). Nil with `riskLeftOut`.
    public var infectionRiskPercent: Double?
    public var riskLeftOut: RiskLeftOut?
    /// Audit SENS-3: the hours the estimate took the people to be together (`CO2AirExchange.exposureHours`), saved
    /// beside the percent. Nil without an estimate, and in files from before it was saved.
    public var riskHours: Double?

    /// A rate to show: good or rough (an unknown quality from a later build isn't one).
    public var hasRate: Bool { (quality == .good || quality == .rough) && ratePerHour != nil }

    static func nothing(reason: Reason, setAsides: [AirExchangeSetAside], monitorNearPeople: Bool, settleSkipMinutes: Double,
                        stretch: DateInterval? = nil, fit: FreeBackgroundDecayFit? = nil, noise: Double? = nil) -> AirExchangeResult {
        AirExchangeResult(quality: .none, reasons: [reason] + (monitorNearPeople ? [.monitorNearPeople] : []), ratePerHour: nil, rateRange: nil,
                          backgroundPPM: nil, incomingAir: .unclear, stretch: stretch, timeConstantsCovered: nil, fit: fit,
                          minuteNoisePPM: noise, settleSkipMinutes: settleSkipMinutes, setAsides: setAsides, monitorNearPeople: monitorNearPeople)
    }
}

/// The new fresh air method (task b85j, from the research report "Free the Background to Fix the Air Change
/// Fit"): the free-background decay fit on the fall after everyone left, with its own screening and minimum
/// data. Each number says where it comes from; none was set from the owner's rooms.
public enum AirExchangeMethod {
    /// Few and Elwell (2021) drop the first 30 minutes after people leave, so their cloud mixes into the room.
    public static let settleSkipMinutes = 30.0
    /// At least 60 minutes after the skip (the report's minimum data; E741's span of about one time constant).
    public static let minimumFitMinutes = 60.0
    /// Batterman (2017) accepts a fall of 100 ppm; less is within reach of the sensor's error.
    public static let minimumSwingPPM = 100.0
    /// "Good" at 200 ppm or more above the fitted background: Sherman's precision of about 3 x noise / excess.
    public static let goodExcessPPM = 200.0
    /// "Good" only when rate x hours is at least 1 (E741, about one time constant); under a half, no rate (the
    /// report's table: such falls need a background from elsewhere).
    public static let goodTimeConstants = 1.0
    public static let roughTimeConstants = 0.5
    /// The background is kept between 380 ppm (below any outdoor air today) and the fall's smoothed last value.
    public static let lowestBackgroundPPM = 380.0
    /// The smoothed last value is a five-minute mean; its own noise is allowed for, three of its standard errors,
    /// so a fall that has fully levelled off doesn't read as pressing on its bound.
    public static let boundAllowanceInErrors = 3.0
    /// Today's outdoor air, about 420 ppm (the level the Aranet4 calibrates to).
    public static let outdoorPPM = 420.0
    /// A background within twice the sensor's stated error of outdoor air is outdoor-like: the same margin the
    /// app's CAiMIRA check uses for a fall levelling off (docs/CAIMIRA.md).
    public static let outdoorMarginInSensorErrors = 2.0
    /// "Poor fit": error more than about three times the stretch's own noise, or R squared below 0.94 (Batterman
    /// 2017). The error is of five-minute means, so it is held to the means' own noise (fix round 1, the review's
    /// note 10): three times the minute noise let a bend of 30 ppm pass. Since task b86 the means' noise comes from
    /// short lags of the minute readings less the fitted curve (`AirExchangeBins.meanNoise`), so noise that carries
    /// from minute to minute isn't counted as a bad fit; the minute noise over the square root of five stays where
    /// that can't be read, and for the whole-reading cross-check.
    public static let poorFitNoiseMultiple = 3.0

    /// The most a fit's error may be, from the stretch's minute noise (as if independent).
    static func poorFitLimitPPM(minuteNoise: Double) -> Double {
        poorFitLimitPPM(meanNoise: minuteNoise / AirExchangeBins.binMinutes.squareRoot())
    }

    /// The most a fit's error may be, from the noise of a five-minute mean.
    static func poorFitLimitPPM(meanNoise: Double) -> Double {
        poorFitNoiseMultiple * meanNoise
    }

    /// The noise of the fall's five-minute means: the minute readings of `piece` less the fitted curve, read at short
    /// lags. The fit's times start at the first mean, `firstMeanHours` after the piece's first reading.
    static func fallMeanNoise(_ piece: [(time: Date, ppm: Double)], fit: FreeBackgroundDecayFit, firstMeanHours: Double)
        -> (meanNoisePPM: Double, carry: Double)? {
        guard let first = piece.first else { return nil }
        let residuals = piece.map { reading -> (time: Date, ppm: Double) in
            let hours: Double = reading.time.timeIntervalSince(first.time) / 3600 - firstMeanHours
            return (reading.time, reading.ppm - fit.backgroundPPM - fit.startExcessPPM * exp(-fit.ratePerHour * hours))
        }
        return AirExchangeBins.meanNoise(residuals: residuals)
    }
    public static let poorFitRSquared = 0.94
    /// "Good" only when the 95 percent range lies within 20 percent either side of the rate: about a 10 percent
    /// standard error, the statistical error E741 aims for over one time constant (Laussmann and Helm 2011). On
    /// made-up falls a 2.5 hour fall at 0.5 an hour misses by up to 17 percent without it (the validation study).
    public static let goodRangeShare = 0.2
    /// "Short fast fall": more than three times the same day's good long-fall rate (the report; Du et al. 2012).
    public static let shortFastFallMultiple = 3.0

    /// The settle is never shorter than 15 minutes (fix round 1, the review's note 9): the first fit it is read from
    /// includes the cloud that hasn't mixed yet, which makes it faster, and mixing without a fan doesn't speed up
    /// with the air exchange. Half of Few and Elwell's 30 minutes; judgment.
    public static let shortestSettleSkipMinutes = 15.0

    static func rateRangeReason(for rate: Double, range: ClosedRange<Double>, isOpen: Bool) -> AirExchangeResult.Reason? {
        if isOpen { return .rangeOpen }
        let lower = rate * (1 - goodRangeShare)
        let upper = rate * (1 + goodRangeShare)
        return range.lowerBound < lower || range.upperBound > upper ? .wideRange : nil
    }

    /// The rate from the fall after people left at `emptyFrom`, until someone came back at `emptyUntil` (nil: the
    /// end of the readings), with `peopleDuringFall` still in the room (0: everyone left). `readings` is the whole
    /// log, screened as a whole, so a trip outdoors or a plume just before the fall is still seen.
    ///
    /// The settle (nil: worked out) is Few and Elwell's 30 minutes, or half a time constant when the fall is faster
    /// than that, read from a first fit of the whole fall: they set 30 minutes in homes whose time constant is
    /// hours, and a room that changes its air in 20 minutes mixes a cloud away as fast. Half a time constant keeps
    /// 60 percent of the fall to read. Never under 15 minutes. A ruling, not from a paper.
    ///
    /// With people still in the room the fall heads for the incoming air plus their breath, so the incoming air is
    /// the fitted level less N x G / (V x rate) with Persily's G for an adult at home; the rate needs no G.
    public static func estimate(readings: [AirExchangeReading], emptyFrom: Date, emptyUntil: Date?, room: AirExchangeScreening.Room,
                                peopleDuringFall: Int = 0, settleSkipMinutes chosenSkip: Double? = nil,
                                loggingIntervalSeconds: Double = 60, widensForCorrelation: Bool = true,
                                screened: [AirExchangeSetAside]? = nil) -> AirExchangeResult {
        var result = fallEstimate(readings: readings, emptyFrom: emptyFrom, emptyUntil: emptyUntil, room: room, peopleDuringFall: peopleDuringFall,
                                  settleSkipMinutes: chosenSkip, loggingIntervalSeconds: loggingIntervalSeconds,
                                  widensForCorrelation: widensForCorrelation, screened: screened)
        // Audit SENS-2, the owner's choice "Ask about people": no answer because a rise far too big for the people
        // named was set aside as breath. The page asks whether more people were there; nothing is guessed.
        guard !result.hasRate, AirExchangeScreening.morePeopleLikely(readings, room: room, loggingIntervalSeconds: loggingIntervalSeconds,
                                                                     setAsides: result.setAsides) else { return result }
        result.reasons.insert(.morePeopleLikely, at: 0)
        return result
    }

    static func fallEstimate(readings: [AirExchangeReading], emptyFrom: Date, emptyUntil: Date?, room: AirExchangeScreening.Room,
                             peopleDuringFall: Int, settleSkipMinutes chosenSkip: Double?, loggingIntervalSeconds: Double,
                             widensForCorrelation: Bool, screened: [AirExchangeSetAside]?) -> AirExchangeResult {
        // `screened`: the set-asides of these same readings and room, worked out once by a caller that reads several
        // falls of one log (b87 fix round 1, S2: the running look). The same as screening here.
        let setAsides = screened ?? AirExchangeScreening.setAsides(readings, room: room, loggingIntervalSeconds: loggingIntervalSeconds)
        let near = room.monitorNearPeople
        let sorted = readings.sorted { $0.time < $1.time }
        let skip: Double = chosenSkip ?? settleSkip(sorted, from: emptyFrom, until: emptyUntil, setAsides: setAsides)
        let piece = longestPiece(sorted, from: emptyFrom.addingTimeInterval(skip * 60), until: emptyUntil, setAsides: setAsides)
        guard let first = piece.first, let last = piece.last else {
            return .nothing(reason: .noFallReadings, setAsides: setAsides, monitorNearPeople: near, settleSkipMinutes: skip)
        }
        let stretch = DateInterval(start: first.time, end: last.time)
        let noise = AirExchangeBins.minuteNoisePPM(piece.map(\.ppm))
        func nothing(_ reason: AirExchangeResult.Reason, fit: FreeBackgroundDecayFit? = nil) -> AirExchangeResult {
            .nothing(reason: reason, setAsides: setAsides, monitorNearPeople: near, settleSkipMinutes: skip, stretch: stretch, fit: fit, noise: noise)
        }
        guard stretch.duration >= minimumFitMinutes * 60 else { return nothing(.tooShort) }
        let means = AirExchangeBins.means(piece, origin: first.time)
        guard let highest = means.map(\.ppm).max(), let lowest = means.map(\.ppm).min() else { return nothing(.noFallReadings) }
        guard highest - lowest >= minimumSwingPPM else { return nothing(.tooLittleChange) }
        guard let fit = fallFit(means, noise: noise, widensForCorrelation: widensForCorrelation) else { return nothing(.notAFall) }
        guard fit.startExcessPPM > 0 else { return nothing(.notAFall, fit: fit) }
        let meanNoise = fallMeanNoise(piece, fit: fit, firstMeanHours: means.first?.hours ?? 0)
        func withNoise(_ result: AirExchangeResult) -> AirExchangeResult {
            var noted = result
            noted.meanNoisePPM = meanNoise?.meanNoisePPM
            noted.minuteCarry = meanNoise?.carry
            return noted
        }
        let limit: Double = meanNoise.map { poorFitLimitPPM(meanNoise: $0.meanNoisePPM) } ?? poorFitLimitPPM(minuteNoise: noise)
        guard fit.rootMeanSquarePPM <= limit, fit.rSquared >= poorFitRSquared else { return withNoise(nothing(.poorFit, fit: fit)) }
        let covered = fit.ratePerHour * stretch.duration / 3600
        guard covered >= roughTimeConstants else { return withNoise(nothing(.shorterThanHalfATimeConstant, fit: fit)) }

        var reasons: [AirExchangeResult.Reason] = []
        if covered < goodTimeConstants { reasons.append(.shorterThanATimeConstant) }
        if fit.startExcessPPM < goodExcessPPM { reasons.append(.smallExcess) }
        if fit.backgroundOnBound { reasons.append(.backgroundUnsettled) }
        if let reason = rateRangeReason(for: fit.ratePerHour, range: fit.rateRange, isOpen: fit.rangeIsOpen) {
            reasons.append(reason)
        }
        let quality: AirExchangeResult.Quality = reasons.isEmpty ? .good : .rough
        if near { reasons.append(.monitorNearPeople) }
        // The incoming air: the fitted level, less the breath of whoever stayed. A level under 380 ppm (the fit's own
        // floor, below any outdoor air) means the people or the breathing don't fit the reading: no level, rough.
        // The breathing isn't known, so the level is worked out at both ends of what people breathe (a child or a
        // sleeper, 0.002 L/s, to a man at light activity, 0.0053): outdoor-like only when the whole span is, house air
        // only when the whole span is above outdoor air, unclear when it straddles (fix round 2, the re-review's N2).
        var incoming: Double? = fit.backgroundPPM
        var span: ClosedRange<Double>?
        var finalQuality = quality
        var kind: AirExchangeResult.IncomingAir = incomingAir(backgroundPPM: fit.backgroundPPM, onBound: fit.backgroundOnBound)
        if peopleDuringFall > 0 {
            if let volume = room.volumeCubicMeters, volume > 0 {
                func level(breathing: Double) -> Double {
                    fit.backgroundPPM - Double(peopleDuringFall) * breathing * 3.6e6 / (volume * fit.ratePerHour)
                }
                let central: Double = level(breathing: PersilyGeneration.adultAtHome)
                let low: Double = level(breathing: PersilyGeneration.manLightActivity)
                let high: Double = level(breathing: PersilyGeneration.lowestPerson)
                span = low...high
                incoming = central
                // Breathing doesn't fit only when even the lowest breathing would need incoming air under 380 ppm (task
                // b86, the re-review's M2); a central level under it with a plausible lowest one is unclear below.
                if high < lowestBackgroundPPM {
                    incoming = nil
                    finalQuality = .rough
                    kind = .unclear
                    reasons.insert(.breathingDoesNotFit, at: reasons.firstIndex(of: .monitorNearPeople) ?? reasons.count)
                } else if fit.backgroundOnBound {
                    kind = .unclear
                    if central < lowestBackgroundPPM { incoming = nil }
                } else {
                    let lowKind = incomingAir(backgroundPPM: low, onBound: false)
                    let highKind = incomingAir(backgroundPPM: high, onBound: false)
                    if low >= lowestBackgroundPPM && highKind == .outdoorLike {
                        kind = .outdoorLike
                    } else if lowKind == .houseAir {
                        kind = .houseAir
                    } else {
                        kind = .unclear
                        incoming = nil
                    }
                }
            } else {
                incoming = nil
                kind = .unclear
            }
        }
        var result = AirExchangeResult(quality: finalQuality, reasons: reasons, ratePerHour: fit.ratePerHour, rateRange: fit.rateRange,
                                       backgroundPPM: incoming, incomingAir: kind,
                                       stretch: stretch, timeConstantsCovered: covered, fit: fit, minuteNoisePPM: noise, settleSkipMinutes: skip,
                                       setAsides: setAsides, monitorNearPeople: near)
        result.peopleDuringFall = peopleDuringFall
        result.incomingAirSpanPPM = span
        return withNoise(result)
    }

    /// The fall's fit on five-minute means, the background between 380 ppm and the last mean (with its allowance).
    static func fallFit(_ means: [(hours: Double, ppm: Double)], noise: Double, widensForCorrelation: Bool = true) -> FreeBackgroundDecayFit? {
        guard let lastMean = means.last?.ppm else { return nil }
        let upper = max(lastMean + boundAllowanceInErrors * noise / Double(AirExchangeBins.minimumReadingsPerBin).squareRoot(), lowestBackgroundPPM)
        return FreeBackgroundDecayFit.fit(hours: means.map(\.hours), ppm: means.map(\.ppm), backgroundBounds: lowestBackgroundPPM...upper,
                                          widensForCorrelation: widensForCorrelation)
    }

    /// The settle for this fall: 30 minutes, or half the time constant of a first fit over the whole fall when
    /// that is shorter (and the first fit is a clean fall), never under 15 minutes.
    static func settleSkip(_ sorted: [AirExchangeReading], from: Date, until: Date?, setAsides: [AirExchangeSetAside]) -> Double {
        let whole = longestPiece(sorted, from: from, until: until, setAsides: setAsides)
        guard let first = whole.first else { return settleSkipMinutes }
        let noise = AirExchangeBins.minuteNoisePPM(whole.map(\.ppm))
        guard let fit = fallFit(AirExchangeBins.means(whole, origin: first.time), noise: noise), fit.startExcessPPM > 0, !fit.rangeIsOpen,
              fit.rSquared >= poorFitRSquared, fit.ratePerHour > 0 else { return settleSkipMinutes }
        let halfTimeConstant: Double = 0.5 * 60 / fit.ratePerHour
        return min(settleSkipMinutes, max(shortestSettleSkipMinutes, halfTimeConstant))
    }

    /// The rate from the whole reading with the people named, for a reading with no empty fall to read (someone
    /// stayed, or people came and went): Batterman's transient fit, the breathing within the adult range, on the
    /// longest unbroken piece of the screened readings, with the same quality rules as the fall's fit.
    public static func estimateWithPeople(readings: [AirExchangeReading], occupancy: [(from: Date, people: Int)], room: AirExchangeScreening.Room,
                                          loggingIntervalSeconds: Double = 60) -> AirExchangeResult {
        let setAsides = AirExchangeScreening.setAsides(readings, room: room, loggingIntervalSeconds: loggingIntervalSeconds)
        let near = room.monitorNearPeople
        func nothing(_ reason: AirExchangeResult.Reason, stretch: DateInterval? = nil, fit: TransientMassBalanceFit? = nil, noise: Double? = nil) -> AirExchangeResult {
            var result = AirExchangeResult.nothing(reason: reason, setAsides: setAsides, monitorNearPeople: near, settleSkipMinutes: 0, stretch: stretch, noise: noise)
            result.method = .wholeReadingWithPeople
            result.wholeReadingFit = fit
            return result
        }
        guard let volume = room.volumeCubicMeters, volume > 0 else { return nothing(.noFallReadings) }
        let piece = longestPiece(readings.sorted { $0.time < $1.time }, from: .distantPast, until: nil, setAsides: setAsides)
        guard let first = piece.first, let last = piece.last else { return nothing(.noFallReadings) }
        let stretch = DateInterval(start: first.time, end: last.time)
        let noise = AirExchangeBins.minuteNoisePPM(piece.map(\.ppm))
        guard stretch.duration >= minimumFitMinutes * 60 else { return nothing(.tooShort, stretch: stretch, noise: noise) }
        let means = AirExchangeBins.means(piece, origin: first.time)
        guard let highest = means.map(\.ppm).max(), let lowest = means.map(\.ppm).min(), highest - lowest >= minimumSwingPPM else {
            return nothing(.tooLittleChange, stretch: stretch, noise: noise)
        }
        let used = piece.map { AirExchangeReading(time: $0.time, ppm: $0.ppm, temperatureCelsius: nil) }
        guard let fit = TransientMassBalanceFit.fit(readings: used, occupancy: occupancy, volumeCubicMeters: volume) else {
            return nothing(.notAFall, stretch: stretch, noise: noise)
        }
        guard fit.rootMeanSquarePPM <= poorFitLimitPPM(minuteNoise: noise), fit.rSquared >= poorFitRSquared else {
            return nothing(.poorFit, stretch: stretch, fit: fit, noise: noise)
        }
        let covered: Double = fit.ratePerHour * stretch.duration / 3600
        guard covered >= roughTimeConstants else { return nothing(.shorterThanHalfATimeConstant, stretch: stretch, fit: fit, noise: noise) }
        var reasons: [AirExchangeResult.Reason] = []
        if covered < goodTimeConstants { reasons.append(.shorterThanATimeConstant) }
        if fit.backgroundOnBound { reasons.append(.backgroundUnsettled) }
        if fit.breathingOnBound { reasons.append(.breathingUnsettled) }
        if let reason = rateRangeReason(for: fit.ratePerHour, range: fit.rateRange, isOpen: fit.rangeIsOpen) {
            reasons.append(reason)
        }
        let quality: AirExchangeResult.Quality = reasons.isEmpty ? .good : .rough
        if near { reasons.append(.monitorNearPeople) }
        var result = AirExchangeResult(quality: quality, reasons: reasons, ratePerHour: fit.ratePerHour, rateRange: fit.rateRange,
                                       backgroundPPM: fit.backgroundPPM, incomingAir: incomingAir(backgroundPPM: fit.backgroundPPM, onBound: fit.backgroundOnBound),
                                       stretch: stretch, timeConstantsCovered: covered, fit: nil, minuteNoisePPM: noise, settleSkipMinutes: 0,
                                       setAsides: setAsides, monitorNearPeople: near)
        result.method = .wholeReadingWithPeople
        result.wholeReadingFit = fit
        return result
    }

    /// The kept readings from `from` until `until`, without the breath and outdoor stretches, split where a
    /// window-ending set-aside lies between two readings; the longest piece.
    static func longestPiece(_ readings: [AirExchangeReading], from: Date, until: Date?, setAsides: [AirExchangeSetAside]) -> [(time: Date, ppm: Double)] {
        let breaks = setAsides.filter(\.endsAFitWindow)
        let removed = setAsides.filter { $0.reason == .breathNearMonitor || $0.reason == .monitorOutdoors }
        var pieces: [[(time: Date, ppm: Double)]] = []
        for reading in readings {
            guard let ppm = reading.ppm, reading.time >= from, until.map({ reading.time < $0 }) ?? true,
                  !removed.contains(where: { $0.covers(reading.time) }) else { continue }
            if let last = pieces.last?.last, !breaks.contains(where: { $0.start < reading.time && $0.end > last.time }) {
                pieces[pieces.count - 1].append((reading.time, ppm))
            } else {
                pieces.append([(reading.time, ppm)])
            }
        }
        func span(_ piece: [(time: Date, ppm: Double)]) -> TimeInterval {
            guard let first = piece.first, let last = piece.last else { return 0 }
            return last.time.timeIntervalSince(first.time)
        }
        return pieces.max { span($0) < span($1) } ?? []
    }

    /// Outdoor-like when the background is within twice the sensor's stated error of outdoor air, house air
    /// above that, unclear when the background sat on a bound.
    public static func incomingAir(backgroundPPM: Double, onBound: Bool) -> AirExchangeResult.IncomingAir {
        guard !onBound else { return .unclear }
        let margin = outdoorMarginInSensorErrors * CO2AirRules.sensorErrorPPM(atAverage: backgroundPPM)
        return backgroundPPM - outdoorPPM <= margin ? .outdoorLike : .houseAir
    }

    /// Marks each result whose rate is more than three times the same day's good long fall (the good one with
    /// the longest stretch): such a fall may be a plume clearing or an open interior door, so it comes off the
    /// headline and drops to rough.
    public static func markingShortFastFalls(_ results: [AirExchangeResult], calendar: Calendar) -> [AirExchangeResult] {
        var reference: [Date: (index: Int, duration: TimeInterval)] = [:]
        for (index, result) in results.enumerated() where result.quality == .good && result.ratePerHour != nil {
            guard let stretch = result.stretch else { continue }
            let day = calendar.startOfDay(for: stretch.start)
            if (reference[day]?.duration ?? -1) < stretch.duration { reference[day] = (index, stretch.duration) }
        }
        return results.enumerated().map { index, result in
            guard let stretch = result.stretch, let rate = result.ratePerHour, result.quality != .none,
                  let longest = reference[calendar.startOfDay(for: stretch.start)], longest.index != index,
                  let longRate = results[longest.index].ratePerHour, rate > shortFastFallMultiple * longRate else { return result }
            var marked = result
            marked.quality = .rough
            marked.reasons.insert(.shortFastFall, at: marked.reasons.firstIndex(of: .monitorNearPeople) ?? marked.reasons.count)
            return marked
        }
    }
}
