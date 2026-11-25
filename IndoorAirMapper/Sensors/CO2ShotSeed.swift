#if DEBUG
import Foundation
import IndoorAirMapperCore

/// UI tests only (`-uiTestingCO2Seed` with a name): made-up readings for the pictures of the CO2 screens,
/// each case of the design review in a store without files. Nothing here comes from a real room.
@MainActor enum CO2ShotSeed {
    static let argument = "-uiTestingCO2Seed"
    /// The demo rooms all have a size, so this stands for a room with no scan.
    static let noRoomSizeArgument = "-uiTestingCO2NoRoomSize"
    private static let sensorID = "Aranet4 12345"

    struct Seed {
        var sessions: [CO2Session]
        var readings: [CO2Reading]
        var openingLog: OpeningStateLog
    }

    private static var name: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// Each room gets its seed once, the first time it opens.
    private static var roomsSeeded: Set<UUID> = []

    static func seed(roomID: UUID) -> Seed? {
        guard let name, !roomsSeeded.contains(roomID) else { return nil }
        roomsSeeded.insert(roomID)
        var builder = Builder(roomID: roomID)
        switch name {
        case "past": builder.addPast()
        case "exchange": builder.addNewAnswers()
        case "rough": builder.addRoughAnswer()
        case "falls": builder.addFalls()
        case "people": builder.addPeopleQuestion()
        case "logs": builder.addLogCases()
        case "started": builder.addRunning(minutesAgo: 1, lastReadingMinutesAgo: 0)
        case "ten": builder.addRunning(minutesAgo: 12, lastReadingMinutesAgo: 0)
        case "away": builder.addRunning(minutesAgo: 130, lastReadingMinutesAgo: 40)
        // Build 84: left running for 90 hours, past the sensor's 84, so it stops by itself as the room opens.
        case "autostop": builder.addRunning(minutesAgo: 90 * 60, lastReadingMinutesAgo: 90 * 60 - 120)
        default: return nil
        }
        return Seed(sessions: builder.sessions, readings: builder.readings, openingLog: builder.log)
    }

    static func saveLog(_ log: OpeningStateLog, projectID: UUID, store: any ProjectStoring) async throws {
        guard !log.entries.isEmpty, let logs = OpeningStateLogStorage.logStore(for: store) else { return }
        try await logs.saveOpeningStateLog(log, projectID: projectID)
    }

    private struct Builder {
        let roomID: UUID
        var sessions: [CO2Session] = []
        var readings: [CO2Reading] = []
        var log: OpeningStateLog

        init(roomID: UUID) {
            self.roomID = roomID
            log = OpeningStateLog(roomID: roomID)
        }

        private static func makeReading(_ session: CO2Session, minute: Int, ppm: Int) -> CO2Reading {
            var reading = CO2Reading(time: session.startedAt.addingTimeInterval(Double(minute) * 60), co2PPM: ppm, temperatureCelsius: 21.4 + Double(minute % 4) * 0.1,
                                     humidityPercent: 40 + Double(minute % 5) * 0.2, pressureHPa: 1010 + Double(minute % 3) * 0.1, sensorID: sensorID, source: .history)
            reading.session = .session(session.id)
            return reading
        }

        private static func estimate(_ airChanges: [Double], _ litersPerSecond: [Double], fits: Bool = true, risk: Double? = 2.4) -> CO2SessionAir.Estimate {
            let riskField = risk.map { ",\"infectionRiskPercent\":\($0)" } ?? ""
            let json = """
            {"volumeCubicMeters":144,"airChangesPerHour":\(airChanges),"litersPerSecond":\(litersPerSecond),"exhalationRate":0.55,"rootMeanSquarePPM":18,
            "readingsUsed":55,"fitsTheReadings":\(fits),"exposedPeople":19,"modelVersion":"\(CO2AirRules.modelVersion)"\(riskField)}
            """
            // Only ever these made-up numbers, so a failure here is a mistake in this file.
            return try! JSONDecoder().decode(CO2SessionAir.Estimate.self, from: Data(json.utf8))
        }

        /// A finished reading `hoursAgo` back. With `workOutIn`, the new fresh air method works its answer out from
        /// these very readings in a room of that size, as Work Out would (task b85j).
        private mutating func addFinished(hoursAgo: Double, minutes run: Int, notes: String = "", skip: Range<Int>? = nil, ppm: (Int) -> Int,
                                          workOutIn volume: Double? = nil, air: (CO2Session) -> CO2SessionAir? = { _ in nil }) {
            let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - hoursAgo * 3600).rounded(.down))
            var session = CO2Session(roomID: roomID, sensorID: sensorID, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: 1.1), notes: notes, sensorIntervalSeconds: 60)
            let stop = start.addingTimeInterval(Double(run) * 60)
            session.stoppedAt = stop
            session.logReadAt = stop
            let made = (0..<run).filter { !(skip?.contains($0) ?? false) }.map { Self.makeReading(session, minute: $0, ppm: ppm($0)) }
            readings += made
            let minutes = CO2SessionRules.minutes(start: start, stop: stop, sensorID: sensorID, readings: made)
            session.quality = CO2SessionQuality(minutes)
            session.air = air(session)
            if let volume, let saved = session.air {
                let worked = CO2AirExchange.result(session: session, minutes: minutes, air: saved, volumeCubicMeters: volume, placement: nil)
                session.air?.exchange = CO2AirExchange.withRisk(worked, air: saved, volumeCubicMeters: volume, hours: CO2AirExchange.exposureHours(air: saved, minutes: minutes) ?? CO2AirExchange.readingHours(minutes))
            }
            sessions.append(session)
        }

        /// Task b85j: the new answer's three faces, oldest first, so on screen the reverse. 2: a short closed-house
        /// fall, where the new method has no rate though CAiMIRA's check passes (its number must not show).
        /// 1: a long closed-house fall toward house air at 880 ppm, with someone breathing on the sensor in it.
        /// 0: a room that airs out to outdoor air after a crowd leaves, with the infection estimate from the new rate.
        mutating func addNewAnswers() {
            addFinished(hoursAgo: 9, minutes: 127, ppm: { minute in 850 + Int(190 * exp(-0.25 * Double(max(minute - 5, 0)) / 60)) + minute % 3 },
                        workOutIn: 144, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 1), .init(at: session.startedAt.addingTimeInterval(5 * 60), people: 0)],
                              airCleanerRunning: false, estimate: Self.estimate([0.1], [4]))
            })
            addFinished(hoursAgo: 7, minutes: 330, ppm: { minute in
                let fall = 880 + 470 * exp(-0.3 * Double(max(minute - 20, 0)) / 60)
                let plume: Double
                switch minute {
                case 150..<159: plume = 15 * Double(minute - 150)
                case 159..<179: plume = 135 - 135 * Double(minute - 159) / 20
                default: plume = 0
                }
                return Int(fall + plume) + minute % 3
            }, workOutIn: 144, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 1), .init(at: session.startedAt.addingTimeInterval(20 * 60), people: 0)],
                              airCleanerRunning: false)
            })
            addFinished(hoursAgo: 2, minutes: 150, ppm: { minute in
                let crowd = 430 + 1_500 * (1 - exp(-Double(min(minute, 40)) / 30))
                return Int(minute < 40 ? crowd : 430 + (crowd - 430) * exp(-2 * Double(minute - 40) / 60)) + minute % 3
            }, workOutIn: 144, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 20), .init(at: session.startedAt.addingTimeInterval(40 * 60), people: 0)],
                              airCleanerRunning: false)
            })
        }

        /// Task b97: a saved answer of made-up numbers, as Work Out saves it.
        private static func result(_ json: String) -> AirExchangeResult {
            // Only ever these made-up numbers, so a failure here is a mistake in this file.
            try! JSONDecoder().decode(AirExchangeResult.self, from: Data(json.utf8))
        }

        private static let noFallJSON = """
            {"quality":"none","reasons":["noFallReadings"],"incomingAir":"unclear","settleSkipMinutes":30,"setAsides":[],"monitorNearPeople":false,
            "method":"fallAfterEveryoneLeft","peopleDuringFall":0,"riskLeftOut":"noRate"}
            """

        private static let riseJSON = """
            {"quality":"rough","reasons":["fromARise"],"ratePerHour":0.8,"rateRange":[0.5,1.1],"incomingAir":"unclear","settleSkipMinutes":0,"setAsides":[],
            "monitorNearPeople":false,"method":"riseAfterPeopleCame","peopleDuringFall":0,"riskLeftOut":"incomingAirUnclear"}
            """

        /// Task b97: three people came into a settled room and nobody left, so no fall gives a number and the rise
        /// gives a rough one, offered on the reading's page (made-up numbers, the rise's answer saved as Work Out saves it).
        mutating func addRoughAnswer() {
            addFinished(hoursAgo: 5, minutes: 220, ppm: { minute in
                minute < 40 ? 600 + minute % 3 : 600 + Int(900 * (1 - exp(-0.8 * Double(minute - 40) / 60))) + minute % 3
            }, air: { session in
                var air = CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 0), .init(at: session.startedAt.addingTimeInterval(40 * 60), people: 3)],
                                        airCleanerRunning: false)
                air.exchange = Self.result(Self.noFallJSON)
                air.riseAnswer = Self.result(Self.riseJSON)
                air.roughAnswerUsed = false
                return air
            })
        }

        /// Audit SENS-2, review 2 M3: a class of 20 for 50 minutes in a 200 m3 room at 3 air changes an hour, with 3
        /// named on the form, so the answer asks whether more people were in the room. Worked out in a room of 200 m3,
        /// not the demo room's size, so the page also says the room's size has changed: opening it must not work the
        /// answer out again by itself, which would take that line away.
        mutating func addPeopleQuestion() {
            addFinished(hoursAgo: 6, minutes: 300, ppm: { minute in
                let steady = 20 * 0.0053e-3 * 60 / 200 * 1e6 / (3.0 / 60)
                let inside = Double(min(max(minute - 40, 0), 50))
                let excess = steady * (1 - exp(-inside / 20)) * (minute > 90 ? exp(-Double(minute - 90) / 20) : 1)
                return 420 + Int(excess) + minute % 3
            }, workOutIn: 200, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 3), .init(at: session.startedAt.addingTimeInterval(90 * 60), people: 0)],
                              airCleanerRunning: false)
            })
        }

        /// A rise while people are in, a fall after they leave.
        private static func riseAndFall(_ minute: Int, leftAt: Int = 40) -> Int {
            let rise = 900 * (1 - exp(-Double(min(minute, leftAt)) / 25))
            let fall = minute > leftAt ? exp(-Double(minute - leftAt) / 20) : 1
            return 500 + Int(rise * fall) + minute % 3
        }

        /// Every case of a past reading, oldest first. The page lists them newest first, so their order
        /// on screen is the reverse of this.
        mutating func addPast() {
            // 6: a 3 day reading with breath, a stretch missing and a window change.
            addFinished(hoursAgo: 90, minutes: 3 * 24 * 60 + 30, skip: 2000..<2300, ppm: { minute in
                let day = sin(Double(minute) / (24 * 60) * 2 * .pi) * 300
                if (900..<904).contains(minute) { return 1500 }
                return 800 + Int(day) + minute % 3
            })
            // 5: one answer: its form gets changed in the test, so it goes stale.
            addFinished(hoursAgo: 8, minutes: 70, ppm: { Self.riseAndFall($0) }, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 20), .init(at: session.startedAt.addingTimeInterval(40 * 60), people: 0)],
                              airCleanerRunning: false, estimate: Self.estimate([2.7], [108]))
            })
            // 4: more than one stretch, with a change in people marked and a fair bit left out.
            addFinished(hoursAgo: 7, minutes: 80, ppm: { minute in
                if (55..<58).contains(minute) { return Self.riseAndFall(minute) + 400 }
                return Self.riseAndFall(minute)
            }, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 20), .init(at: session.startedAt.addingTimeInterval(40 * 60), people: 0)],
                              airChangedAt: [session.startedAt.addingTimeInterval(50 * 60)], airCleanerRunning: true, estimate: Self.estimate([1.1, 3.0], [44, 120], risk: nil))
            })
            // 3: too short.
            addFinished(hoursAgo: 6, minutes: 18, notes: "By the door, on a chair", ppm: { 620 + $0 % 3 })
            // 2: flat, so the form isn't offered.
            addFinished(hoursAgo: 5, minutes: 60, ppm: { 620 + $0 % 4 * 3 })
            // 1: a fit that doesn't match the readings.
            addFinished(hoursAgo: 4, minutes: 60, ppm: { Self.riseAndFall($0) }, air: { session in
                CO2SessionAir(peopleChanges: [.init(at: session.startedAt, people: 2)], airCleanerRunning: false, estimate: Self.estimate([1.2], [48], fits: false, risk: nil))
            })
            // 0: long enough, nothing worked out, a window change in the room's log inside it.
            addFinished(hoursAgo: 2, minutes: 70, ppm: { Self.riseAndFall($0) })
            if let session = sessions.last {
                log.entries = [.change(target: .surface(UUID()), targetName: "Door 1", surfaceKind: .door, from: "closed", to: "open",
                                       occurredAt: session.startedAt.addingTimeInterval(30 * 60), recordedAt: session.startedAt.addingTimeInterval(30 * 60), source: .user)]
            }
        }

        /// Every state of a finished reading's log, oldest first, so on screen the reverse.
        mutating func addLogCases() {
            func waiting(hoursAgo: Double, minutes run: Int) -> CO2Session {
                let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - hoursAgo * 3600).rounded(.down))
                var session = CO2Session(roomID: roomID, sensorID: sensorID, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: 1.1), notes: "", sensorIntervalSeconds: 60)
                session.stoppedAt = start.addingTimeInterval(Double(run) * 60)
                return session
            }
            // 2: every minute had gone.
            var gone = waiting(hoursAgo: 150, minutes: 60)
            gone.logAgedOffBefore = gone.stoppedAt?.addingTimeInterval(3600)
            sessions.append(gone)
            // 1: past the sensor's limit, still waiting.
            sessions.append(waiting(hoursAgo: 90, minutes: 60))
            // 0: within the limit.
            sessions.append(waiting(hoursAgo: 20, minutes: 60))
            // The late read that covered part of it comes newest, at the top.
            addFinished(hoursAgo: 2, minutes: 70, skip: 0..<20, ppm: { Self.riseAndFall($0) })
            if let last = sessions.indices.last { sessions[last].logAgedOffBefore = sessions[last].startedAt.addingTimeInterval(20 * 60) }
        }

        /// Oldest first, so on screen the reverse: three readings with a clear fall, one for each answer, and a
        /// rise with one odd reading that gives no question.
        mutating func addFalls() {
            addFinished(hoursAgo: 9, minutes: 70, ppm: { $0 == 40 ? 500 : 600 + $0 * 8 + $0 % 3 })
            for hoursAgo in [7.0, 5.0, 3.0] {
                addFinished(hoursAgo: hoursAgo, minutes: 70, ppm: { Self.riseAndFall($0) })
            }
        }

        mutating func addRunning(minutesAgo: Int, lastReadingMinutesAgo: Int) {
            let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - Double(minutesAgo) * 60).rounded(.down))
            let session = CO2Session(roomID: roomID, sensorID: sensorID, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: 1.1), notes: "", sensorIntervalSeconds: 60)
            readings += (0..<(minutesAgo - lastReadingMinutesAgo)).map { Self.makeReading(session, minute: $0, ppm: 600 + $0 * 2 + $0 % 3) }
            sessions.append(session)
        }
    }
}
#endif
