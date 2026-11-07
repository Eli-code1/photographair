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
        /// More than three times the same day's good long fall: off the headline (the door question decides).
        case shortFastFall
        // A note that changes nothing by itself.
        /// The monitor sat within a metre of a seat or bed; the stricter breath screen ran.
        case monitorNearPeople
    }

    /// What the room traded air with, by the fitted background.
    public enum IncomingAir: String, Codable, Sendable, CaseIterable {
        /// Near outdoor levels: mostly outdoor air came in (through windows, supply vents or the whole house).
        case outdoorLike
        /// Well above outdoor air: mostly air from the rest of the house came in.
        case houseAir
        /// No settled background to say.
        case unclear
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
    public var settleSkipMinutes: Double
    /// Everything the screening left out of the whole log, with its reason.
    public var setAsides: [AirExchangeSetAside]
    public var monitorNearPeople: Bool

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
    /// "Poor fit": error more than about three times the stretch's own minute-to-minute noise, or R squared
    /// below 0.94 (Batterman 2017).
    public static let poorFitNoiseMultiple = 3.0
    public static let poorFitRSquared = 0.94
    /// "Good" only when the 95 percent range lies within 20 percent either side of the rate: about a 10 percent
    /// standard error, the statistical error E741 aims for over one time constant (Laussmann and Helm 2011). On
    /// made-up falls a 2.5 hour fall at 0.5 an hour misses by up to 17 percent without it (the validation study).
    public static let goodRangeShare = 0.2
    /// "Short fast fall": more than three times the same day's good long-fall rate (the report; Du et al. 2012).
    public static let shortFastFallMultiple = 3.0

    /// The rate from the fall after everyone left at `emptyFrom`, until someone came back at `emptyUntil` (nil:
    /// the end of the readings). `readings` is the whole log, screened as a whole, so a trip outdoors or a
    /// plume just before the fall is still seen.
    public static func estimate(readings: [AirExchangeReading], emptyFrom: Date, emptyUntil: Date?, room: AirExchangeScreening.Room,
                                settleSkipMinutes skip: Double = settleSkipMinutes, loggingIntervalSeconds: Double = 60) -> AirExchangeResult {
        let setAsides = AirExchangeScreening.setAsides(readings, room: room, loggingIntervalSeconds: loggingIntervalSeconds)
        let near = room.monitorNearPeople
        let fitFrom = emptyFrom.addingTimeInterval(skip * 60)
        let breaks = setAsides.filter(\.endsAFitWindow)
        let removed = setAsides.filter { $0.reason == .breathNearMonitor || $0.reason == .monitorOutdoors }
        let kept = readings.sorted { $0.time < $1.time }.compactMap { reading -> (time: Date, ppm: Double)? in
            guard let ppm = reading.ppm, reading.time >= fitFrom, emptyUntil.map({ reading.time < $0 }) ?? true,
                  !removed.contains(where: { $0.covers(reading.time) }) else { return nil }
            return (reading.time, ppm)
        }
        // Pieces between window-ending set-asides; the longest is fitted.
        var pieces: [[(time: Date, ppm: Double)]] = []
        for reading in kept {
            if let last = pieces.last?.last, !breaks.contains(where: { $0.start < reading.time && $0.end > last.time }) {
                pieces[pieces.count - 1].append(reading)
            } else {
                pieces.append([reading])
            }
        }
        func span(_ piece: [(time: Date, ppm: Double)]) -> TimeInterval {
            guard let first = piece.first, let last = piece.last else { return 0 }
            return last.time.timeIntervalSince(first.time)
        }
        guard let piece = pieces.max(by: { span($0) < span($1) }), let first = piece.first, let last = piece.last else {
            return .nothing(reason: .noFallReadings, setAsides: setAsides, monitorNearPeople: near, settleSkipMinutes: skip)
        }
        let stretch = DateInterval(start: first.time, end: last.time)
        let noise = AirExchangeBins.minuteNoisePPM(piece.map(\.ppm))
        func nothing(_ reason: AirExchangeResult.Reason, fit: FreeBackgroundDecayFit? = nil) -> AirExchangeResult {
            .nothing(reason: reason, setAsides: setAsides, monitorNearPeople: near, settleSkipMinutes: skip, stretch: stretch, fit: fit, noise: noise)
        }
        guard stretch.duration >= minimumFitMinutes * 60 else { return nothing(.tooShort) }
        let means = AirExchangeBins.means(piece, origin: first.time)
        guard let highest = means.map(\.ppm).max(), let lowest = means.map(\.ppm).min(), let lastMean = means.last?.ppm else {
            return nothing(.noFallReadings)
        }
        guard highest - lowest >= minimumSwingPPM else { return nothing(.tooLittleChange) }
        let upper = max(lastMean + boundAllowanceInErrors * noise / Double(AirExchangeBins.minimumReadingsPerBin).squareRoot(), lowestBackgroundPPM)
        guard let fit = FreeBackgroundDecayFit.fit(hours: means.map(\.hours), ppm: means.map(\.ppm), backgroundBounds: lowestBackgroundPPM...upper) else {
            return nothing(.notAFall)
        }
        guard fit.startExcessPPM > 0 else { return nothing(.notAFall, fit: fit) }
        guard fit.rootMeanSquarePPM <= poorFitNoiseMultiple * noise, fit.rSquared >= poorFitRSquared else { return nothing(.poorFit, fit: fit) }
        let covered = fit.ratePerHour * stretch.duration / 3600
        guard covered >= roughTimeConstants else { return nothing(.shorterThanHalfATimeConstant, fit: fit) }

        var reasons: [AirExchangeResult.Reason] = []
        if covered < goodTimeConstants { reasons.append(.shorterThanATimeConstant) }
        if fit.startExcessPPM < goodExcessPPM { reasons.append(.smallExcess) }
        if fit.backgroundOnBound { reasons.append(.backgroundUnsettled) }
        if fit.rangeIsOpen { reasons.append(.rangeOpen) }
        let halfWidth: Double = (fit.rateRange.upperBound - fit.rateRange.lowerBound) / 2
        if !fit.rangeIsOpen && halfWidth > goodRangeShare * fit.ratePerHour { reasons.append(.wideRange) }
        let quality: AirExchangeResult.Quality = reasons.isEmpty ? .good : .rough
        if near { reasons.append(.monitorNearPeople) }
        return AirExchangeResult(quality: quality, reasons: reasons, ratePerHour: fit.ratePerHour, rateRange: fit.rateRange,
                                 backgroundPPM: fit.backgroundPPM, incomingAir: incomingAir(backgroundPPM: fit.backgroundPPM, onBound: fit.backgroundOnBound),
                                 stretch: stretch, timeConstantsCovered: covered, fit: fit, minuteNoisePPM: noise, settleSkipMinutes: skip,
                                 setAsides: setAsides, monitorNearPeople: near)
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
