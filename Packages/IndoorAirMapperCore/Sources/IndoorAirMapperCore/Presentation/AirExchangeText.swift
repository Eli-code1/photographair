import Foundation

/// Which answer a finished reading shows: the new method's, its reason when it has no rate (the owner, 2026-11-06:
/// never CAiMIRA's number on a screen then), or, for a reading worked out before this build, what it said then.
public enum CO2AirAnswerChoice: Equatable, Sendable {
    /// A rate from a good or rough fall, or a rough answer from the rise the person used (task b97).
    case newAnswer(AirExchangeResult)
    case noRate(String)
    /// Task b97: no fall gave a number, the rise after people came in did, and the person hasn't used it: the reading's
    /// page offers it under the fall's reason (`reason`). Everywhere else this reads as `noRate(reason)`.
    case roughOffered(AirExchangeResult, reason: String)
    /// Old result or an unsupported method. Ask for a new calculation without changing the file.
    case legacy
    /// Nothing worked out yet (or only a refusal from before task b85j): the page's own lines.
    case notWorkedOut
}

/// The words for the CO2 dilution estimate (task b85j) and for where the sensor sits. CAiMIRA's number stays in the
/// export and Settings > Diagnostics. The answer's lines are
/// `AppMessage.roomCO2AirExchange` (information, and the one-sensor note shouldKnow; the build-up's rise line
/// `AppMessage.roomCO2RiseAnswer`, information); the placement advice, no longer on the CO2 page since task b92, is
/// `AppMessage.roomCO2SensorPlacement` (shouldKnow). How a stretch was found, the fit's numbers and reasons stay
/// in the export, the flight recorder and Settings > Diagnostics; a screen says at most that a stretch was left out.
public enum AirExchangeText {
    // MARK: The answer

    /// History has no row label beside the number. Keep the quantity and unit together.
    public static func headline(_ result: AirExchangeResult) -> String? {
        guard let value = answerValue(result) else { return nil }
        return "\(answerRowLabel) · \(value)"
    }

    /// A decay time describes the measured excess. It is not a replacement time for all the air.
    public static func detail(_ result: AirExchangeResult) -> String? {
        guard result.method == .fallAfterEveryoneLeft, result.peopleDuringFall == 0,
              incomingValue(result) != nil, let rate = result.ratePerHour else { return nil }
        return CO2SessionText.airDetail(airChangesPerHour: rate)
    }

    public static func incomingLine(_ result: AirExchangeResult) -> String? {
        incomingValue(result).map { "The estimated background was \($0)." }
    }

    public static let oneSensorNote = "The outdoor share is unknown."

    public static let breathLeftOut = "A stretch when someone sat close to the sensor was left out."
    public static let outdoorsLeftOut = "A stretch when the sensor was outdoors was left out."

    /// "A stretch when the sensor was outdoors was left out. It read about 420 ppm outside, a good sign it reads
    /// true." The reading outdoors is the lowest five-reading median inside the stretch, said only when it was
    /// near outdoor air.
    public static func outdoorsLeftOut(readOutside: Double?) -> String {
        guard let readOutside, AirExchangeScreening.outdoorBandPPM.contains(readOutside) else { return outdoorsLeftOut }
        return "\(outdoorsLeftOut) It read about \(tens(readOutside)) ppm outside, a good sign it reads true."
    }

    /// Only the optional rise has a use or leave-out choice. Its own footer also appears in Review.
    public static let riseAnswerLine = "From CO2 rising after people came in, so it could be off by half. \(oneSensorNote)"

    /// Confidence in the dilution estimate is separate from the method and the person's choice.
    public enum AnswerKind: Equatable, Sendable {
        case rough, firm
    }

    public static func answerKind(_ result: AirExchangeResult) -> AnswerKind {
        result.hasRate && result.method == .fallAfterEveryoneLeft && result.quality == .good ? .firm : .rough
    }

    public static let roughHeader = "Rough Answer"
    public static let firmHeader = "Estimated Dilution"
    /// The white row's label; its value carries the unit.
    public static let answerRowLabel = "CO2 dilution"
    /// The buttons: a real choice the person makes. Leave It Out takes it back with no dialog.
    public static let useRoughAnswer = "Use the Rough Answer"
    public static let leaveOutRoughAnswer = "Leave It Out"
    /// Both grades of fall use the same explanation. A fall where someone
    /// stayed in the room wasn't in an empty room, so it says so.
    public static let firmFooterEmptyRoom = "From CO2 falling in the empty room."
    public static let firmFooterSomeoneStayed = "From CO2 falling after people left."

    public static func firmFooter(_ result: AirExchangeResult) -> String {
        result.peopleDuringFall > 0 ? firmFooterSomeoneStayed : firmFooterEmptyRoom
    }

    /// Diagnostic and future methods must never inherit the confidence or wording of a fall.
    public static func answerValue(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let rate = result.ratePerHour, rate.isFinite, rate > 0 else { return nil }
        let lead: String
        switch result.method {
        case .riseAfterPeopleCame: lead = "About "
        case .fallAfterEveryoneLeft: lead = answerKind(result) == .firm ? "" : "Roughly "
        case .wholeReadingWithPeople, .unknown: return nil
        }
        return "\(lead)\(rateText(rate)) per hour"
    }

    /// One white label and value row: a value the app works out.
    public struct AnswerRow: Equatable, Sendable {
        public let label: String
        public let value: String
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public static let incomingRowLabel = "Estimated background"

    public static func rowValue(_ result: AirExchangeResult) -> String? {
        answerValue(result)
    }

    /// The historical band names tell us whether a background passed the fit checks.
    /// Neither band identifies where the air came from, including on old saved readings.
    public static func incomingValue(_ result: AirExchangeResult) -> String? {
        guard result.method == .fallAfterEveryoneLeft, answerValue(result) != nil,
              let level = result.backgroundPPM, level.isFinite, level > 0,
              result.fit?.backgroundOnBound != true, !result.reasons.contains(.backgroundUnsettled)
        else { return nil }
        switch result.incomingAir {
        case .houseAir, .outdoorLike: return "\(tens(level)) ppm CO2"
        case .unclear, .unknown: return nil
        }
    }

    /// The rows for a reported estimate, on the CO2 page and the Airflow tab of Review in 3D.
    public static func answerRows(_ result: AirExchangeResult) -> [AnswerRow] {
        guard let value = rowValue(result) else { return [] }
        var rows = [AnswerRow(label: answerRowLabel, value: value)]
        if let incoming = incomingValue(result) { rows.append(AnswerRow(label: incomingRowLabel, value: incoming)) }
        return rows
    }

    /// Both good and rough falls use this footer. A rise has its own explanation above it.
    public static func footer(_ result: AirExchangeResult, readings: [AirExchangeReading], airCleanerRunning: Bool, roomSizeIsRough: Bool) -> String {
        var sentences: [String] = []
        if result.method == .fallAfterEveryoneLeft, answerValue(result) != nil {
            sentences.append(firmFooter(result))
            if let detail = detail(result) { sentences.append(detail) }
            sentences.append(oneSensorNote)
        }
        sentences += leftOutLines(result, readings: readings)
        if airCleanerRunning { sentences.append(CO2SessionText.airCleanerLine) }
        if roomSizeIsRough { sentences.append(CO2SessionText.roughRoomSizeLine) }
        return sentences.joined(separator: " ")
    }

    /// The fall's reason, said first above a rough answer the person used (above an offered one it comes with
    /// `CO2AirAnswerChoice.roughOffered`). Nil otherwise.
    public static func firmReasonLine(for air: CO2SessionAir) -> String? {
        guard air.usesRoughAnswer else { return nil }
        guard let fall = air.fallAnswer else { return noRateLine }
        return whyNoRate(fall) ?? noRateLine
    }

    /// The rise line for an answer from the build-up, nil otherwise.
    public static func methodLine(_ result: AirExchangeResult) -> String? {
        guard result.hasRate else { return nil }
        switch result.method {
        case .riseAfterPeopleCame: return riseAnswerLine
        case .fallAfterEveryoneLeft, .wholeReadingWithPeople, .unknown: return nil
        }
    }

    /// The rise line for a build-up answer, any estimated background, then each kind of
    /// stretch left out. The CO2 page and the Airflow panel of Review in 3D say the same.
    public static func answerLines(_ result: AirExchangeResult, readings: [AirExchangeReading]) -> [String] {
        [methodLine(result), incomingLine(result)].compactMap { $0 } + leftOutLines(result, readings: readings)
    }

    /// The answer a reading shows. With a saved new answer: its rate, or its reason. With only a CAiMIRA number from
    /// before: the line to work it out again. With nothing: the page's own lines.
    public static func choice(for air: CO2SessionAir) -> CO2AirAnswerChoice {
        guard let exchange = air.exchange else { return air.estimate == nil ? .notWorkedOut : .legacy }
        if exchange.hasRate {
            return answerValue(exchange) == nil ? .legacy : .newAnswer(exchange)
        }
        let reason = whyNoRate(exchange) ?? noRateLine
        if let rise = air.roughAnswerOffered { return .roughOffered(rise, reason: reason) }
        return .noRate(reason)
    }

    /// Why the new method has no rate, what to do first and why after, in calm words that fit one line of the
    /// past list where they can (fix round 2, the re-review's N5). Never "everyone left": someone may have stayed.
    /// Nil with a rate.
    public static func whyNoRate(_ result: AirExchangeResult) -> String? {
        guard !result.hasRate else { return nil }
        let reason = result.reasons.first { $0 != .monitorNearPeople } ?? .noFallReadings
        switch reason {
        case .morePeopleLikely:
            return morePeopleLine
        case .clockChanged:
            return clockChangedLine
        case .noFallReadings:
            // Build 84: the owner's night in the room, when nobody left: what to do next time comes too.
            return "Mark when people left the room. If nobody left, next time close the door and leave the room for about \(CO2ReadingCoach.emptyRoomHours) hours with the sensor running."
        case .tooShort:
            return "Keep reading for at least an hour and a half after people leave next time, so the app can tell how fast the air changes."
        case .tooLittleChange:
            // Build 84: in an occupied room a longer reading won't tell; an emptied one will.
            return "CO2 fell by less than 100 ppm. Next time, close the door and leave the room for about \(CO2ReadingCoach.emptyRoomHours) hours with the sensor running, and mark when you left."
        case .shorterThanHalfATimeConstant:
            return "Keep reading a few hours after people leave next time, since this room's air changes slowly."
        case .notAFall, .poorFit:
            // Task b86, the re-review's M4: the form doesn't say how CO2 falls, and the cause can be the sensor.
            return "Check when people left and when a window or door changed, since CO2 didn't fall the way it does in an emptied room."
        case .shorterThanATimeConstant, .smallExcess, .backgroundUnsettled, .rangeOpen, .wideRange, .breathingUnsettled, .breathingDoesNotFit,
             .shortFastFall, .monitorNearPeople, .fromARise, .noSettledRise, .notARise, .riseDidNotBend, .flatStartUnclear, .unknown:
            return noRateLine
        }
    }

    public static let noRateLine = "A longer reading after people leave will tell how fast the air changes."
    /// Review of task 98: the iPad's clock was moved during the reading (`AirExchangeResult.Reason.clockChanged`). One
    /// line of the past list, so no colon (the reading's page says it in full, `CO2SessionText.whyNotClockChanged`).
    public static let clockChangedLine = "Start a new reading to get the air exchange, since the iPad's clock was changed during this one."
    /// Audit SENS-2, the owner's choice: CO2 rose far faster than the people named could make it rise
    /// (`AppMessage.roomCO2MorePeople`, shouldKnow).
    public static let morePeopleLine = "Were more people in the room? CO2 rose faster than the people you named could make it rise, so change the count and the app works it out again."

    /// A reading worked out before task b85j (a CAiMIRA number saved, no new answer): no number, no doubt and no
    /// estimate on a screen, only this (fix round 2, the re-review's N1; the owner's decision A). The saved fit
    /// stays in the export.
    public static let legacyLine = "Tap Work Out the Air Exchange to see this reading's answer."
    /// The same on the past list, where the button isn't (task b86, the re-review's M5): the reading's page has it.
    public static let legacyRowLine = "Open this reading and tap Work Out the Air Exchange."

    /// What the Airflow panel of Review in 3D shows: only a new answer with a rate (fix round 2, N7).
    public static func panelAnswer(for air: CO2SessionAir) -> AirExchangeResult? {
        switch choice(for: air) {
        case .newAnswer(let exchange): return exchange
        case .noRate, .roughOffered, .legacy, .notWorkedOut: return nil
        }
    }

    /// One line per kind of stretch left out inside the reading, breath first. Gaps and calibration steps say
    /// nothing here: the reading's own lines already say what was lost.
    public static func leftOutLines(_ result: AirExchangeResult, readings: [AirExchangeReading]) -> [String] {
        var lines: [String] = []
        if result.setAsides.contains(where: { $0.reason == .breathNearMonitor }) { lines.append(breathLeftOut) }
        if let outdoors = result.setAsides.first(where: { $0.reason == .monitorOutdoors }) {
            let inside = readings.filter { outdoors.covers($0.time) }.compactMap(\.ppm)
            lines.append(outdoorsLeftOut(readOutside: AirExchangeScreening.runningMedians(inside).min()))
        }
        return lines
    }

    // MARK: Where the sensor sits

    /// Nil for advice from a later build this one doesn't know. Task b92: the CO2 page no longer shows these (the
    /// owner asked for the advice to go); the check itself stays in the saved answer, the export and Diagnostics.
    public static func placementLine(_ advice: MonitorPlacementCheck.Advice) -> String? {
        switch advice {
        case .fartherFromSeatOrBed:
            return "Move the sensor at least 1 m from where people sit or sleep, so their breath doesn't reach it first."
        case .raiseToHeadHeight:
            return "Put the sensor on a table or shelf (about 0.5 to 2.2 m up), so it reads the room's air, not the floor's."
        case .lowerToHeadHeight:
            return "Put the sensor a little lower, no higher than about 2.2 m."
        case .fartherFromWindowOrDoor:
            return "Move the sensor at least 1 m from windows and doors, so a draft doesn't decide what it reads."
        case .fartherFromSupplyVent:
            return "Move the sensor at least 1 m from the supply vent, so it reads the room's air, not the air coming in."
        case .unknown:
            return nil
        }
    }

    // MARK: Settings > Diagnostics and the flight recorder

    /// Label and value rows for Diagnostics: everything a researcher needs to judge the number, with the
    /// CAiMIRA fit beside it for comparison.
    public static func diagnosticsRows(_ result: AirExchangeResult, caimira: CO2SessionAir.Estimate?) -> [(label: String, value: String)] {
        func number(_ value: Double?, _ digits: Int = 2) -> String { value.map { String(format: "%.\(digits)f", $0) } ?? "none" }
        var rows: [(label: String, value: String)] = []
        rows.append((label: "Method", value: result.method.rawValue))
        rows.append((label: "Quality", value: result.quality.rawValue))
        let reasons: String = result.reasons.isEmpty ? "none" : result.reasons.map(\.rawValue).joined(separator: ", ")
        rows.append((label: "Reasons", value: reasons))
        rows.append((label: "CO2 dilution per hour", value: number(result.ratePerHour)))
        var range = "none"
        if let found = result.rateRange { range = number(found.lowerBound) + " to " + number(found.upperBound) }
        rows.append((label: "Range", value: range))
        rows.append((label: "Estimated background ppm", value: number(result.backgroundPPM, 0)))
        rows.append((label: "Outdoor share", value: "unknown"))
        rows.append((label: "Time constants", value: number(result.timeConstantsCovered)))
        let error: Double? = result.fit?.rootMeanSquarePPM ?? result.wholeReadingFit?.rootMeanSquarePPM
        rows.append((label: "Fit error ppm", value: number(error, 1)))
        rows.append((label: "Minute noise ppm", value: number(result.minuteNoisePPM, 1)))
        rows.append((label: "Mean noise ppm", value: number(result.meanNoisePPM, 1)))
        rows.append((label: "Minute carry", value: number(result.minuteCarry)))
        rows.append((label: "Residual correlation", value: number(result.fit?.residualCorrelation)))
        if let span = result.incomingAirSpanPPM {
            rows.append((label: "Background span ppm", value: number(span.lowerBound, 0) + " to " + number(span.upperBound, 0)))
        }
        let setAside: String = result.setAsides.isEmpty ? "none" : result.setAsides.map(\.reason.rawValue).joined(separator: ", ")
        rows.append((label: "Set aside", value: setAside))
        if let whole = result.wholeReadingFit {
            let wholeRange: String = number(whole.rateRange.lowerBound) + " to " + number(whole.rateRange.upperBound)
            rows.append((label: "Whole reading rate", value: number(whole.ratePerHour) + " (" + wholeRange + ")"))
            rows.append((label: "Whole reading breathing L/s", value: number(whole.perPersonLitersPerSecond, 4)))
        }
        if let placement = result.placement {
            switch placement.verdict {
            case .fine: rows.append((label: "Sensor placement", value: "fine"))
            case .notPlaced: rows.append((label: "Sensor placement", value: "not placed"))
            case .advice(let advice): rows.append((label: "Sensor placement", value: advice.map(\.rawValue).joined(separator: ", ")))
            case .unknown: rows.append((label: "Sensor placement", value: "unknown"))
            }
        }
        if let risk = result.infectionRiskPercent {
            // App Review (2026-11-16): the number shows only on the CO2 page, beside CERN's notes; here it's only said.
            _ = risk
            rows.append((label: "Infection estimate", value: "worked out, on the CO2 page"))
        } else if let leftOut = result.riskLeftOut {
            rows.append((label: "Infection estimate", value: "none: " + leftOut.rawValue))
        }
        if let caimira {
            let rates: String = caimira.airChangesPerHour.map { number($0) }.joined(separator: ", then ")
            rows.append((label: "Model rate (CAiMIRA port)", value: rates))
            rows.append((label: "The port's fit matches the readings", value: caimira.fitsTheReadings ? "yes" : "no"))
        }
        return rows
    }

    /// One line for the flight recorder.
    public static func recorderLine(_ result: AirExchangeResult, caimira: CO2SessionAir.Estimate?) -> String {
        diagnosticsRows(result, caimira: caimira).map { "\($0.label.lowercased().replacingOccurrences(of: " ", with: "_"))=\($0.value)" }.joined(separator: " ")
    }

    // MARK: Every text, for the message table

    /// The answer's texts with example numbers: a good outdoor-like answer, a rough house-air one, the lines for
    /// stretches left out, and every reason there's no rate.
    public static var answerExamples: [String] {
        var outdoor = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        outdoor.quality = .good
        outdoor.reasons = []
        outdoor.ratePerHour = 2.7
        outdoor.backgroundPPM = 430
        outdoor.incomingAir = .outdoorLike
        var house = outdoor
        house.quality = .rough
        house.ratePerHour = 0.3
        house.backgroundPPM = 880
        house.incomingAir = .houseAir
        var texts: [String] = []
        for result in [outdoor, house] {
            texts += [headline(result), detail(result), incomingLine(result)].compactMap { $0 }
        }
        texts += [breathLeftOut, outdoorsLeftOut, outdoorsLeftOut(readOutside: 420), legacyLine, legacyRowLine]
        // Task b97: the headers, the row, its values and the buttons.
        var rise = outdoor
        rise.method = .riseAfterPeopleCame
        rise.quality = .rough
        rise.reasons = [.fromARise]
        rise.ratePerHour = 0.8
        rise.backgroundPPM = nil
        rise.incomingAir = .unclear
        texts += [roughHeader, firmHeader, answerRowLabel, useRoughAnswer, leaveOutRoughAnswer]
        texts += [answerValue(rise), answerValue(outdoor), answerValue(house), headline(rise), detail(rise)].compactMap { $0 }
        // Build 105: the rows' label and values.
        texts += [incomingRowLabel] + [rowValue(house), incomingValue(outdoor), incomingValue(house)].compactMap { $0 }
        // The people question is its own message (`AppMessage.roomCO2MorePeople`).
        for reason in AirExchangeResult.Reason.allCases where reason != .morePeopleLikely {
            var none = AirExchangeResult.nothing(reason: reason, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
            none.reasons = [reason]
            if let line = whyNoRate(none), !texts.contains(line) { texts.append(line) }
        }
        return texts
    }

    // MARK: Numbers

    /// Preserve slow but measurable dilution. The solver can return 0.02 per hour.
    static func rateText(_ rate: Double) -> String {
        (1..<10).contains(rate) ? CO2SessionText.oneDecimal(rate) : CO2SessionText.twoFigures(rate)
    }

    /// The nearest 10 ppm, "880", "1,010".
    static func tens(_ ppm: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: (ppm / 10).rounded() * 10)) ?? String(ppm)
    }
}
