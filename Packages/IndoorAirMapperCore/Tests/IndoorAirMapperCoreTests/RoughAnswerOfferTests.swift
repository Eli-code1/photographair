import XCTest
@testable import IndoorAirMapperCore

/// Task b97 (design E with the owner's choices of 2026-11-08): the rough air exchange from CO2 rising after people
/// came in is offered on a stopped reading's page when no fall gave a number, used only when the person taps Use the
/// Rough Answer, taken back with Leave It Out, and replaced by a later firm answer by itself. The export keeps the
/// rise's own result on every reading that names people. Every curve is made up; none is a real room's.
final class RoughAnswerOfferTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_820_000_000)
    private let sensor = "Aranet4 ROUGH"
    private let volume = 30.0

    private func at(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute) * 60) }

    private func curve(rate: Double, people: Int, flat: Int, stay: Int, after: Int = 0) -> [Double] {
        let made = AirExchangeBuildUpStudyTests.Case(volume: volume, rate: rate, people: people, perPerson: 0.0042, background: 600,
                                                     driftPerHour: 0, flatMinutes: flat, stayMinutes: stay, afterMinutes: after, marked: true,
                                                     plumes: [], correlation: 0)
        return AirExchangeBuildUpStudyTests.clean(made)
    }

    private func reading(_ curve: [Double], seed: UInt64) -> (session: CO2Session, minutes: [CO2SessionMinute]) {
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        let readings = curve.indices.map { minute in
            CO2Reading(time: at(minute), co2PPM: Int(synthetic.noisy(curve[minute])), temperatureCelsius: 21, humidityPercent: 40,
                       pressureHPa: 1010, sensorID: sensor, source: .history)
        }
        var session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil),
                                 notes: "", sensorIntervalSeconds: 60)
        session.stoppedAt = at(curve.count)
        session.logReadAt = at(curve.count)
        return (session, CO2SessionRules.minutes(start: start, stop: at(curve.count), sensorID: sensor, readings: readings))
    }

    private func form(arrival: Int, people: Int, leaving: Int? = nil) -> CO2SessionAir {
        var rows: [CO2SessionAir.PeopleChange] = [.init(at: start, people: 0), .init(at: at(arrival), people: people)]
        if let leaving { rows.append(.init(at: at(leaving), people: 0)) }
        return CO2SessionAir(peopleChanges: rows, airCleanerRunning: false)
    }

    /// Seed 2's rise bends clearly, and nobody left: no fall gives a number, the rise does (as in AirExchangeBuildUpTests).
    private func riseOnly() -> (built: (session: CO2Session, minutes: [CO2SessionMinute]), form: CO2SessionAir, answers: CO2AirAnswers) {
        let built = reading(curve(rate: 1, people: 2, flat: 40, stay: 180), seed: 2)
        let air = form(arrival: 40, people: 2)
        let answers = CO2AirExchange.answers(session: built.session, minutes: built.minutes, air: air, volumeCubicMeters: volume, placement: nil)
        return (built, air, answers)
    }

    /// Seed 6: people came in, then everyone left for 4 hours, so the fall gives the firm answer.
    private func fallAndRise() -> (form: CO2SessionAir, answers: CO2AirAnswers) {
        let built = reading(curve(rate: 1, people: 2, flat: 40, stay: 120, after: 240), seed: 6)
        let air = form(arrival: 40, people: 2, leaving: 160)
        return (air, CO2AirExchange.answers(session: built.session, minutes: built.minutes, air: air, volumeCubicMeters: volume, placement: nil))
    }

    // MARK: The switch

    func testTheRiseIsReadSinceTheFreshGatePassed() {
        XCTAssertTrue(AirExchangeBuildUp.isOn, "seeds 500,000 and 600,000 passed every bin on 7c1204a1")
    }

    func testTheRiseIsNeverTheAnswerByItself() throws {
        let made = riseOnly()
        let result = CO2AirExchange.result(session: made.built.session, minutes: made.built.minutes, air: made.form, volumeCubicMeters: volume, placement: nil)
        XCTAssertFalse(result.hasRate, "the plain result is the fall's, even with the switch on")
        XCTAssertEqual(result.method, .fallAfterEveryoneLeft)
    }

    // MARK: Work Out

    func testWithNoFallTheRiseIsOfferedAndNotUsed() throws {
        let made = riseOnly()
        XCTAssertFalse(made.answers.firm.hasRate)
        XCTAssertEqual(made.answers.firm.method, .fallAfterEveryoneLeft)
        let rise = try XCTUnwrap(made.answers.rise)
        XCTAssertTrue(rise.hasRate, "\(rise.reasons)")
        XCTAssertEqual(rise.method, .riseAfterPeopleCame)
        XCTAssertEqual(rise.volumeCubicMeters, volume, "the rise carries the room's size, so a new scan makes it stale too")

        let saved = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil)
        XCTAssertEqual(saved.exchange?.method, .fallAfterEveryoneLeft, "the saved answer is the fall's until the rough one is used")
        XCTAssertFalse(saved.exchange?.hasRate ?? true)
        XCTAssertEqual(saved.riseAnswer, rise)
        XCTAssertEqual(saved.roughAnswerUsed, false)
        XCTAssertNil(saved.fallAnswer)
        XCTAssertFalse(saved.usesRoughAnswer)
        XCTAssertEqual(saved.roughAnswerOffered, rise)
        let reason = try XCTUnwrap(AirExchangeText.whyNoRate(made.answers.firm))
        XCTAssertEqual(AirExchangeText.choice(for: saved), .roughOffered(rise, reason: reason))
        XCTAssertNil(AirExchangeText.panelAnswer(for: saved), "Review in 3D shows nothing until it's used")
    }

    func testUseTheRoughAnswerAndLeaveItOut() throws {
        let made = riseOnly()
        let offered = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil)
        let used = try XCTUnwrap(offered.usingRoughAnswer())
        XCTAssertEqual(used.exchange?.method, .riseAfterPeopleCame, "the saved answer is the rise only when it was used")
        XCTAssertEqual(used.exchange, made.answers.rise)
        XCTAssertEqual(used.roughAnswerUsed, true)
        XCTAssertEqual(used.fallAnswer, made.answers.firm, "kept so Leave It Out brings the fall's reason back")
        XCTAssertTrue(used.usesRoughAnswer)
        XCTAssertNil(used.roughAnswerOffered)
        XCTAssertEqual(AirExchangeText.choice(for: used), .newAnswer(try XCTUnwrap(made.answers.rise)))
        XCTAssertEqual(AirExchangeText.firmReasonLine(for: used), AirExchangeText.whyNoRate(made.answers.firm))
        XCTAssertNil(used.usingRoughAnswer(), "nothing to use twice")

        let left = try XCTUnwrap(used.leavingOutRoughAnswer())
        XCTAssertEqual(left, offered, "Leave It Out is the offer again, no dialog and nothing lost")
        XCTAssertNil(offered.leavingOutRoughAnswer(), "nothing to leave out")
    }

    /// Fix round 1 (M1): the page shows Leave It Out only where the tap can leave it out, and Use the Rough Answer only
    /// where it can be used. A rise saved as the answer with no flag (a development file of task b92) offers neither.
    func testTheButtonIsTheOneTheTapCanDo() throws {
        let made = riseOnly()
        let offered = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil)
        XCTAssertEqual(offered.roughAnswerButton, .useIt)
        let used = try XCTUnwrap(offered.usingRoughAnswer())
        XCTAssertEqual(used.roughAnswerButton, .leaveItOut)
        XCTAssertNotNil(used.leavingOutRoughAnswer())
        let firm = fallAndRise()
        XCTAssertNil(CO2SessionAir.workedOut(firm.form, answers: firm.answers, before: nil).roughAnswerButton)
        var unflagged = made.form
        unflagged.exchange = made.answers.rise
        XCTAssertNil(unflagged.roughAnswerButton, "no button the tap can't do")
        XCTAssertNil(unflagged.leavingOutRoughAnswer())
        XCTAssertNil(unflagged.usingRoughAnswer())
        XCTAssertEqual(AirExchangeText.answerKind(try XCTUnwrap(unflagged.exchange)), .rough, "still under the Rough Answer header")
    }

    func testWorkingOutAgainKeepsAUsedRoughAnswerWhileNoFallGivesOne() throws {
        let made = riseOnly()
        let used = try XCTUnwrap(CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil).usingRoughAnswer())
        let again = CO2SessionAir.workedOut(made.form, answers: made.answers, before: used)
        XCTAssertEqual(again, used, "the same readings and form: the same used answer")
    }

    func testAFirmAnswerReplacesAUsedRoughOneByItself() throws {
        let made = riseOnly()
        let used = try XCTUnwrap(CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil).usingRoughAnswer())
        let firm = fallAndRise()
        XCTAssertTrue(firm.answers.firm.hasRate)
        let saved = CO2SessionAir.workedOut(firm.form, answers: firm.answers, before: used)
        XCTAssertEqual(saved.exchange, firm.answers.firm)
        XCTAssertEqual(saved.exchange?.method, .fallAfterEveryoneLeft)
        XCTAssertEqual(saved.roughAnswerUsed, false)
        XCTAssertNil(saved.fallAnswer)
        XCTAssertFalse(saved.usesRoughAnswer)
        XCTAssertNil(saved.roughAnswerOffered, "no offer beside a firm answer")
        XCTAssertEqual(AirExchangeText.choice(for: saved), .newAnswer(firm.answers.firm))
    }

    func testTheRiseIsReadAndSavedBesideAFall() throws {
        let made = fallAndRise()
        XCTAssertTrue(made.answers.firm.hasRate)
        let rise = try XCTUnwrap(made.answers.rise, "read even when a fall gave the firm answer")
        XCTAssertEqual(rise.method, .riseAfterPeopleCame)
        let saved = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil)
        XCTAssertEqual(saved.riseAnswer, rise)
        XCTAssertEqual(saved.roughAnswerUsed, false, "whether it was used goes with every rise saved")
    }

    func testARiseWithNoRateDropsAUsedRoughAnswer() throws {
        let made = riseOnly()
        let used = try XCTUnwrap(CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil).usingRoughAnswer())
        var none = made.answers
        none.rise = AirExchangeResult.nothing(reason: .riseDidNotBend, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 0)
        none.rise?.method = .riseAfterPeopleCame
        let saved = CO2SessionAir.workedOut(made.form, answers: none, before: used)
        XCTAssertEqual(saved.exchange, made.answers.firm)
        XCTAssertEqual(saved.roughAnswerUsed, false)
        XCTAssertNil(saved.fallAnswer)
        XCTAssertEqual(saved.riseAnswer?.reasons.first, .riseDidNotBend, "why the rise gave none goes to the export")
        guard case .noRate = AirExchangeText.choice(for: saved) else { return XCTFail("no answer: \(AirExchangeText.choice(for: saved))") }
    }

    func testAFormThatNamesNobodyReadsNoRise() {
        let built = reading(curve(rate: 1, people: 2, flat: 40, stay: 180), seed: 2)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 0)], airCleanerRunning: false)
        let answers = CO2AirExchange.answers(session: built.session, minutes: built.minutes, air: air, volumeCubicMeters: volume, placement: nil)
        XCTAssertNil(answers.rise)
        let saved = CO2SessionAir.workedOut(air, answers: answers, before: nil)
        XCTAssertNil(saved.riseAnswer)
        XCTAssertNil(saved.roughAnswerUsed, "never offered, so nothing said")
    }

    func testTheRiseHasNoInfectionEstimate() throws {
        let made = riseOnly()
        let risked = CO2AirExchange.withRisk(made.answers, air: made.form, volumeCubicMeters: volume, hours: 3)
        XCTAssertNil(risked.rise?.infectionRiskPercent)
        XCTAssertEqual(risked.rise?.riskLeftOut, .incomingAirUnclear, "the rise can't tell what the incoming air held")
        let used = try XCTUnwrap(CO2SessionAir.workedOut(made.form, answers: risked, before: nil).usingRoughAnswer())
        XCTAssertNil(CO2AirExchange.riskPercent(of: used), "so the beta section stays hidden")
    }

    // MARK: Saved data and the export

    func testAReadingSavedBeforeDecodesAsBefore() throws {
        // A sessions file of build 85: an exchange with its reason, none of the new keys.
        let made = riseOnly()
        var old = made.built.session
        old.air = made.form
        old.air?.exchange = made.answers.firm
        let data = try CO2SessionsFile.data([old])
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        for key in ["riseAnswer", "roughAnswerUsed", "fallAnswer"] {
            XCTAssertFalse(text.contains("\"\(key)\""), "\(key) is absent when never written")
        }
        let read = try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: data).sessions[0].air
        let air = try XCTUnwrap(read)
        XCTAssertNil(air.riseAnswer)
        XCTAssertNil(air.roughAnswerUsed)
        XCTAssertFalse(air.usesRoughAnswer, "a missing field means not used")
        XCTAssertNil(air.roughAnswerOffered)
        guard case .noRate = AirExchangeText.choice(for: air) else { return XCTFail("as before: its reason") }
    }

    /// Fix round 1 (M5): a literal sessions file as build 85 wrote it: an `exchange` with its reason and none of the
    /// new keys.
    func testABuild85FileReadsAsBefore() throws {
        let build85 = """
        {"schemaVersion":1,"sessions":[{"id":"6C1D7B9E-2D4B-4E0C-9C7F-3B1A2B3C4D5E","roomID":"0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0",
         "sensorID":"Aranet4 12345","purpose":"spot-reading","startedAt":"2026-11-07T19:40:00Z","stoppedAt":"2026-11-08T07:10:00Z",
         "logReadAt":"2026-11-08T07:11:00Z","placement":{"heightMeters":1.1},"notes":"","sensorIntervalSeconds":60,
         "air":{"peopleChanges":[{"at":"2026-11-07T19:40:00Z","people":0},{"at":"2026-11-07T20:15:00Z","people":3,"timeSource":"typed"}],
                "airChangedAt":[],"airChangedSources":[],"airCleanerRunning":false,
                "exchange":{"quality":"none","reasons":["noFallReadings"],"incomingAir":"unclear","settleSkipMinutes":30,"setAsides":[],
                            "monitorNearPeople":false,"method":"fallAfterEveryoneLeft","peopleDuringFall":0,"volumeCubicMeters":40,
                            "riskLeftOut":"noRate"}}}]}
        """
        let session = try XCTUnwrap(try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: Data(build85.utf8)).sessions.first)
        let air = try XCTUnwrap(session.air)
        XCTAssertNil(air.riseAnswer)
        XCTAssertNil(air.roughAnswerUsed)
        XCTAssertNil(air.fallAnswer)
        XCTAssertFalse(air.usesRoughAnswer, "a missing field means not used")
        XCTAssertNil(air.roughAnswerOffered)
        XCTAssertNil(air.roughAnswerButton)
        XCTAssertEqual(AirExchangeText.choice(for: air), .noRate(try XCTUnwrap(AirExchangeText.whyNoRate(try XCTUnwrap(air.exchange)))))
        XCTAssertEqual(CO2SessionText.pastRowAirLine(session, whyNot: nil), AirExchangeText.whyNoRate(try XCTUnwrap(air.exchange)))
    }

    func testTheExportCarriesTheRoughAnswerUsedOrNot() throws {
        let made = riseOnly()
        var session = made.built.session
        session.air = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil)
        let offered = try XCTUnwrap(String(data: try CO2SessionsFile.data([session]), encoding: .utf8))
        XCTAssertTrue(offered.contains("\"riseAnswer\""), offered)
        XCTAssertTrue(offered.contains("\"roughAnswerUsed\" : false"), offered)
        XCTAssertTrue(offered.contains("\"riseAfterPeopleCame\""))
        XCTAssertTrue(offered.contains("\"fromARise\""), "why: the reasons")
        XCTAssertTrue(offered.contains("\"rateRange\""))

        session.air = session.air?.usingRoughAnswer()
        let used = try CO2SessionsFile.data([session])
        let usedText = try XCTUnwrap(String(data: used, encoding: .utf8))
        XCTAssertTrue(usedText.contains("\"roughAnswerUsed\" : true"), usedText)
        XCTAssertTrue(usedText.contains("\"fallAnswer\""))
        let back = try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: used).sessions[0]
        XCTAssertEqual(back.air, session.air, "it reads back as it was saved")

        let firm = fallAndRise()
        session.air = CO2SessionAir.workedOut(firm.form, answers: firm.answers, before: nil)
        let firmText = try XCTUnwrap(String(data: try CO2SessionsFile.data([session]), encoding: .utf8))
        XCTAssertTrue(firmText.contains("\"riseAnswer\""), "the rise's result beside a firm answer too")
        XCTAssertTrue(firmText.contains("\"roughAnswerUsed\" : false"))
    }

    // MARK: Elsewhere: the past list, Review in 3D

    func testThePastRowAndReviewIn3DSayARoughAnswerIsRough() throws {
        let made = riseOnly()
        var session = made.built.session
        session.air = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil)
        XCTAssertEqual(CO2SessionText.pastRowAirLine(session, whyNot: nil), AirExchangeText.whyNoRate(made.answers.firm),
                       "offered: the row says the reason, as before")
        session.air = session.air?.usingRoughAnswer()
        let line = try XCTUnwrap(CO2SessionText.pastRowAirLine(session, whyNot: nil))
        XCTAssertTrue(line.hasPrefix("About "), line)
        XCTAssertTrue(line.hasSuffix("air changes an hour (a rough answer)"), line)
        let panel = try XCTUnwrap(AirExchangeText.panelAnswer(for: try XCTUnwrap(session.air)))
        XCTAssertEqual(AirExchangeText.answerLines(panel, readings: []).first, AirExchangeText.riseAnswerLine, "the panel says why it is rough")
    }

    func testReviewIn3DPrefersAFirmAnswerToANewerRoughOne() throws {
        let made = riseOnly()
        var rough = made.built.session
        rough.air = CO2SessionAir.workedOut(made.form, answers: made.answers, before: nil).usingRoughAnswer()
        rough.stoppedAt = Date(timeIntervalSince1970: 1_900_000_000)
        let firm = fallAndRise()
        var older = made.built.session
        older.id = UUID()
        older.air = CO2SessionAir.workedOut(firm.form, answers: firm.answers, before: nil)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [older, rough])?.id, older.id, "a firm answer says more about the room")
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [rough])?.id, rough.id, "a used rough one when there is no firm one")
    }

    // MARK: The texts

    func testTheValuesCarryTheirUnit() {
        var firm = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        firm.quality = .good
        firm.reasons = []
        firm.ratePerHour = 2.7
        firm.incomingAir = .outdoorLike
        XCTAssertEqual(AirExchangeText.answerValue(firm), "2.7 air changes an hour")
        XCTAssertEqual(AirExchangeText.headline(firm), "2.7 air changes an hour", "fix round 1 (M2): the same words on the past list and in Review in 3D")
        XCTAssertEqual(AirExchangeText.answerKind(firm), .firm)
        XCTAssertEqual(AirExchangeText.firmFooter(firm), "From CO2 falling in the empty room.")
        var stayed = firm
        stayed.peopleDuringFall = 1
        XCTAssertEqual(AirExchangeText.firmFooter(stayed), "From CO2 falling after people left.", "true when someone stayed")
        var rise = firm
        rise.method = .riseAfterPeopleCame
        rise.quality = .rough
        rise.reasons = [.fromARise]
        rise.ratePerHour = 0.8
        rise.incomingAir = .unclear
        XCTAssertEqual(AirExchangeText.answerValue(rise), "About 0.8 air changes an hour")
        XCTAssertEqual(AirExchangeText.answerKind(rise), .rough)
        XCTAssertEqual(AirExchangeText.headline(rise), "About 0.8 air changes an hour (a rough answer)")
        var none = firm
        none.quality = .none
        none.ratePerHour = nil
        XCTAssertNil(AirExchangeText.answerValue(none))
    }

    func testTheExactTexts() {
        XCTAssertEqual(AirExchangeText.roughHeader, "Rough Answer")
        XCTAssertEqual(AirExchangeText.firmHeader, "Firm Answer")
        XCTAssertEqual(AirExchangeText.answerRowLabel, "Air exchange")
        XCTAssertEqual(AirExchangeText.riseAnswerLine,
                       "From CO2 rising after people came in, so it could be off by half. CO2 falling in an empty room gives a firm answer.")
        XCTAssertEqual(AirExchangeText.useRoughAnswer, "Use the Rough Answer")
        XCTAssertEqual(AirExchangeText.leaveOutRoughAnswer, "Leave It Out")
    }

    func testEveryTextHasItsKind() {
        XCTAssertEqual(AppMessage.roomCO2RiseAnswer.kind, .shouldKnow, "the rough footer: worth knowing, never a warning")
        XCTAssertEqual(AppMessage.roomCO2RiseAnswer.texts, [AirExchangeText.riseAnswerLine])
        XCTAssertEqual(AppMessage.roomCO2FirmAnswer.kind, .information)
        XCTAssertEqual(AppMessage.roomCO2FirmAnswer.texts, [AirExchangeText.firmFooterEmptyRoom, AirExchangeText.firmFooterSomeoneStayed])
        XCTAssertEqual(AppMessage.roomCO2FirmAnswer.place, .roomScreen)
        let labels = AppMessage.roomCO2AirExchange.texts
        for text in [AirExchangeText.roughHeader, AirExchangeText.firmHeader, AirExchangeText.answerRowLabel, AirExchangeText.useRoughAnswer,
                     AirExchangeText.leaveOutRoughAnswer, "About 0.8 air changes an hour", "2.7 air changes an hour",
                     "About 0.8 air changes an hour (a rough answer)"] {
            XCTAssertTrue(labels.contains(text), text)
        }
    }

    func testTheTextsFollowTheVoice() {
        let texts = [AirExchangeText.roughHeader, AirExchangeText.firmHeader, AirExchangeText.answerRowLabel, AirExchangeText.riseAnswerLine,
                     AirExchangeText.firmFooterEmptyRoom, AirExchangeText.firmFooterSomeoneStayed, AirExchangeText.useRoughAnswer,
                     AirExchangeText.leaveOutRoughAnswer, "About 0.8 air changes an hour (a rough answer)"]
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), "no em dash: \(text)")
            XCTAssertFalse(text.contains("\u{2013}"), text)
            XCTAssertFalse(text.contains("!"), text)
            for word in ["please", "simply", "tracking", "frame", "coordinate", "relocalize", "features", "score", "points", "fit", "method",
                         "exact", "warning", "error"] {
                XCTAssertNil(text.lowercased().range(of: "\\b\(word)\\b", options: .regularExpression), "\(word) in: \(text)")
            }
        }
        // Buttons and headers are Title Case.
        for title in [AirExchangeText.roughHeader, AirExchangeText.firmHeader, AirExchangeText.useRoughAnswer, AirExchangeText.leaveOutRoughAnswer] {
            for word in title.split(separator: " ") where !["the", "a", "an", "of", "to"].contains(word) {
                XCTAssertTrue(word.first?.isUppercase ?? false, "\(word) in \(title)")
            }
        }
        XCTAssertEqual(AirExchangeText.riseAnswerLine.components(separatedBy: ". ").count, 2, "two short sentences, one footer line")
        XCTAssertTrue(AirExchangeText.riseAnswerLine.contains("off by half"), "how rough, in plain words")
    }
}
