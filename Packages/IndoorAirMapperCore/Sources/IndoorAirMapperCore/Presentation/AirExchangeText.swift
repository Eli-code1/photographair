import Foundation

/// Which answer a finished reading shows: the new method's, its reason when it has no rate (the owner, 2026-11-06:
/// never CAiMIRA's number on a screen then), or, for a reading worked out before this build, what it said then.
public enum CO2AirAnswerChoice: Equatable, Sendable {
    /// A rate: the fall's (firm), or a rough answer from the rise the person used (task b97).
    case newAnswer(AirExchangeResult)
    case noRate(String)
    /// Task b97: no fall gave a number, the rise after people came in did, and the person hasn't used it: the reading's
    /// page offers it under the fall's reason (`reason`). Everywhere else this reads as `noRate(reason)`.
    case roughOffered(AirExchangeResult, reason: String)
    /// Worked out before task b85j: a CAiMIRA number saved and no new answer. Asks to be worked out again.
    case legacy
    /// Nothing worked out yet (or only a refusal from before task b85j): the page's own lines.
    case notWorkedOut
}

/// The words for the new fresh air result (task b85j) and for where the sensor sits. CAiMIRA's number stays in the
/// export and Settings > Diagnostics. The answer's lines are
/// `AppMessage.roomCO2AirExchange` (information, and the one-sensor note shouldKnow; the build-up's rise line
/// `AppMessage.roomCO2RiseAnswer`, information); the placement advice, no longer on the CO2 page since task b92, is
/// `AppMessage.roomCO2SensorPlacement` (shouldKnow). How a stretch was found, the fit's numbers and reasons stay
/// in the export, the flight recorder and Settings > Diagnostics; a screen says at most that a stretch was left out.
public enum AirExchangeText {
    // MARK: The answer

    /// The past list's and Review in 3D's words for an answer: a fall's are its row's value on the reading's page,
    /// "0.3 air changes an hour" ("Roughly 0.3 ..." for a rough fall, "..., mostly with the rest of the building" when
    /// air from other rooms came in). Task b97: a rough answer from the rise, used, "About 0.8 air changes an hour (a rough
    /// answer)", so it reads as rough where no header says so. Fix round 1 (M2, the controller's ruling): "About" means
    /// a rough answer and nothing else, so a good fall no longer says it. Nil without a rate.
    public static func headline(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let rate = result.ratePerHour else { return nil }
        switch answerKind(result) {
        case .rough: return "About \(rateText(rate)) air changes an hour (a rough answer)"
        case .firm: return answerValue(result)
        }
    }

    /// "A room's worth of fresh air about every 3 hours." with outdoor-like air, "A room's worth of air about
    /// every 3 hours." otherwise: air from the rest of the building isn't fresh.
    public static func detail(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let rate = result.ratePerHour, rate > 0 else { return nil }
        let air = result.incomingAir == .outdoorLike ? "fresh air" : "air"
        return "A room's worth of \(air) \(every(rate))."
    }

    /// What the incoming air held, when the background is settled: "The air coming in held about 880 ppm of CO2,
    /// so most of it came from other rooms, not outdoors." or "... about 430 ppm of CO2, about what outdoor air holds."
    public static func incomingLine(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let level = result.backgroundPPM else { return nil }
        switch result.incomingAir {
        case .houseAir:
            return "The air coming in held about \(tens(level)) ppm of CO2, so most of it came from other rooms, not outdoors."
        case .outdoorLike:
            return "The air coming in held about \(tens(level)) ppm of CO2, about what outdoor air holds."
        case .unclear, .unknown:
            return nil
        }
    }

    /// Kind shouldKnow: said once beside a result where the air came from other rooms.
    public static let oneSensorNote = "One sensor shows how fast this room trades air with the air around it. With windows shut that's mostly air from the rest of the building, not outdoor air."

    public static let breathLeftOut = "A stretch when someone sat close to the sensor was left out."
    public static let outdoorsLeftOut = "A stretch when the sensor was outdoors was left out."

    /// "A stretch when the sensor was outdoors was left out. It read about 420 ppm outside, a good sign it reads
    /// true." The reading outdoors is the lowest five-reading median inside the stretch, said only when it was
    /// near outdoor air.
    public static func outdoorsLeftOut(readOutside: Double?) -> String {
        guard let readOutside, AirExchangeScreening.outdoorBandPPM.contains(readOutside) else { return outdoorsLeftOut }
        return "\(outdoorsLeftOut) It read about \(tens(readOutside)) ppm outside, a good sign it reads true."
    }

    /// Task b97, kind shouldKnow (`AppMessage.roomCO2RiseAnswer`): the one footer line under a rough answer from CO2
    /// rising after people came in (`AirExchangeBuildUp`), offered or used, and the line under it in Review in 3D, so it
    /// reads as rough wherever it shows. "Off by half": the rise is accepted only when its range is within 50 percent
    /// either side (`AirExchangeBuildUp.largestRangeShare`). Task b92's line before it said "a firmer one".
    public static let riseAnswerLine = "From CO2 rising after people came in, so it could be off by half. CO2 falling in an empty room gives a firm answer."

    // MARK: Task b97: rough answer and firm answer on a stopped reading's page

    /// Which kind an answer with a rate is: rough from the rise after people came in, firm from a fall.
    public enum AnswerKind: Equatable, Sendable {
        case rough, firm
    }

    public static func answerKind(_ result: AirExchangeResult) -> AnswerKind {
        switch result.method {
        case .riseAfterPeopleCame: return .rough
        case .fallAfterEveryoneLeft, .wholeReadingWithPeople, .unknown: return .firm
        }
    }

    /// The section headers, labels (the owner: "evident, like rough answer vs exact answer"; "firm", since no air
    /// exchange number is exact). The rough header stays after the person uses it.
    public static let roughHeader = "Rough Answer"
    public static let firmHeader = "Firm Answer"
    /// The white row's label; its value carries the unit.
    public static let answerRowLabel = "Air exchange"
    /// The buttons: a real choice the person makes. Leave It Out takes it back with no dialog.
    public static let useRoughAnswer = "Use the Rough Answer"
    public static let leaveOutRoughAnswer = "Leave It Out"
    /// Kind information (`AppMessage.roomCO2FirmAnswer`): the footer line under a firm answer. A fall where someone
    /// stayed in the room wasn't in an empty room, so it says so.
    public static let firmFooterEmptyRoom = "From CO2 falling in the empty room."
    public static let firmFooterSomeoneStayed = "From CO2 falling after people left."

    public static func firmFooter(_ result: AirExchangeResult) -> String {
        result.peopleDuringFall > 0 ? firmFooterSomeoneStayed : firmFooterEmptyRoom
    }

    /// The white row's value: "About 0.8 air changes an hour" for a rough answer, "2.7 air changes an hour" for a firm
    /// one ("Roughly 2.7 ..." for a fall that is itself rough, the word the past list uses), with "..., mostly with the
    /// rest of the building" when the air came from other rooms. Nil without a rate.
    public static func answerValue(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let rate = result.ratePerHour else { return nil }
        switch answerKind(result) {
        case .rough:
            return "About \(rateText(rate)) air changes an hour"
        case .firm:
            let lead = result.quality == .good ? "" : "Roughly "
            let withHouse = result.incomingAir == .houseAir ? ", mostly with the rest of the building" : ""
            return "\(lead)\(rateText(rate)) air changes an hour\(withHouse)"
        }
    }

    // MARK: Build 105: the answer as rows and one footer (the owner's choice B, 2026-11-28)

    /// One white label and value row: a value the app works out.
    public struct AnswerRow: Equatable, Sendable {
        public let label: String
        public let value: String
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public static let incomingRowLabel = "Air coming in"

    /// The Air exchange row's value: `answerValue` without "..., mostly with the rest of the building", which the Air
    /// coming in row says. Nil without a rate.
    public static func rowValue(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let rate = result.ratePerHour else { return nil }
        switch answerKind(result) {
        case .rough: return answerValue(result)
        case .firm: return "\(result.quality == .good ? "" : "Roughly ")\(rateText(rate)) air changes an hour"
        }
    }

    /// "880 ppm CO2, mostly from other rooms" or "430 ppm CO2, like outdoor air". Nil when the level isn't settled or
    /// the air coming in is unclear.
    public static func incomingValue(_ result: AirExchangeResult) -> String? {
        guard result.hasRate, let level = result.backgroundPPM else { return nil }
        switch result.incomingAir {
        case .houseAir: return "\(tens(level)) ppm CO2, mostly from other rooms"
        case .outdoorLike: return "\(tens(level)) ppm CO2, like outdoor air"
        case .unclear, .unknown: return nil
        }
    }

    /// The rows under Firm Answer or Rough Answer, on the CO2 page and the Airflow tab of Review in 3D.
    public static func answerRows(_ result: AirExchangeResult) -> [AnswerRow] {
        guard let value = rowValue(result) else { return [] }
        var rows = [AnswerRow(label: answerRowLabel, value: value)]
        if let incoming = incomingValue(result) { rows.append(AnswerRow(label: incomingRowLabel, value: incoming)) }
        return rows
    }

    /// The grey paragraph under the rows: where the answer came from (a firm one), how often a room's worth of air
    /// comes in, what was left out, the air cleaner and a rough room size. One paragraph, so no gaps between lines. A
    /// rough answer's rise line (kind shouldKnow) stays its own paragraph in the primary color.
    public static func footer(_ result: AirExchangeResult, readings: [AirExchangeReading], airCleanerRunning: Bool, roomSizeIsRough: Bool) -> String {
        var sentences: [String] = []
        if answerKind(result) == .firm { sentences.append(firmFooter(result)) }
        if let detail = detail(result) { sentences.append(detail) }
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

    /// What the answer says under its headline: the rise line for a build-up answer, what came in, then each kind of
    /// stretch left out. The CO2 page and the Airflow panel of Review in 3D say the same.
    public static func answerLines(_ result: AirExchangeResult, readings: [AirExchangeReading]) -> [String] {
        [methodLine(result), incomingLine(result)].compactMap { $0 } + leftOutLines(result, readings: readings)
    }

    /// The answer a reading shows. With a saved new answer: its rate, or its reason. With only a CAiMIRA number from
    /// before: the line to work it out again. With nothing: the page's own lines.
    public static func choice(for air: CO2SessionAir) -> CO2AirAnswerChoice {
        guard let exchange = air.exchange else { return air.estimate == nil ? .notWorkedOut : .legacy }
        if exchange.hasRate { return .newAnswer(exchange) }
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
        rows.append((label: "Rate an hour", value: number(result.ratePerHour)))
        var range = "none"
        if let found = result.rateRange { range = number(found.lowerBound) + " to " + number(found.upperBound) }
        rows.append((label: "Range", value: range))
        rows.append((label: "Incoming air ppm", value: number(result.backgroundPPM, 0)))
        rows.append((label: "Incoming air", value: result.incomingAir.rawValue))
        rows.append((label: "Time constants", value: number(result.timeConstantsCovered)))
        let error: Double? = result.fit?.rootMeanSquarePPM ?? result.wholeReadingFit?.rootMeanSquarePPM
        rows.append((label: "Fit error ppm", value: number(error, 1)))
        rows.append((label: "Minute noise ppm", value: number(result.minuteNoisePPM, 1)))
        rows.append((label: "Mean noise ppm", value: number(result.meanNoisePPM, 1)))
        rows.append((label: "Minute carry", value: number(result.minuteCarry)))
        rows.append((label: "Residual correlation", value: number(result.fit?.residualCorrelation)))
        if let span = result.incomingAirSpanPPM {
            rows.append((label: "Incoming air span ppm", value: number(span.lowerBound, 0) + " to " + number(span.upperBound, 0)))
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

    /// One decimal under 10, whole above: "0.3", "2.7", "12".
    static func rateText(_ rate: Double) -> String {
        rate >= 10 ? String(Int(rate.rounded())) : CO2SessionText.oneDecimal(rate)
    }

    /// The nearest 10 ppm, "880", "1,010".
    static func tens(_ ppm: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: Int((ppm / 10).rounded()) * 10)) ?? String(Int(ppm))
    }

    /// "about every 3 hours", "about every 22 minutes", as the CAiMIRA answer says it.
    static func every(_ rate: Double) -> String {
        let minutes = 60 / rate
        if minutes >= 120 { return "about every \(Int((minutes / 60).rounded())) hours" }
        let whole = max(Int(minutes.rounded()), 1)
        return whole == 1 ? "about every minute" : "about every \(whole) minutes"
    }
}
