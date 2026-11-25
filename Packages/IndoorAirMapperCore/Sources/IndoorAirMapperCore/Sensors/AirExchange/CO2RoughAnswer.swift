import Foundation

/// Task b97: the two answers one Work Out the Air Exchange gives. `firm` is the empty-room fall's result (its rate, or
/// its reason), the answer the reading keeps unless the person uses the rough one. `rise` is the rise after people came
/// in (`AirExchangeBuildUp`), read whenever the switch is on and the form names people, also beside a fall that gave a
/// rate, so the export can compare the two methods on real air. Nil when it wasn't read.
public struct CO2AirAnswers: Equatable, Sendable {
    public var firm: AirExchangeResult
    public var rise: AirExchangeResult?

    public init(firm: AirExchangeResult, rise: AirExchangeResult?) {
        self.firm = firm
        self.rise = rise
    }
}

extension CO2AirExchange {
    /// Task b97: the fall's answer and the rise's own, from one reading and its form. The rise is never the answer by
    /// itself: the person chooses it on the reading's page (`CO2SessionAir.usingRoughAnswer`).
    public static func answers(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir, volumeCubicMeters: Double?,
                               placement: MonitorPlacementCheck?, buildUp: Bool = AirExchangeBuildUp.isOn) -> CO2AirAnswers {
        // Review of task 98: the clock rule guards the shown answer too, not only the CAiMIRA fit.
        guard !session.clockWasMoved else {
            return CO2AirAnswers(firm: .nothing(reason: .clockChanged, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 0), rise: nil)
        }
        let parts = fallAndRise(session: session, minutes: minutes, air: air, volumeCubicMeters: volumeCubicMeters, placement: placement,
                                buildUp: buildUp, crossCheck: true, riseBesideAFall: true)
        return CO2AirAnswers(firm: parts.fall, rise: parts.rise)
    }

    /// The infection estimate for each, with the time in the room from the form: each visit its own (task 97).
    public static func withRisk(_ answers: CO2AirAnswers, air: CO2SessionAir, volumeCubicMeters: Double?, minutes: [CO2SessionMinute]) -> CO2AirAnswers {
        CO2AirAnswers(firm: withRisk(answers.firm, air: air, volumeCubicMeters: volumeCubicMeters, minutes: minutes),
                      rise: answers.rise.map { withRisk($0, air: air, volumeCubicMeters: volumeCubicMeters, minutes: minutes) })
    }

    /// The infection estimate for each (none for the rise: it can't tell what the incoming air held).
    public static func withRisk(_ answers: CO2AirAnswers, air: CO2SessionAir, volumeCubicMeters: Double?, hours: Double? = nil) -> CO2AirAnswers {
        CO2AirAnswers(firm: withRisk(answers.firm, air: air, volumeCubicMeters: volumeCubicMeters, hours: hours),
                      rise: answers.rise.map { withRisk($0, air: air, volumeCubicMeters: volumeCubicMeters, hours: hours) })
    }
}

extension CO2SessionAir {
    /// Task b97: the person uses the rough answer, and it is the saved answer now (`exchange`, from the rise).
    public var usesRoughAnswer: Bool {
        guard roughAnswerUsed == true, let exchange else { return false }
        return exchange.hasRate && exchange.method == .riseAfterPeopleCame
    }

    /// Audit SENS-2, the owner's choice "Ask about people": the reason the page shows for the fall is the people
    /// question, with no answer or above a rough answer (offered, or used: then the fall is `fallAnswer`).
    public var asksAboutPeople: Bool {
        guard let fall = usesRoughAnswer ? fallAnswer : exchange, !fall.hasRate else { return false }
        return fall.reasons.first { $0 != .monitorNearPeople } == .morePeopleLikely
    }

    /// Task b97: the rise's answer the page offers: no fall gave a number, the rise did, and it isn't used.
    public var roughAnswerOffered: AirExchangeResult? {
        guard !usesRoughAnswer, let exchange, !exchange.hasRate, let rise = riseAnswer, rise.hasRate, rise.method == .riseAfterPeopleCame else { return nil }
        return rise
    }

    /// Task b97 fix round 1 (M1): the one button the reading's page shows beside a rough answer, the one the tap can do.
    public enum RoughAnswerButton: Equatable, Sendable {
        /// Use the Rough Answer: `usingRoughAnswer()` works.
        case useIt
        /// Leave It Out: `leavingOutRoughAnswer()` works.
        case leaveItOut
    }

    /// Nil beside a firm answer, with no answer, and for a rise saved as the answer with no flag (neither tap would work).
    public var roughAnswerButton: RoughAnswerButton? {
        if usesRoughAnswer { return .leaveItOut }
        if roughAnswerOffered != nil { return .useIt }
        return nil
    }

    /// Task b97: what Work Out saves. The form as it stands, the fall's answer, and the rise's own result beside it. A
    /// rough answer used `before` stays used (with the new rise's number) while no fall gives a number and the rise still
    /// does; a fall's number replaces it by itself, and a rise that gives none drops it. `roughAnswerUsed` is saved with
    /// every rise read (false unless used), and kept false once it was ever said.
    public static func workedOut(_ form: CO2SessionAir, answers: CO2AirAnswers, before: CO2SessionAir?) -> CO2SessionAir {
        var saved = form
        saved.exchange = answers.firm
        saved.riseAnswer = answers.rise
        saved.fallAnswer = nil
        if before?.usesRoughAnswer == true, !answers.firm.hasRate, let rise = answers.rise, rise.hasRate, rise.method == .riseAfterPeopleCame {
            saved.exchange = rise
            saved.fallAnswer = answers.firm
            saved.roughAnswerUsed = true
        } else if answers.rise != nil || before?.roughAnswerUsed != nil {
            saved.roughAnswerUsed = false
        } else {
            saved.roughAnswerUsed = nil
        }
        return saved
    }

    /// Task b97: Use the Rough Answer. Nil when nothing is offered. The fall's answer is kept beside it, so Leave It Out
    /// brings its reason back.
    public func usingRoughAnswer() -> CO2SessionAir? {
        guard let rise = roughAnswerOffered else { return nil }
        var used = self
        used.fallAnswer = exchange
        used.exchange = rise
        used.roughAnswerUsed = true
        return used
    }

    /// Task b97: Leave It Out. Nil when no rough answer is used. The offer comes back as it was.
    public func leavingOutRoughAnswer() -> CO2SessionAir? {
        guard usesRoughAnswer else { return nil }
        var left = self
        left.exchange = fallAnswer ?? AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false,
                                                                settleSkipMinutes: AirExchangeMethod.settleSkipMinutes)
        left.fallAnswer = nil
        left.roughAnswerUsed = false
        return left
    }
}
