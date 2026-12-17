import XCTest
@testable import IndoorAirMapperCore

/// Task 89: every CO2 reading of a room comes from a guided session. Each flag with a crafted
/// series, the kept minutes, the quality line, the file of the sessions.
final class CO2SessionTests: XCTestCase {
    static let start = Date(timeIntervalSince1970: 1_792_000_000)
    static let sensor = "Aranet4 12345"

    /// A steady room: the CO2 wanders a little so no five readings in a row are the same.
    static func steady(_ minute: Int) -> (co2: Int, temperature: Double, humidity: Double, pressure: Double) {
        (600 + (minute % 4) * 3, 21.5, 45, 1010.2)
    }

    /// One reading a minute, 30 seconds into each minute, from `values`; nil leaves the minute out.
    static func series(minutes: Int, sessionID: UUID? = nil, _ values: (Int) -> (co2: Int, temperature: Double, humidity: Double, pressure: Double)? = steady) -> [CO2Reading] {
        (0..<minutes).compactMap { minute in
            guard let value = values(minute) else { return nil }
            return CO2Reading(
                time: start.addingTimeInterval(Double(minute * 60 + 30)), co2PPM: value.co2, temperatureCelsius: value.temperature,
                humidityPercent: value.humidity, pressureHPa: value.pressure, sensorID: sensor, source: .history,
                session: sessionID.map(CO2ReadingSession.session) ?? .none
            )
        }
    }

    static func minutes(_ readings: [CO2Reading], minutes count: Int) -> [CO2SessionMinute] {
        CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(Double(count * 60)), sensorID: sensor, readings: readings)
    }

    private func flagged(_ minutes: [CO2SessionMinute], _ flag: CO2MinuteFlag) -> [Int] {
        minutes.filter { $0.flags.contains(flag) }.map(\.index)
    }

    // MARK: The constants

    func testTheStartingValuesOfTheFieldProtocol() {
        XCTAssertEqual(CO2SessionRules.settleMinutes, 5)
        XCTAssertEqual(CO2SessionRules.expectedIntervalSeconds, 60)
        XCTAssertEqual(CO2SessionRules.stuckReadingsInARow, 5)
        XCTAssertEqual(CO2SessionRules.movedTemperatureStepCelsius, 2)
        XCTAssertEqual(CO2SessionRules.movedTemperatureWithinMinutes, 10)
        XCTAssertEqual(CO2SessionRules.movedPressureStepHPa, 1.5)
        XCTAssertEqual(CO2SessionRules.movedPressureWithinMinutes, 5)
        XCTAssertEqual(CO2SessionRules.breathRisePPM, 150)
        XCTAssertEqual(CO2SessionRules.breathRiseWithinMinutes, 3)
        XCTAssertEqual(CO2SessionRules.breathFallsBackWithinMinutes, 10)
        XCTAssertEqual(CO2SessionRules.breathFallsBackToPPM, 50)
    }

    func testTheFourPurposesAreNamedAndOnlyTheSpotReadingIsOffered() {
        XCTAssertEqual(CO2SessionPurpose.allCases.map(\.rawValue), ["spot-reading", "colocation", "screen", "decay"])
        XCTAssertEqual(CO2SessionPurpose.offered, [.spotReading])
    }

    // MARK: Settling and the kept minutes

    func testASteadySessionKeepsEveryMinuteAfterTheSettle() {
        let minutes = Self.minutes(Self.series(minutes: 20), minutes: 20)
        XCTAssertEqual(minutes.count, 20)
        XCTAssertEqual(flagged(minutes, .settling), [0, 1, 2, 3, 4])
        XCTAssertEqual(minutes.filter(\.isKept).map(\.index), Array(5..<20))
        XCTAssertTrue(minutes.allSatisfy { $0.flags.subtracting([.settling]).isEmpty })
    }

    func testReadingsOutsideStartAndStopAndOfAnotherSensorAreNotPartOfTheSession() {
        var readings = Self.series(minutes: 10)
        readings.append(CO2Reading(time: Self.start.addingTimeInterval(-30), co2PPM: 900, temperatureCelsius: 30, humidityPercent: 60, pressureHPa: 1000, sensorID: Self.sensor, source: .history))
        readings.append(CO2Reading(time: Self.start.addingTimeInterval(600 + 30), co2PPM: 900, temperatureCelsius: 30, humidityPercent: 60, pressureHPa: 1000, sensorID: Self.sensor, source: .history))
        readings.append(CO2Reading(time: Self.start.addingTimeInterval(7 * 60 + 40), co2PPM: 2000, temperatureCelsius: 30, humidityPercent: 60, pressureHPa: 1000, sensorID: "Aranet4 99999", source: .history))
        let minutes = Self.minutes(readings, minutes: 10)
        XCTAssertEqual(minutes.count, 10)
        XCTAssertEqual(minutes.filter(\.isKept).map(\.index), Array(5..<10))
        XCTAssertEqual(CO2SessionRules.sessionReadings(start: Self.start, stop: Self.start.addingTimeInterval(600), sensorID: Self.sensor, readings: readings).count, 10)
    }

    func testTheLogWinsOverTheSameReadingSeenInPassing() {
        var readings = Self.series(minutes: 8)
        var live = readings[6]
        live.time = live.time.addingTimeInterval(4)
        live.source = .live
        live.co2PPM = 999
        readings.append(live)
        let minutes = Self.minutes(readings, minutes: 8)
        XCTAssertEqual(minutes[6].reading?.source, .history)
        XCTAssertEqual(minutes[6].reading?.co2PPM, readings[6].co2PPM)
    }

    func testTheLogsReadingIsTheMinutesReadingEvenWhenOneSeenInPassingCameFirst() {
        var readings = Self.series(minutes: 8)
        var live = readings[6]
        live.time = live.time.addingTimeInterval(-30)
        live.source = .live
        live.co2PPM = 999
        readings.insert(live, at: 0)
        let minutes = Self.minutes(readings, minutes: 8)
        XCTAssertEqual(minutes[6].reading?.source, .history)
        XCTAssertEqual(minutes[6].reading?.co2PPM, readings[7].co2PPM)
    }

    // MARK: Gap

    func testAMissingMinuteIsAGap() {
        let minutes = Self.minutes(Self.series(minutes: 12) { $0 == 8 || $0 == 2 ? nil : Self.steady($0) }, minutes: 12)
        XCTAssertEqual(flagged(minutes, .gap), [2, 8])
        XCTAssertFalse(minutes[8].isKept)
        XCTAssertNil(minutes[8].reading)
    }

    // MARK: Stuck

    func testFiveReadingsInARowWithTheSameCO2TemperatureAndHumidityAreStuck() {
        let minutes = Self.minutes(Self.series(minutes: 20) { $0 >= 9 && $0 <= 13 ? (640, 21.5, 45, 1010.2) : Self.steady($0) }, minutes: 20)
        XCTAssertEqual(flagged(minutes, .stuck), [9, 10, 11, 12, 13])
    }

    func testFourTheSameAreNotStuckAndAChangeInHumidityBreaksTheRun() {
        let four = Self.minutes(Self.series(minutes: 20) { $0 >= 9 && $0 <= 12 ? (640, 21.5, 45, 1010.2) : Self.steady($0) }, minutes: 20)
        XCTAssertEqual(flagged(four, .stuck), [])
        let humid = Self.minutes(Self.series(minutes: 20) { $0 >= 9 && $0 <= 13 ? (640, 21.5, $0 == 11 ? 46 : 45, 1010.2) : Self.steady($0) }, minutes: 20)
        XCTAssertEqual(flagged(humid, .stuck), [])
    }

    func testAGapBreaksAStuckRun() {
        let minutes = Self.minutes(Self.series(minutes: 20) { minute in
            if minute == 11 { return nil }
            return minute >= 9 && minute <= 13 ? (640, 21.5, 45, 1010.2) : Self.steady(minute)
        }, minutes: 20)
        XCTAssertEqual(flagged(minutes, .stuck), [])
    }

    // MARK: Moved

    func testATemperatureStepOfTwoDegreesWithinTenMinutesIsMoved() {
        // Into a backpack at minute 12: 21.5 C, then 23.5 C by minute 15.
        let minutes = Self.minutes(Self.series(minutes: 30) { minute in
            var value = Self.steady(minute)
            if minute >= 12 { value.temperature = 21.5 + min(2.0, Double(minute - 11) * 0.7) }
            return value
        }, minutes: 30)
        let moved = flagged(minutes, .moved)
        XCTAssertTrue(moved.contains(11), "the stretch starts at the reading before the step: \(moved)")
        XCTAssertTrue(moved.contains(14), "\(moved)")
        XCTAssertFalse(moved.contains(8), "\(moved)")
        XCTAssertFalse(moved.contains(29), "a steady warmer stretch long after the step is not moved: \(moved)")
    }

    func testASlowDriftOfTwoDegreesOverMoreThanTenMinutesIsNotMoved() {
        let minutes = Self.minutes(Self.series(minutes: 40) { minute in
            var value = Self.steady(minute)
            value.temperature = 20 + Double(minute) * 0.15
            return value
        }, minutes: 40)
        XCTAssertEqual(flagged(minutes, .moved), [])
    }

    func testAStepJustUnderTwoDegreesIsNotMoved() {
        let minutes = Self.minutes(Self.series(minutes: 20) { minute in
            var value = Self.steady(minute)
            if minute >= 10 { value.temperature = 23.45 }
            return value
        }, minutes: 20)
        XCTAssertEqual(flagged(minutes, .moved), [])
    }

    func testAPressureStepOfOneAndAHalfWithinFiveMinutesIsMoved() {
        // Carried up a floor: pressure falls 1.6 hPa over two minutes.
        let minutes = Self.minutes(Self.series(minutes: 25) { minute in
            var value = Self.steady(minute)
            if minute >= 14 { value.pressure = 1010.2 - min(1.6, Double(minute - 13) * 0.8) }
            return value
        }, minutes: 25)
        let moved = flagged(minutes, .moved)
        XCTAssertTrue(moved.contains(13) && moved.contains(15), "\(moved)")
        XCTAssertFalse(moved.contains(20), "\(moved)")
    }

    func testAPressureDriftOverMoreThanFiveMinutesIsWeatherNotMoved() {
        let minutes = Self.minutes(Self.series(minutes: 30) { minute in
            var value = Self.steady(minute)
            value.pressure = 1010.2 - Double(minute) * 0.2
            return value
        }, minutes: 30)
        XCTAssertEqual(flagged(minutes, .moved), [])
    }

    // MARK: Breath

    func testASpikeOfOneHundredFiftyThatFallsBackWithinTenMinutesIsBreath() {
        // Someone breathes on the sensor at minute 12; back by minute 17.
        let spike = [12: 780, 13: 760, 14: 700, 15: 660, 16: 640]
        let minutes = Self.minutes(Self.series(minutes: 30) { minute in
            var value = Self.steady(minute)
            if let co2 = spike[minute] { value.co2 = co2 }
            return value
        }, minutes: 30)
        XCTAssertEqual(flagged(minutes, .breath), [12, 13, 14, 15])
        XCTAssertTrue(minutes[16].isKept, "640 is within 50 of the 600s before the spike")
        XCTAssertTrue(minutes[11].isKept)
    }

    func testARiseThatStaysIsTheRoomNotBreath() {
        // A class comes in at minute 10 and stays.
        let minutes = Self.minutes(Self.series(minutes: 30) { minute in
            var value = Self.steady(minute)
            if minute >= 10 { value.co2 = 600 + min(400, (minute - 9) * 80) }
            return value
        }, minutes: 30)
        XCTAssertEqual(flagged(minutes, .breath), [])
    }

    func testASlowRiseOfOneHundredFiftyOverMoreThanThreeMinutesIsNotBreath() {
        let rise = [10: 640, 11: 680, 12: 720, 13: 760, 14: 700, 15: 620]
        let minutes = Self.minutes(Self.series(minutes: 25) { minute in
            var value = Self.steady(minute)
            if let co2 = rise[minute] { value.co2 = co2 }
            return value
        }, minutes: 25)
        XCTAssertEqual(flagged(minutes, .breath), [])
    }

    // MARK: The quality

    func testTheQualityCountsFlaggedMinutesOnceAndEachReason() {
        // 130 minutes: 5 settling; moved over 5 minutes (60..64); breath 2 (100, 101); 118 kept.
        let readings = Self.series(minutes: 130) { minute in
            var value = Self.steady(minute)
            if minute >= 61 && minute <= 64 { value.temperature = 24 }
            if minute == 100 || minute == 101 { value.co2 = 800 }
            return value
        }
        let minutes = Self.minutes(readings, minutes: 130)
        let quality = CO2SessionQuality(minutes)
        XCTAssertEqual(quality.minutesRun, 130)
        XCTAssertEqual(quality.settling, 5)
        XCTAssertEqual(flagged(minutes, .moved), [60, 61, 62, 63, 64, 65])
        XCTAssertEqual(quality.moved, 6)
        XCTAssertEqual(quality.breath, 2)
        XCTAssertEqual(quality.flagged, 8)
        XCTAssertEqual(quality.kept, 117)
        XCTAssertEqual(CO2SessionText.qualityLine(quality), "2 h 10 min, 117 minutes kept, 8 flagged: moved 6, breath 2")
    }

    func testAMinuteWithTwoReasonsIsFlaggedOnce() {
        let readings = Self.series(minutes: 20) { minute in
            var value = Self.steady(minute)
            if minute >= 12 { value.temperature = 24 }
            if minute >= 12 && minute <= 16 { value = (640, 24, 45, 1010.2) }
            return value
        }
        let minutes = Self.minutes(readings, minutes: 20)
        XCTAssertEqual(flagged(minutes, .stuck), [12, 13, 14, 15, 16])
        XCTAssertEqual(flagged(minutes, .moved), [11, 12])
        let quality = CO2SessionQuality(minutes)
        XCTAssertEqual(quality.flagged, 6, "minute 12 is stuck and moved, and counts once")
        XCTAssertGreaterThan(quality.stuck + quality.moved, quality.flagged)
        XCTAssertEqual(quality.kept + quality.flagged + quality.settling, 20)
    }

    func testTheQualityLineReadsPlainly() {
        XCTAssertEqual(CO2SessionText.qualityLine(CO2SessionQuality(minutesRun: 45, settling: 5, kept: 40, flagged: 0, stuck: 0, moved: 0, breath: 0, gap: 0)), "45 min, 40 minutes kept, none flagged")
        XCTAssertEqual(CO2SessionText.qualityLine(CO2SessionQuality(minutesRun: 60, settling: 5, kept: 1, flagged: 54, stuck: 50, moved: 0, breath: 0, gap: 4)), "1 h, 1 minute kept, 54 flagged: stuck 50, missing 4")
        XCTAssertEqual(CO2SessionText.qualityLine(CO2SessionQuality(minutesRun: 3, settling: 3, kept: 0, flagged: 0, stuck: 0, moved: 0, breath: 0, gap: 0)), "3 min, no minutes kept yet: a reading needs 5 minutes to settle")
    }

    func testAShortSessionIsAllSettling() {
        let minutes = Self.minutes(Self.series(minutes: 3), minutes: 3)
        XCTAssertEqual(minutes.count, 3)
        XCTAssertEqual(CO2SessionQuality(minutes).kept, 0)
    }

    // MARK: The file of the sessions

    func testTheSessionsFileReadsBackAndIsSorted() throws {
        let room = UUID()
        let first = CO2Session(roomID: room, sensorID: Self.sensor, purpose: .spotReading, startedAt: Self.start, placement: CO2SensorPlacement(position: CodableVector3(x: 1, y: 0.8, z: -2), heightMeters: 1.1), notes: "by the window")
        var second = CO2Session(roomID: room, sensorID: Self.sensor, purpose: .spotReading, startedAt: Self.start.addingTimeInterval(9000), placement: .notPlaced(heightMeters: nil), notes: "")
        second.stoppedAt = Self.start.addingTimeInterval(9600)
        second.logReadAt = Self.start.addingTimeInterval(9610)
        second.quality = CO2SessionQuality(minutesRun: 10, settling: 5, kept: 5, flagged: 0, stuck: 0, moved: 0, breath: 0, gap: 0)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("co2-sessions-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(try CO2SessionsFile.load(from: folder), [])
        try CO2SessionsFile.save([second, first], to: folder)
        let loaded = try CO2SessionsFile.load(from: folder)
        XCTAssertEqual(loaded, [first, second])
        XCTAssertTrue(loaded[0].isRunning)
        XCTAssertFalse(loaded[1].isRunning)
        let text = try String(contentsOf: folder.appendingPathComponent("co2-sessions.json"), encoding: .utf8)
        XCTAssertTrue(text.contains("\"purpose\" : \"spot-reading\""), text)
        XCTAssertTrue(text.contains("\"schemaVersion\" : 1"), text)
        XCTAssertTrue(text.contains("\"heightMeters\" : 1.1"), text)
    }

    /// Review of task 99: a camera placement that isn't a number (NaN, infinite) is "not placed" where it is made, so
    /// the sessions file can always be saved (the encoder refuses NaN, and one such session would stop every later save).
    func testAPlacementThatIsNotANumberIsNotPlacedAndTheFileSaves() throws {
        let notANumber = CO2SensorPlacement(position: CodableVector3(x: .nan, y: 1, z: 0), heightMeters: 1.1)
        XCTAssertFalse(notANumber.isPlaced)
        XCTAssertEqual(notANumber.heightMeters, 1.1, "the height typed stays")
        XCTAssertFalse(CO2SensorPlacement(position: CodableVector3(x: 0, y: .infinity, z: 0), heightMeters: nil).isPlaced)
        XCTAssertNil(CO2SensorPlacement(position: nil, heightMeters: .nan).heightMeters)
        XCTAssertTrue(CO2SensorPlacement(position: CodableVector3(x: 0, y: 1, z: 0), heightMeters: nil).isPlaced)

        let session = CO2Session(roomID: UUID(), sensorID: "Aranet4 1A2B3", purpose: .spotReading, startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                 placement: notANumber, notes: "")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("co2-sessions-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try CO2SessionsFile.save([session], to: folder)
        let loaded = try XCTUnwrap(try CO2SessionsFile.load(from: folder).first)
        XCTAssertFalse(loaded.placement.isPlaced, "it reads back not placed")
        XCTAssertEqual(loaded.placement.heightMeters, 1.1)
    }

    func testAFutureSessionsFileIsHeldInPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("co2-sessions-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(CO2SessionsFile.fileName)
        let future = Data(#"{"schemaVersion":2,"sessions":[],"newField":42}"#.utf8)
        try future.write(to: file)

        XCTAssertThrowsError(try CO2SessionsFile.load(from: folder)) {
            XCTAssertEqual($0 as? PersistenceError, .unsupportedSchemaVersion(found: 2, file: CO2SessionsFile.fileName))
            XCTAssertEqual(CO2SessionsFile.failure(of: $0), .notOpenedJustNow)
        }
        XCTAssertEqual(try Data(contentsOf: file), future)
    }

    /// Keep the existing workflow labels. A fitted background cannot prove outdoor supply.
    func testTheScreensSayAirExchangeAndFreshAirOnlyForOutdoorAir() {
        XCTAssertEqual(CO2SessionText.airSection, "Air exchange")
        XCTAssertEqual(CO2SessionText.workOutAir, "Work Out the Air Exchange")
        XCTAssertEqual(CO2SessionText.workingOutAir, "Working out the air exchange")
        XCTAssertEqual(CO2SessionText.freshAirTapToWorkOut, "Air exchange: tap to work it out")
        XCTAssertEqual(CO2SessionText.airNotWorkedOut, "The air exchange couldn't be worked out this time: check the people and times, then try again.")
        XCTAssertEqual(CO2SessionText.airNeedsPeople, "Add at least one person: the air exchange estimate needs someone breathing in the room.")
        XCTAssertTrue(CO2SessionText.betaOurVersion.hasPrefix("PhotographAir uses its own Swift version of the model with the CO2 dilution estimate."))
        XCTAssertTrue(CO2SessionText.betaOurVersion.contains("The model assumes outdoor air when the estimated background is near outdoor levels."))
        XCTAssertTrue(CO2SessionText.betaOurVersion.contains("The reading can't confirm that assumption."))
        XCTAssertTrue(CO2SessionText.betaNotSafety.contains("like more fresh air"), "outdoor air is meant there")
        // Build 105: the estimate's footer repeats the "low number" line beside the band, which uses the outdoor-air assumption.
        let shown = CO2SessionText.allTexts.filter { $0 != CO2SessionText.betaNotSafety && $0 != CO2SessionText.estimateFooter && $0 != CO2SessionText.airDetail(airChangesPerHour: 2.7) }
            + CO2StopWarning.allTexts + [AirExchangeText.legacyLine, AirExchangeText.legacyRowLine]
        for text in shown {
            XCTAssertFalse(text.lowercased().contains("fresh air"), text)
        }
    }

    func testTheWordsOfThePageAreCalmAndSayWhatCO2Shows() {
        XCTAssertEqual(CO2SessionText.rowTitle, "CO2")
        XCTAssertEqual(CO2SessionText.pageLine, "CO2 shows how breath builds up and clears in the room. It doesn't show where viruses are.")
        for text in CO2SessionText.allTexts {
            for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "please", "!", "\u{2014}", "\u{2013}", "simply", "bluetooth"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(text) has \(word)")
            }
        }
    }

    func testTheRowValue() {
        XCTAssertEqual(CO2SessionText.rowValue(sessions: 0, running: false), "None yet")
        XCTAssertEqual(CO2SessionText.rowValue(sessions: 1, running: true), "Reading now")
        XCTAssertEqual(CO2SessionText.rowValue(sessions: 1, running: false), "1 reading")
        XCTAssertEqual(CO2SessionText.rowValue(sessions: 3, running: false), "3 readings")
    }
}
