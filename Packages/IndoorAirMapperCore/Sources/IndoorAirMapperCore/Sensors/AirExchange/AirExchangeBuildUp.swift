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
    /// median error within 25 percent and 90 percent of answers within 50 percent (the brief's gate), in every bin of
    /// two fresh seed sets. Off since task b92's fix round 1 (one set failed the slowest bin, 7 of 8 within 50 percent).
    /// On since task b97: the fresh gate on build-2 7c1204a1 (after task b93) passed every bin on seeds 500,000 and
    /// 600,000, run once with no rule changed after. On means the rise is read on Work Out and offered on the reading's
    /// page; it is the answer only when the person uses it (`CO2SessionAir.usingRoughAnswer`).
    public static let isOn = true
    /// The study's numbers: the gate it must pass to be on.
    static let gateMedianError = 0.25
    static let gateShareWithinHalf = 0.9

    /// Accept only when the rise bent: the rate times the stretch's hours at least 1 (the brief; E741's span of about
    /// one time constant). Since fix round 1 (the review's I1) the slowest rate of the range must pass it, so a rise
    /// counts as bent only if it is bent even at its slowest plausible rate.
    public static let minimumTimeConstants = 1.0
    /// The rate's 95 percent profile range within 50 percent either side of it (the brief's "plus or minus 50 percent").
    public static let largestRangeShare = 0.5
    /// The shortest stretch read: 30 minutes, the shortest the brief's synthetic set holds, six five-minute means.
    public static let shortestStretchMinutes = 30.0
    /// Fix round 1 (the review's I1): an unmarked rise needs an hour. Its start is found, not told, and its end is often
    /// the rounded top where it turns into the fall as people leave, which on a short rise reads as a bend; every miss
    /// over 50 percent in the reviewer's fresh seeds was unmarked and under an hour (judgment).
    public static let shortestUnmarkedStretchMinutes = 60.0
    /// Fix round 1 (M1): the flat start the drift is read from ends this long before the rise starts, so the rise's
    /// first minutes never tilt it (judgment: the dating of an unmarked start is good to a few minutes).
    public static let flatEndGapMinutes = 5.0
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

    /// Fix round 1 (the review's I3): a flat start can be the tail of an earlier fall instead of a drifting incoming
    /// air. Such a tail falls at the room's own rate, the rise's, so the two are compared on equal terms: a straight
    /// line (level and slope) against the tail B + E e^(-rate t) at the rise's rate (level and size), each by least
    /// squares. The straight line explains it at least as well unless the tail's misses are smaller by more than noise
    /// allows: by more than the 95 percent point of chi-square with one degree of freedom (3.84) times the misses'
    /// variance, widened for noise that carries from minute to minute. Over an hour a tail at 1 an hour is nearly a
    /// straight line too, so without the allowance noise alone decided half the time.
    static let tailBeatsLineChiSquare = 3.84

    static func lineExplainsAtLeastAsWellAsATail(_ flat: [(time: Date, ppm: Double)], ratePerHour: Double) -> Bool {
        guard flat.count >= 4, let first = flat.first?.time else { return true }
        let hours = flat.map { $0.time.timeIntervalSince(first) / 3600 }
        func misses(_ x: [Double]) -> Double {
            fitted(x).map { $0 * $0 }.reduce(0, +)
        }
        func fitted(_ x: [Double]) -> [Double] {
            let count = Double(x.count)
            let meanX = x.reduce(0, +) / count
            let meanY = flat.map(\.ppm).reduce(0, +) / count
            var spread = 0.0, together = 0.0
            for index in x.indices {
                spread += (x[index] - meanX) * (x[index] - meanX)
                together += (x[index] - meanX) * (flat[index].ppm - meanY)
            }
            let slope = spread > 0 ? together / spread : 0
            return x.indices.map { index in flat[index].ppm - meanY - slope * (x[index] - meanX) }
        }
        let tail = hours.map { exp(-ratePerHour * $0) }
        let tailMisses = fitted(tail)
        let rho = FreeBackgroundDecayFit.correctedCorrelation(rho: lagOne(tailMisses), points: flat.count)
        let variance = tailMisses.map { $0 * $0 }.reduce(0, +) / Double(max(flat.count - 2, 1)) * (1 + rho) / (1 - rho)
        return misses(hours) <= misses(tail) + tailBeatsLineChiSquare * variance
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
        guard span.duration >= (found.marked ? shortestStretchMinutes : shortestUnmarkedStretchMinutes) * 60 else {
            return nothing(.tooShort, stretch: span, noise: noise)
        }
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
        // Fix round 1 (I3): a drift the flat start shows comes off only when a straight line explains the flat start at
        // least as well as the tail of an earlier fall at the rise's own rate; otherwise the flat start can't say which
        // it was, and there is no rise answer. A slope within its own noise isn't a drift to judge.
        if abs(drift.perHour) > driftDoubtInErrors * drift.standardError, let still = fitted(driftPerHour: 0)?.fit,
           !lineExplainsAtLeastAsWellAsATail(flat, ratePerHour: still.ratePerHour) {
            return withNoise(nothing(.flatStartUnclear, stretch: span, fit: fit, noise: noise))
        }
        // The range: the fit's own, the fits with the drift two standard errors either side, and (fix round 1, I3) the
        // fit with no drift at all, all together. An open range, a level on its bound, or a range wider than 50 percent
        // either side: the rise didn't settle it.
        var low = fit.rateRange.lowerBound, high = fit.rateRange.upperBound
        var settled = !fit.rangeIsOpen && !fit.backgroundOnBound
        for other in [drift.perHour - driftDoubtInErrors * drift.standardError, drift.perHour + driftDoubtInErrors * drift.standardError, 0] {
            guard let other = fitted(driftPerHour: other)?.fit, other.startExcessPPM < 0 else {
                settled = false
                continue
            }
            low = min(low, other.rateRange.lowerBound)
            high = max(high, other.rateRange.upperBound)
            if other.rangeIsOpen || other.backgroundOnBound { settled = false }
        }
        guard settled, low >= (1 - largestRangeShare) * fit.ratePerHour, high <= (1 + largestRangeShare) * fit.ratePerHour,
              low * span.duration / 3600 >= minimumTimeConstants else {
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
        let flatTo = min(kept[start.flatEnd].time, startTime.addingTimeInterval(-flatEndGapMinutes * 60))
        return Stretch(start: startTime, end: end, marked: start.marked, noise: start.noise, flatFrom: kept[flatStart].time, flatTo: flatTo)
    }
}
