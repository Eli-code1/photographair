import XCTest
@testable import IndoorAirMapperCore

/// Task b85j, fix round 1: the review's blockers and should-fix findings, and the owner's decisions of
/// 2026-11-06 (no CAiMIRA number on a screen when the new method has none; the risk from the new rate only with
/// outdoor-like incoming air). Every curve here is made up.
final class AirExchangeFixRound1Tests: XCTestCase {
    private let origin = AirExchangeSyntheticReadings.origin
    private let room40 = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)

    private func answer(rate: Double?, quality: AirExchangeResult.Quality, background: Double?, incoming: AirExchangeResult.IncomingAir,
                        reasons: [AirExchangeResult.Reason] = []) -> AirExchangeResult {
        var result = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        result.quality = quality
        result.reasons = reasons
        result.ratePerHour = rate
        result.backgroundPPM = background
        result.incomingAir = incoming
        result.stretch = DateInterval(start: origin, duration: 3 * 3600)
        return result
    }

    private func caimira(_ rate: Double, fits: Bool = true, risk: Double? = 2.5) -> CO2SessionAir.Estimate {
        CO2SessionAir.Estimate(volumeCubicMeters: 40, airChangesPerHour: [rate], litersPerSecond: [rate * 11], exhalationRate: 0.5,
                               rootMeanSquarePPM: 10, readingsUsed: 100, fitsTheReadings: fits, infectionRiskPercent: risk, exposedPeople: 1, modelVersion: "test")
    }

    private func finished(_ air: CO2SessionAir?, hoursIn: Double = 0) -> CO2Session {
        var session = CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: origin.addingTimeInterval(hoursIn * 3600),
                                 placement: .notPlaced(heightMeters: nil), notes: "")
        session.stoppedAt = session.startedAt.addingTimeInterval(3 * 3600)
        session.logReadAt = session.stoppedAt
        session.air = air
        return session
    }

    // MARK: Blocker 1: no CAiMIRA number on a screen when the new method has none

    /// The review's case: a short closed-house fall, the new method too little change, CAiMIRA's check passes
    /// with 0.1 an hour. The row and the page say the new method's reason, never CAiMIRA's number.
    func testNoRateFromTheNewMethodNeverShowsCAiMIRAsNumber() {
        let none = answer(rate: nil, quality: .none, background: nil, incoming: .unclear, reasons: [.tooLittleChange])
        let air = CO2SessionAir(peopleChanges: [.init(at: origin, people: 1)], estimate: caimira(0.1), exchange: none)
        let row = CO2SessionText.pastRowAirLine(finished(air), whyNot: nil)
        XCTAssertEqual(row, AirExchangeText.whyNoRate(none))
        XCTAssertFalse(row?.contains("air changes an hour") ?? true)
        XCTAssertEqual(AirExchangeText.choice(for: air), .noRate(AirExchangeText.whyNoRate(none) ?? ""))
        // A CAiMIRA doubt line isn't said either.
        var doubted = caimira(0.1, fits: false)
        doubted.levelsOffAtPPM = 1_070
        let withDoubt = CO2SessionAir(peopleChanges: [.init(at: origin, people: 1)], estimate: doubted, exchange: none)
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(withDoubt), whyNot: nil), AirExchangeText.whyNoRate(none))
    }

    func testEveryReasonHasCalmWordsForWhatToDoNextTime() {
        for reason in AirExchangeResult.Reason.allCases {
            let none = answer(rate: nil, quality: .none, background: nil, incoming: .unclear, reasons: [reason])
            let line = AirExchangeText.whyNoRate(none)
            XCTAssertNotNil(line, reason.rawValue)
            XCTAssertFalse(line?.contains("—") ?? true)
        }
        XCTAssertNil(AirExchangeText.whyNoRate(answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)))
    }

    func testTheChoiceOfAnswer() {
        let good = answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)
        XCTAssertEqual(AirExchangeText.choice(for: CO2SessionAir(peopleChanges: [], estimate: caimira(0.1), exchange: good)), .newAnswer(good))
        // A reading worked out before this build keeps what it said.
        XCTAssertEqual(AirExchangeText.choice(for: CO2SessionAir(peopleChanges: [], estimate: caimira(0.1))), .legacy)
    }

    // MARK: Blocker 2: an incoming air level the people and the breathing can't explain

    /// The review's case: the owner's Wed shape (0.25 an hour toward 975 ppm, 40 m3) with one person said to
    /// stay. One adult's breath at that rate is 1,314 ppm, so the incoming air would be -339 ppm: the people or the
    /// breathing don't fit. No level, not outdoor-like, rough, and the reason in the file.
    func testAnIncomingAirBelowOutdoorAirMeansThePeopleDoNotFit() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 31)
        let readings = synthetic.readings(minutes: 420, clean: AirExchangeSyntheticReadings.fall(background: 975, rate: 0.25, excess: 330))
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room40, peopleDuringFall: 1)
        XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 0.25, accuracy: 0.04)
        XCTAssertNil(result.backgroundPPM)
        XCTAssertEqual(result.incomingAir, .unclear)
        XCTAssertEqual(result.quality, .rough)
        XCTAssertTrue(result.reasons.contains(.breathingDoesNotFit), "\(result.reasons)")
        XCTAssertNil(AirExchangeText.incomingLine(result))
        XCTAssertEqual(AirExchangeText.detail(result), "A room's worth of air about every 4 hours.")
    }

    /// A sleeping adult (about 0.0027 L/s) in a 20 m3 room at 0.3 an hour with house air at 880: the derived level
    /// (with an adult at rest) is about 310 ppm, under outdoor air, so it isn't called outdoor-like. At the lowest
    /// breathing (0.002 L/s) it is about 1,300 ppm, which fits, so since task b86 (the re-review's M2) it is unclear
    /// rather than "breathing doesn't fit".
    func testASleeperInASmallRoomIsNotCalledOutdoorAir() throws {
        let sleeping = 0.0027 * 3.6e6 / (20 * 0.3)
        var synthetic = AirExchangeSyntheticReadings(seed: 32)
        let readings = synthetic.readings(minutes: 420, clean: AirExchangeSyntheticReadings.fall(background: 880 + sleeping, rate: 0.3, excess: 500))
        let small = AirExchangeScreening.Room(volumeCubicMeters: 20, people: 1, monitorNearPeople: false)
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: small, peopleDuringFall: 1)
        XCTAssertNotEqual(result.incomingAir, .outdoorLike)
        XCTAssertEqual(result.incomingAir, .unclear)
        XCTAssertFalse(result.reasons.contains(.breathingDoesNotFit), "\(result.reasons)")
    }

    // MARK: Finding 3: the Airflow panel follows the new answer

    func testTheAirflowPanelChoosesTheNewestReadingWithANewRate() {
        let good = answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)
        let none = answer(rate: nil, quality: .none, background: nil, incoming: .unclear, reasons: [.tooShort])
        let older = finished(CO2SessionAir(peopleChanges: [], exchange: good), hoursIn: 0)
        // Newer, CAiMIRA fits, the new method has no rate: not the answer.
        let newer = finished(CO2SessionAir(peopleChanges: [], estimate: caimira(0.1), exchange: none), hoursIn: 5)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [older, newer])?.id, older.id)
        // A reading saved before this build shows no number anywhere (fix round 2, N1), so it is never the answer.
        let legacy = finished(CO2SessionAir(peopleChanges: [], estimate: caimira(2.7)), hoursIn: 9)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [older, newer, legacy])?.id, older.id)
        // The new answer with CAiMIRA's check failing still counts.
        let goodButOff = finished(CO2SessionAir(peopleChanges: [], estimate: caimira(0.05, fits: false), exchange: good), hoursIn: 12)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [older, newer, legacy, goodButOff])?.id, goodButOff.id)
    }

    func testTheAnswersLinesAreTheSameEverywhere() {
        var good = answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)
        good.setAsides = [AirExchangeSetAside(start: origin, end: origin.addingTimeInterval(1_800), reason: .breathNearMonitor)]
        XCTAssertEqual(AirExchangeText.answerLines(good, readings: []), [
            "The air coming in held about 880 ppm of CO2, so most of it came from other rooms, not outdoors.",
            "A stretch when someone sat close to the sensor was left out.",
        ])
    }

    // MARK: Findings 4 and 5: the risk, and the CERN line only with it

    /// The risk needs the room's size: with no size, or a size of zero, the risk is left out and says why, instead of
    /// a number from a room of no volume.
    func testTheRiskIsLeftOutWithoutTheRoomsSize() {
        let air = CO2SessionAir(peopleChanges: [.init(at: origin, people: 3)])
        let good = answer(rate: 2.0, quality: .good, background: 430, incoming: .outdoorLike)
        for volume: Double? in [nil, 0, -5] {
            let result = CO2AirExchange.withRisk(good, air: air, volumeCubicMeters: volume)
            XCTAssertNil(result.infectionRiskPercent, "\(String(describing: volume))")
            XCTAssertEqual(result.riskLeftOut, .noRoomSize, "\(String(describing: volume))")
        }
        XCTAssertNotNil(CO2AirExchange.withRisk(good, air: air, volumeCubicMeters: 40).infectionRiskPercent, "the same answer with a size has a risk")
    }

    func testTheRiskUsesTheNewRateOnlyWithOutdoorLikeAir() throws {
        let air = CO2SessionAir(peopleChanges: [.init(at: origin, people: 3)])
        let outdoor = CO2AirExchange.withRisk(answer(rate: 2.0, quality: .good, background: 430, incoming: .outdoorLike), air: air, volumeCubicMeters: 40)
        let risk = try XCTUnwrap(outdoor.infectionRiskPercent)
        XCTAssertTrue(risk.isFinite && risk > 0)
        XCTAssertNil(outdoor.riskLeftOut)
        let house = CO2AirExchange.withRisk(answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir), air: air, volumeCubicMeters: 40)
        XCTAssertNil(house.infectionRiskPercent)
        XCTAssertEqual(house.riskLeftOut, .houseAir)
        let unclear = CO2AirExchange.withRisk(answer(rate: 0.3, quality: .rough, background: nil, incoming: .unclear), air: air, volumeCubicMeters: 40)
        XCTAssertEqual(unclear.riskLeftOut, .incomingAirUnclear)
        let none = CO2AirExchange.withRisk(answer(rate: nil, quality: .none, background: nil, incoming: .unclear), air: air, volumeCubicMeters: 40)
        XCTAssertEqual(none.riskLeftOut, .noRate)
        var cleaned = air
        cleaned.airCleanerRunning = true
        let cleaner = CO2AirExchange.withRisk(answer(rate: 2.0, quality: .good, background: 430, incoming: .outdoorLike), air: cleaned, volumeCubicMeters: 40)
        XCTAssertEqual(cleaner.riskLeftOut, .airCleaner)
        let nobody = CO2AirExchange.withRisk(answer(rate: 2.0, quality: .good, background: 430, incoming: .outdoorLike),
                                             air: CO2SessionAir(peopleChanges: [.init(at: origin, people: 0)]), volumeCubicMeters: 40)
        XCTAssertEqual(nobody.riskLeftOut, .nobodyInTheRoom)
    }

    /// The beta's risk: the new answer's when it has one, none with house air even when CAiMIRA computed one, and
    /// none for a reading saved before this build.
    func testTheRiskShownOnThePage() {
        var outdoor = answer(rate: 2.0, quality: .good, background: 430, incoming: .outdoorLike)
        outdoor.infectionRiskPercent = 1.5
        XCTAssertEqual(CO2AirExchange.riskPercent(of: CO2SessionAir(peopleChanges: [], estimate: caimira(0.5, risk: 4), exchange: outdoor)), 1.5)
        var house = answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)
        house.riskLeftOut = .houseAir
        XCTAssertNil(CO2AirExchange.riskPercent(of: CO2SessionAir(peopleChanges: [], estimate: caimira(0.1, risk: 4), exchange: house)))
        // Fix round 2, N1: none from CAiMIRA's own rate either.
        XCTAssertNil(CO2AirExchange.riskPercent(of: CO2SessionAir(peopleChanges: [], estimate: caimira(0.5, risk: 4))))
        XCTAssertNil(CO2AirExchange.riskPercent(of: CO2SessionAir(peopleChanges: [], estimate: caimira(0.5, fits: false, risk: nil))))
    }

    // MARK: Finding 6: the whole-reading fit stays off the screen

    /// People throughout and no fall to read: the whole-reading fit is worked out for the file, but it is never
    /// the answer.
    func testTheWholeReadingFitIsNeverTheAnswer() throws {
        let volume = 35.0
        let source = 2 * PersilyGeneration.adultAtHome * 3.6e6 / volume
        var synthetic = AirExchangeSyntheticReadings(seed: 33)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let level: Double = 880 + source / 0.5
        var readings: [CO2Reading] = []
        for minute in 0..<240 {
            let clean: Double = level + (950 - level) * exp(-0.5 * Double(minute) / 60)
            let ppm = Int(synthetic.noisy(clean))
            let celsius: Double = 21 + Double(minute % 2) * 0.1
            readings.append(CO2Reading(time: start.addingTimeInterval(Double(minute) * 60), co2PPM: ppm, temperatureCelsius: celsius,
                                       humidityPercent: 40, pressureHPa: 1000, sensorID: "s", source: .history))
        }
        let minutes = CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(240 * 60), sensorID: "s", readings: readings)
        var session = CO2Session(roomID: UUID(), sensorID: "s", purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
        session.stoppedAt = start.addingTimeInterval(240 * 60)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        let result = CO2AirExchange.result(session: session, minutes: minutes, air: air, volumeCubicMeters: volume, placement: nil)
        XCTAssertFalse(result.hasRate)
        XCTAssertEqual(result.method, .fallAfterEveryoneLeft)
        XCTAssertEqual(try XCTUnwrap(result.wholeReadingFit?.ratePerHour), 0.5, accuracy: 0.1, "kept for the file")
    }

    // MARK: Finding 7: a later build's values don't cost the file

    func testUnknownValuesFromALaterBuildStillLoad() throws {
        var result = answer(rate: 0.3, quality: .rough, background: 880, incoming: .houseAir, reasons: [.smallExcess])
        result.setAsides = [AirExchangeSetAside(start: origin, end: origin.addingTimeInterval(600), reason: .missingReadings)]
        result.placement = MonitorPlacementCheck(heightAboveFloorMeters: 0.6, nearestSeatOrBedMeters: 0.3, nearestWindowOrDoorMeters: 2,
                                                 nearestSupplyVentMeters: nil, verdict: .advice([.fartherFromSeatOrBed]), monitorNearPeople: true)
        result.riskLeftOut = .houseAir
        let air = CO2SessionAir(peopleChanges: [.init(at: origin, people: 1)], exchange: result)
        var text = String(decoding: try JSONCoding.encoder().encode(CO2SessionsDocument(sessions: [finished(air)])), as: UTF8.self)
        for (old, new) in [("\"smallExcess\"", "\"somethingNew\""), ("\"rough\"", "\"sortOf\""), ("\"houseAir\"", "\"neighboursAir\""),
                           ("\"missingReadings\"", "\"somethingElse\""), ("\"fallAfterEveryoneLeft\"", "\"newFit\""),
                           ("\"fartherFromSeatOrBed\"", "\"turnItRound\"")] {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(text.utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        let loaded = try CO2SessionsFile.load(from: folder)
        let back = try XCTUnwrap(loaded.first?.air?.exchange)
        XCTAssertEqual(back.reasons, [.unknown])
        XCTAssertEqual(back.quality, .unknown)
        XCTAssertFalse(back.hasRate, "an unknown quality isn't shown as a rate")
        XCTAssertEqual(back.incomingAir, .unknown)
        XCTAssertEqual(back.method, .unknown)
        XCTAssertEqual(back.setAsides.first?.reason, .unknown)
        XCTAssertEqual(back.placement?.verdict, .advice([.unknown]))
        XCTAssertNil(AirExchangeText.placementLine(.unknown))
        XCTAssertNil(AirExchangeText.incomingLine(back))
        // A verdict of a kind this build doesn't know.
        let verdictText = text.replacingOccurrences(of: "\"advice\"", with: "\"elsewhere\"")
        try Data(verdictText.utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        XCTAssertEqual(try CO2SessionsFile.load(from: folder).first?.air?.exchange?.placement?.verdict, .unknown)
    }

    /// Note 13: the real save path (ISO dates, whole seconds) with a placement and set-asides.
    func testTheResultSurvivesTheAppsOwnFile() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 34)
        let readings = synthetic.readings(minutes: 330, clean: { minute in
            let fall = 880 + 500 * exp(-0.4 * minute / 60)
            return (120..<129).contains(minute) ? fall + 15 * (minute - 120) : fall
        })
        var result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room40)
        result.placement = MonitorPlacementCheck(heightAboveFloorMeters: 0.6, nearestSeatOrBedMeters: 0.3, nearestWindowOrDoorMeters: 2,
                                                 nearestSupplyVentMeters: nil, verdict: .advice([.fartherFromSeatOrBed, .raiseToHeadHeight]), monitorNearPeople: true)
        XCTAssertFalse(result.setAsides.isEmpty)
        let back = try JSONCoding.decoder().decode(AirExchangeResult.self, from: JSONCoding.encoder().encode(result))
        XCTAssertEqual(back, result)
    }

    // MARK: Finding 11: the breath rule decides the rate

    /// A plume laid over a real closed-house fall (0.25 an hour, seven hours, the plume in its second hour). With
    /// the screen the rate holds; without it (no room size, so the breath rule can't run) the plume moves it.
    func testBreathNearTheMonitorWouldMoveTheRate() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 35)
        let readings = synthetic.readings(minutes: 420, clean: { minute in
            let fall = 880 + 450 * exp(-0.25 * minute / 60)
            switch minute {
            case 80..<89: return fall + 15 * (minute - 80)
            case 89..<109: return fall + 135 - 135 * (minute - 89) / 20
            default: return fall
            }
        })
        let screened = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room40)
        XCTAssertTrue(screened.setAsides.contains { $0.reason == .breathNearMonitor })
        XCTAssertEqual(try XCTUnwrap(screened.ratePerHour), 0.25, accuracy: 0.25 * 0.15)
        let unscreened = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil,
                                                    room: AirExchangeScreening.Room(volumeCubicMeters: nil, people: 1, monitorNearPeople: false))
        XCTAssertFalse(unscreened.setAsides.contains { $0.reason == .breathNearMonitor })
        print("B85J breath over a fall: screened \(String(describing: screened.ratePerHour)) \(screened.reasons), unscreened \(String(describing: unscreened.ratePerHour)) \(unscreened.reasons)")
        let moved = unscreened.ratePerHour.map { abs($0 - (screened.ratePerHour ?? 0)) > 0.25 * 0.05 } ?? true
        XCTAssertTrue(moved || unscreened.quality != screened.quality, "unscreened \(String(describing: unscreened.ratePerHour)) \(unscreened.reasons)")
    }

    // MARK: Notes

    /// Note 9: the settle is never under 15 minutes, so a cloud not yet mixed doesn't shorten it to a few.
    func testTheSettleIsNeverUnderFifteenMinutes() {
        var synthetic = AirExchangeSyntheticReadings(seed: 36)
        let fast = AirExchangeMethod.estimate(readings: synthetic.readings(minutes: 150, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 5, excess: 1_500)),
                                              emptyFrom: origin, emptyUntil: nil, room: room40)
        XCTAssertEqual(fast.settleSkipMinutes, 15)
    }

    /// Note 10: a systematic bend of the means well past their own noise is a poor fit, though it is under
    /// three times the minute noise.
    func testAPoorFitIsJudgedOnTheMeansOwnNoise() {
        var synthetic = AirExchangeSyntheticReadings(seed: 37)
        // Minute noise about 12 ppm; a wave of 40 ppm on the fall, a five-minute mean's noise about 5.
        let readings = synthetic.readings(minutes: 330, clean: { minute in 880 + 600 * exp(-0.4 * minute / 60) + 40 * sin(minute / 15) })
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room40)
        XCTAssertEqual(result.reasons.first, .poorFit, "\(result.reasons) rms \(String(describing: result.fit?.rootMeanSquarePPM)) noise \(String(describing: result.minuteNoisePPM))")
    }

    /// Note 17: carried outdoors with no lost reading, the cold and the outdoor-like CO2 are enough.
    func testTheMonitorOutdoorsWithNoLostReading() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 38)
        let readings = synthetic.readings(minutes: 300, missing: 0, clean: { minute in (120..<140).contains(minute) ? 420 : 880 },
                                          temperature: { minute in
                                              switch minute {
                                              case ..<120: return 19.5
                                              case 120..<140: return max(19.5 - (minute - 119) * 1.5, 13.5)
                                              default: return min(13.5 + (minute - 140) * 0.1, 19.5)
                                              }
                                          })
        XCTAssertTrue(AirExchangeScreening.setAsides(readings, room: room40).contains { $0.reason == .monitorOutdoors })
    }

    /// Note 16: a supply vent counts from its nearest edge (its centre less half its longer side).
    func testASupplyVentCountsFromItsEdge() throws {
        let date = Date(timeIntervalSince1970: 0)
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let grille = HVACAnnotation(type: .supply, transform: try SpatialTransform(translation: SIMD3(2, 2.3, 3.95)), widthMeters: 0.6, heightMeters: 0.2,
                                    detectionMethod: .manual, userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance)
        let check = MonitorPlacementCheck.check(position: CodableVector3(x: 2, y: 1.2, z: 3.95), statedHeightMeters: 1.2, geometry: nil, vents: [grille])
        XCTAssertEqual(try XCTUnwrap(check.nearestSupplyVentMeters), 1.1 - 0.3, accuracy: 0.001)
        XCTAssertEqual(check.verdict, .advice([.fartherFromSupplyVent]))
    }

    /// Note 14: the new answer goes stale when the room's size moves under it.
    func testTheNewAnswerGoesStaleWithTheRoomSize() {
        var good = answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)
        good.volumeCubicMeters = 40
        let air = CO2SessionAir(peopleChanges: [], exchange: good)
        XCTAssertFalse(CO2AirExchange.roomSizeChanged(air: air, volumeCubicMeters: 40))
        XCTAssertTrue(CO2AirExchange.roomSizeChanged(air: air, volumeCubicMeters: 48))
        // A reading saved before this build: CAiMIRA's saved size, as before.
        XCTAssertTrue(CO2AirExchange.roomSizeChanged(air: CO2SessionAir(peopleChanges: [], estimate: caimira(1)), volumeCubicMeters: 48))
    }
}
