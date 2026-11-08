import Foundation

/// Task b92: a rough air exchange from CO2 building up after people came into a settled room, for a reading where no
/// fall gives an answer (nobody left the room long enough). With people in a closed room at a steady rate, CO2 rises
/// as C(t) = Css - (Css - C0) e^(-rate t) (the research report's build-up section). The rate comes from the curve's
/// shape alone, with no need to know how much CO2 the people make or what the incoming air holds, but only once the
/// rise has bent clearly toward its level. The research rates the build-up the least stable CO2 method (Batterman
/// 2017; Energy and Buildings 2023), so the answer is always rough, and a fall in an empty room always wins.
///
/// The rise is fitted like the fall: the free-background curve (`FreeBackgroundDecayFit`) on five-minute means, the
/// level Css free between the last mean and the sensor's top, so the fitted excess is negative. First the incoming
/// air's drift, read as the straight line of the settled flat start, comes off every reading: the study's misses
/// before it were nearly all an incoming air that sank or climbed. Every number says where it comes from; none was
/// set from the owner's readings, which are a test set only.
public enum AirExchangeBuildUp {
    /// On only after the synthetic study (`AirExchangeBuildUpStudyTests`) showed, wherever it gives an answer, a
    /// median error within 25 percent and 90 percent of answers within 50 percent (the brief's gate). See the task
    /// b92 report for the table.
    public static let isOn = true
    /// The study's numbers: the gate it must pass to be on.
    static let gateMedianError = 0.25
    static let gateShareWithinHalf = 0.9

    /// Accept only when the rise bent: the fitted rate times the stretch's hours at least 1 (the brief; E741's span
    /// of about one time constant).
    public static let minimumTimeConstants = 1.0
    /// The rate's 95 percent profile range within 50 percent either side of it (the brief's "plus or minus 50 percent").
    public static let largestRangeShare = 0.5
    /// The shortest stretch read: 30 minutes, the shortest the brief's synthetic set holds, six five-minute means.
    public static let shortestStretchMinutes = 30.0
    /// The rise's level is held below the Aranet4's top of range, 9,999 ppm: a level pressed against it means the
    /// rise barely bent.
    public static let highestLevelPPM = 9_999.0

    /// When the stretch starts and ends, and why.
    struct Stretch: Equatable {
        var start: Date
        var end: Date?
        var marked: Bool
        var noise: Double
        /// The settled flat start before it: its first and last reading.
        var flatFrom: Date
        var flatTo: Date
    }

    /// The incoming air's drift, in ppm an hour, read as the straight line of the settled flat start (an empty room
    /// that has settled follows its incoming air, so it climbs or sinks as fast as that air does), with its standard
    /// error, widened for noise that carries from one minute to the next (the fall fit's effective count).
    struct Drift: Equatable {
        var perHour: Double
        var standardError: Double
    }

    /// The rate is also fitted with the drift this many standard errors either side; the range holds all three.
    static let driftDoubtInErrors = 2.0

    static func drift(_ flat: [(time: Date, ppm: Double)]) -> Drift? {
        guard flat.count >= 4, let first = flat.first?.time else { return nil }
        let hours = flat.map { $0.time.timeIntervalSince(first) / 3600 }
        let count = Double(flat.count)
        let meanHours = hours.reduce(0, +) / count
        let meanPPM = flat.map(\.ppm).reduce(0, +) / count
        var spread = 0.0, together = 0.0
        for index in flat.indices {
            spread += (hours[index] - meanHours) * (hours[index] - meanHours)
            together += (hours[index] - meanHours) * (flat[index].ppm - meanPPM)
        }
        guard spread > 0 else { return nil }
        let slope = together / spread
        let residuals = flat.indices.map { flat[$0].ppm - meanPPM - slope * (hours[$0] - meanHours) }
        let squares = residuals.map { $0 * $0 }.reduce(0, +)
        let rho = FreeBackgroundDecayFit.correctedCorrelation(rho: lagOne(residuals), points: flat.count)
        let inflation = (1 + rho) / (1 - rho)
        let variance = squares / max(count - 2, 1) / spread * inflation
        return Drift(perHour: slope, standardError: variance.squareRoot())
    }

    private static func lagOne(_ residuals: [Double]) -> Double {
        var together = 0.0, across = 0.0
        for index in residuals.indices {
            across += residuals[index] * residuals[index]
            if index + 1 < residuals.count { together += residuals[index] * residuals[index + 1] }
        }
        return across > 0 ? together / across : 0
    }

    /// The rough rate from the rise after people came into a settled room, or none with its reason. `arrivals` are
    /// the times the form says people came in (the count went up); `changes` every later people row and every time a
    /// window, door or fan changed: the first after the arrival ends the stretch, as does a sustained fall (people
    /// left) and the end of the readings. With no marked arrival, the start is that of the first sustained rise after
    /// a settled flat stretch. `readings` is the whole log, screened as a whole as the fall's method screens it.
    public static func estimate(readings: [AirExchangeReading], arrivals: [Date], changes: [Date], room: AirExchangeScreening.Room,
                                loggingIntervalSeconds: Double = 60, screened: [AirExchangeSetAside]? = nil) -> AirExchangeResult {
        let setAsides = screened ?? AirExchangeScreening.setAsides(readings, room: room, loggingIntervalSeconds: loggingIntervalSeconds)
        let near = room.monitorNearPeople
        func nothing(_ reason: AirExchangeResult.Reason, stretch: DateInterval? = nil, fit: FreeBackgroundDecayFit? = nil, noise: Double? = nil) -> AirExchangeResult {
            var result = AirExchangeResult.nothing(reason: reason, setAsides: setAsides, monitorNearPeople: near, settleSkipMinutes: 0,
                                                   stretch: stretch, fit: fit, noise: noise)
            result.method = .riseAfterPeopleCame
            return result
        }
        let sorted = readings.sorted { $0.time < $1.time }
        let removed = setAsides.filter { $0.reason == .breathNearMonitor || $0.reason == .monitorOutdoors }
        let kept: [(time: Date, ppm: Double)] = sorted.compactMap { reading in
            guard let ppm = reading.ppm, !removed.contains(where: { $0.covers(reading.time) }) else { return nil }
            return (reading.time, ppm)
        }
        let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
        guard let found = stretch(kept: kept, medians: medians, arrivals: arrivals, changes: changes) else { return nothing(.noSettledRise) }
        let piece = AirExchangeMethod.longestPiece(sorted, from: found.start, until: found.end, setAsides: setAsides)
        guard let first = piece.first, let last = piece.last else { return nothing(.noSettledRise) }
        let span = DateInterval(start: first.time, end: last.time)
        let noise = AirExchangeBins.minuteNoisePPM(piece.map(\.ppm))
        guard span.duration >= shortestStretchMinutes * 60 else { return nothing(.tooShort, stretch: span, noise: noise) }
        let means = AirExchangeBins.means(piece, origin: first.time)
        guard let highest = means.map(\.ppm).max(), let lowest = means.map(\.ppm).min() else {
            return nothing(.noSettledRise, stretch: span, noise: noise)
        }
        guard highest - lowest >= AirExchangeMethod.minimumSwingPPM else { return nothing(.tooLittleChange, stretch: span, noise: noise) }
        // The incoming air's drift, read on the flat start, comes off every reading of the rise: with incoming air at
        // B + d t, C - d t is again C = Css - (Css - C0) e^(-rate t) (the mass balance).
        let flat = kept.filter { $0.time >= found.flatFrom && $0.time <= found.flatTo }
        guard let drift = drift(flat) else { return nothing(.noSettledRise, stretch: span, noise: noise) }
        func fitted(driftPerHour: Double) -> (fit: FreeBackgroundDecayFit, piece: [(time: Date, ppm: Double)])? {
            let level = piece.map { (time: $0.time, ppm: $0.ppm - driftPerHour * $0.time.timeIntervalSince(first.time) / 3600) }
            let levelled = AirExchangeBins.means(level, origin: first.time)
            guard let lastLevelled = levelled.last?.ppm else { return nil }
            let allowance = AirExchangeMethod.boundAllowanceInErrors * noise / Double(AirExchangeBins.minimumReadingsPerBin).squareRoot()
            let lower = min(max(lastLevelled - allowance, AirExchangeMethod.lowestBackgroundPPM), highestLevelPPM)
            return FreeBackgroundDecayFit.fit(hours: levelled.map(\.hours), ppm: levelled.map(\.ppm), backgroundBounds: lower...highestLevelPPM)
                .map { ($0, level) }
        }
        guard let central = fitted(driftPerHour: drift.perHour) else { return nothing(.notARise, stretch: span, noise: noise) }
        let fit = central.fit
        guard fit.startExcessPPM < 0 else { return nothing(.notARise, stretch: span, fit: fit, noise: noise) }
        let meanNoise = AirExchangeMethod.fallMeanNoise(central.piece, fit: fit, firstMeanHours: means.first?.hours ?? 0)
        func withNoise(_ result: AirExchangeResult) -> AirExchangeResult {
            var noted = result
            noted.meanNoisePPM = meanNoise?.meanNoisePPM
            noted.minuteCarry = meanNoise?.carry
            return noted
        }
        // The fall's goodness rule, as it stands (the brief: the same, or stricter).
        let limit: Double = meanNoise.map { AirExchangeMethod.poorFitLimitPPM(meanNoise: $0.meanNoisePPM) } ?? AirExchangeMethod.poorFitLimitPPM(minuteNoise: noise)
        guard fit.rootMeanSquarePPM <= limit, fit.rSquared >= AirExchangeMethod.poorFitRSquared else {
            return withNoise(nothing(.poorFit, stretch: span, fit: fit, noise: noise))
        }
        let covered = fit.ratePerHour * span.duration / 3600
        guard covered >= minimumTimeConstants else { return withNoise(nothing(.riseDidNotBend, stretch: span, fit: fit, noise: noise)) }
        // The range: the fit's own, and the fits with the drift two standard errors either side, all together. An open
        // range, a level on its bound, or a range wider than 50 percent either side: the rise didn't settle it.
        var low = fit.rateRange.lowerBound, high = fit.rateRange.upperBound
        var settled = !fit.rangeIsOpen && !fit.backgroundOnBound
        for side in [-1.0, 1.0] {
            guard let other = fitted(driftPerHour: drift.perHour + side * driftDoubtInErrors * drift.standardError)?.fit, other.startExcessPPM < 0 else {
                settled = false
                continue
            }
            low = min(low, other.rateRange.lowerBound)
            high = max(high, other.rateRange.upperBound)
            if other.rangeIsOpen || other.backgroundOnBound { settled = false }
        }
        guard settled, low >= (1 - largestRangeShare) * fit.ratePerHour, high <= (1 + largestRangeShare) * fit.ratePerHour else {
            return withNoise(nothing(.riseDidNotBend, stretch: span, fit: fit, noise: noise))
        }
        var reasons: [AirExchangeResult.Reason] = [.fromARise]
        if near { reasons.append(.monitorNearPeople) }
        // The level the rise heads for is the incoming air plus the people's breath, and neither is known here, so no
        // incoming air is said.
        var result = AirExchangeResult(quality: .rough, reasons: reasons, ratePerHour: fit.ratePerHour, rateRange: low...high,
                                       backgroundPPM: nil, incomingAir: .unclear, stretch: span, timeConstantsCovered: covered, fit: fit,
                                       minuteNoisePPM: noise, settleSkipMinutes: 0, setAsides: setAsides, monitorNearPeople: near)
        result.method = .riseAfterPeopleCame
        return withNoise(result)
    }

    /// The stretch to read: from the first marked arrival with a settled 20 minutes before it (or, with none marked,
    /// the start of the first sustained rise after a settled flat stretch) to the first of: a later change on the form,
    /// a sustained fall, the end of the readings.
    static func stretch(kept: [(time: Date, ppm: Double)], medians: [Double], arrivals: [Date], changes: [Date]) -> Stretch? {
        guard let firstTime = kept.first?.time else { return nil }
        var start: (index: Int, noise: Double, marked: Bool, at: Date, flatEnd: Int)?
        if !arrivals.isEmpty {
            for arrival in arrivals.sorted() {
                // The last reading at or before the arrival closes the settled stretch.
                guard let index = kept.lastIndex(where: { $0.time <= arrival }),
                      let settled = AirExchangeTurns.settledLevel(endingAt: index, kept: kept, medians: medians) else { continue }
                start = (index, settled.noise, true, arrival, index)
                break
            }
        } else if let rise = AirExchangeTurns.firstRiseAfterASettledStart(kept: kept, medians: medians, from: firstTime, until: changes.min()) {
            start = (rise.index, rise.noise, false, kept[rise.index].time, rise.settledEnd)
        }
        guard let start, let flatStart = AirExchangeTurns.settledStart(endingAt: start.flatEnd, kept: kept, medians: medians) else { return nil }
        let startTime = kept[start.index].time
        var end: Date? = changes.filter { $0 > max(startTime, start.at) }.min()
        let flatNoise = AirExchangeTurns.turnNoise(Array(kept[flatStart...start.flatEnd]))
        if let down = AirExchangeTurns.firstDownturn(from: start.index, kept: kept, medians: medians, noise: flatNoise) {
            let downTime = kept[down].time
            end = min(end ?? downTime, downTime)
        }
        return Stretch(start: startTime, end: end, marked: start.marked, noise: start.noise, flatFrom: kept[flatStart].time, flatTo: kept[start.flatEnd].time)
    }
}
