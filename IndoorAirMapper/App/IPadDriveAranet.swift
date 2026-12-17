#if DEBUG
// Debug builds only. The two scenarios of the iPad's drive that use the real radio, through the real
// `RoomSensorModel` and `AranetScanner`. Only the owner's sensor is ever connected to.

import IndoorAirMapperCore
import SwiftUI
import UIKit

extension IPadDrive {
    /// How big the stated room is, for the fit: about 4 m by 4 m by 2.5 m.
    static let statedVolumeCubicMeters = 40.0
    static let enteredPeople = 1

    // MARK: Finding the sensor

    private func makeSensorModel(project: Project, room: RoomRecord) async -> RoomSensorModel {
        let model = RoomSensorModel(projectID: project.id, roomID: room.id, store: store, scanner: environment.co2Sensors) {}
        await model.load()
        return model
    }

    /// The real page does this by appearing, which also asks for Bluetooth.
    private func findOwnersSensor(_ model: RoomSensorModel) async -> CO2SensorInRange? {
        model.pageAppeared()
        guard await bluetoothIsReady() else { return nil }
        guard let ending = IPadDriveSensorPick.ending(in: ProcessInfo.processInfo.arguments) else {
            fail("the owner's sensor found", IPadDriveLog.needsOwner("name the sensor: launch with \(IPadDriveSensorPick.launchArgument) <end of its name>"))
            return nil
        }
        let heard = await wait(upTo: 90) { IPadDriveSensorPick.pick(among: model.sensorsInRange.map(\.name), ending: ending) != nil }
        let names = model.sensorsInRange.map(\.name).joined(separator: ", ")
        guard heard, let name = IPadDriveSensorPick.pick(among: model.sensorsInRange.map(\.name), ending: ending),
              let sensor = model.sensorsInRange.first(where: { $0.name == name }) else {
            fail("the owner's sensor found", "no sensor ending in \(ending) in 90 s, heard=[\(names)]")
            return nil
        }
        pass("the owner's sensor found", "name=\(sensor.name) ppm=\(sensor.reading?.co2PPM.map(String.init) ?? "none") "
            + "intervalSeconds=\(sensor.intervalSeconds.map(String.init) ?? "unknown") sharesReadings=\(sensor.sharesReadings) "
            + "firmware=\(sensor.firmwareVersion) ageSeconds=\(sensor.reading?.ageSeconds.map(String.init) ?? "unknown") battery=\(sensor.reading?.batteryPercent.description ?? "unknown") heard=[\(names)]")
        return sensor
    }

    // MARK: aranet

    func runAranet() async throws {
        let (project, room) = try await makeRoom(named: "Drive Aranet")
        guard let directory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id) else {
            fail("the temporary store", "the room has no folder")
            return
        }
        let model = await makeSensorModel(project: project, room: room)
        guard let sensor = await findOwnersSensor(model) else { return }

        await runSetup(of: sensor, model: model, directory: directory)
        await pause(4)
        guard let log = await readTheLog(of: sensor) else { return }
        await pause(4)
        try await guidedSession(named: "newest hour", window: IPadDriveLogWindow.newest(in: log, minutes: 60), sensor: sensor, model: model, directory: directory)
        await pause(4)
        try await guidedSession(named: "most change in two hours", window: IPadDriveLogWindow.mostChange(in: log, minutes: 120), sensor: sensor, model: model, directory: directory)
        model.pageDisappeared()
        await everyWindowOfTheLastDay(log)
    }

    /// Task b85: what real readings in the owner's room give. Every 2 hour window of the last 24 hours, one
    /// an hour, read as a finished reading: the page's own reason, then what Work out gives for one person
    /// throughout and for each answer to the question about a fall. The rules answer, so every line is a note.
    private func everyWindowOfTheLastDay(_ log: [CO2Reading]) async {
        let windows = IPadDriveLogWindow.every(in: log, minutes: 120, stepMinutes: 60, withinHours: 24)
        let volume = Self.statedVolumeCubicMeters
        let people = Self.enteredPeople
        note("every window of the last day", "windows=\(windows.count) minutes=120 step=60 people=\(people) volume=\(volume) m3")
        for (index, window) in windows.enumerated() {
            let outcome = await Task.detached(priority: .userInitiated) {
                IPadDriveWindowSweep.outcome(of: window, log: log, volumeCubicMeters: volume, people: people)
            }.value
            note("window \(index + 1)", outcome.line)
        }
    }

    /// The real setup, then what the sensor says afterwards, read back over its own connection.
    private func runSetup(of sensor: CO2SensorInRange, model: RoomSensorModel, directory: URL) async {
        let needed = AranetSetup.isNeeded(sharesReadings: sensor.sharesReadings, intervalSeconds: sensor.intervalSeconds)
        note("setup before", "needed=\(needed) sharesReadings=\(sensor.sharesReadings) intervalSeconds=\(sensor.intervalSeconds.map(String.init) ?? "unknown")")
        let started = ProcessInfo.processInfo.systemUptime
        await model.prepare(sensor)
        let seconds = ProcessInfo.processInfo.systemUptime - started
        check(model.setupFailed == nil, "setup ran", "setupFailed=\(model.setupFailed ?? "no") seconds=\(String(format: "%.1f", seconds)) leftAloneBecauseNotNeeded=\(!needed)")

        // The saved log. The sensor's own copy is rearranged by a change of interval, so this copy also
        // goes where it stays and where the Mac can fetch it.
        let names = CO2SensorLogFile.names(in: directory)
        if let name = names.last {
            let source = directory.appendingPathComponent(name)
            let rows = ((try? String(contentsOf: source, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).count - 1
            let bytes = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int) ?? 0
            check(rows > 0, "log saved before the setup changed the interval", "file=\(name) readings=\(rows) bytes=\(bytes)")
            let kept = Self.documents.appendingPathComponent("ipad-drive-sensor-logs", isDirectory: true)
            try? FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
            do {
                try FileManager.default.copyItem(at: source, to: kept.appendingPathComponent(name))
                note("the saved log also kept", "Documents/ipad-drive-sensor-logs/\(name)")
            } catch {
                fail("the saved log also kept", String(describing: error))
            }
        } else if needed, sensor.intervalSeconds != AranetInterval.wantedSeconds {
            fail("log saved before the setup changed the interval", "the interval needed changing and no file was saved")
        } else {
            note("log saved before the setup", "no file: the interval didn't need changing, so the sensor's log wasn't at risk")
        }

        // Right after the setup's own connection, as a person's next step can be.
        var readBack = await readSettingsBack(of: sensor)
        if case .failure(let error) = readBack {
            fail("a connection right after the last one", "refused: \(String(describing: error))")
            await pause(4)
            readBack = await readSettingsBack(of: sensor)
        } else {
            pass("a connection right after the last one")
        }
        switch readBack {
        case .success(let outcome):
            check(outcome.isDone, "interval and smart home read back", "intervalSeconds=\(outcome.intervalSeconds) smartHomeOn=\(outcome.smartHomeOn) wanted=\(AranetInterval.wantedSeconds)")
        case .failure(let error):
            fail("interval and smart home read back", String(describing: error))
        }
    }

    /// The real setup call with a log that can't be kept, so it can only read. Only a sensor that
    /// still has its Smart Home switch off would be written to, and the setup above has seen to that.
    private func readSettingsBack(of sensor: CO2SensorInRange) async -> Result<AranetSetupOutcome, any Error> {
        do {
            let outcome = try await environment.co2Sensors.prepare(sensor.id) { _ in throw CO2SensorError.noLog }
            return .success(outcome)
        } catch {
            return .failure(error)
        }
    }

    private func readTheLog(of sensor: CO2SensorInRange) async -> [CO2Reading]? {
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let log = try await environment.co2Sensors.fetchHistory(of: sensor.id)
            let seconds = ProcessInfo.processInfo.systemUptime - started
            guard let first = log.first?.time, let last = log.last?.time else {
                fail("the log read", "empty after \(String(format: "%.1f", seconds)) s")
                return nil
            }
            let gaps = zip(log.dropFirst(), log).map { $0.time.timeIntervalSince($1.time) }.sorted()
            let spacing = gaps.isEmpty ? 0 : gaps[gaps.count / 2]
            let newestAge = Date().timeIntervalSince(last)
            pass("the log read", "readings=\(log.count) first=\(ISO8601DateFormatter().string(from: first)) last=\(ISO8601DateFormatter().string(from: last)) "
                + "medianSpacingSeconds=\(Int(spacing)) newestAgeSeconds=\(Int(newestAge)) seconds=\(String(format: "%.1f", seconds))")
            keepTheLog(log)
            return log
        } catch {
            fail("the log read", String(describing: error))
            return nil
        }
    }

    /// The numbers themselves, for reading on the Mac. Only the sensor's readings are in it.
    private func keepTheLog(_ log: [CO2Reading]) {
        let formatter = ISO8601DateFormatter()
        var text = "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa\n"
        for reading in log {
            let values: [String] = [formatter.string(from: reading.time), reading.co2PPM.map(String.init) ?? "",
                                    reading.temperatureCelsius.map { String($0) } ?? "", reading.humidityPercent.map { String($0) } ?? "",
                                    reading.pressureHPa.map { String($0) } ?? ""]
            text += values.joined(separator: ",") + "\n"
        }
        try? text.write(to: Self.documents.appendingPathComponent("ipad-drive-sensor-log.csv"), atomically: true, encoding: .utf8)
    }

    /// A real guided session over minutes already on the sensor: the record of the session goes in
    /// the room's real file, the real model loads it and reads the sensor's log for it, and the fit
    /// runs on what the model kept.
    private func guidedSession(named name: String, window: DateInterval?, sensor: CO2SensorInRange, model: RoomSensorModel, directory: URL) async throws {
        guard let window else {
            fail("session \(name)", "the log has no minutes")
            return
        }
        var session = CO2Session(roomID: model.roomID, sensorID: sensor.id, purpose: .spotReading, startedAt: window.start, placement: .notPlaced(heightMeters: nil), notes: "iPad drive", sensorIntervalSeconds: sensor.intervalSeconds)
        session.stoppedAt = window.end
        try CO2SessionsFile.save(model.sessions + [session], to: directory)
        await model.load()
        await model.readLog(of: session.id)
        guard let read = model.sessions.first(where: { $0.id == session.id }) else {
            fail("session \(name)", "the model lost the session")
            return
        }
        guard read.logReadAt != nil else {
            fail("session \(name): its log read", "the log hasn't come in")
            return
        }
        let minutes = model.minutes(of: read)
        let kept = minutes.filter(\.isKept).count
        let withReading = minutes.filter { $0.reading != nil }.count
        check(withReading > 0, "session \(name): its minutes", "start=\(ISO8601DateFormatter().string(from: read.startedAt)) minutes=\(minutes.count) withReading=\(withReading) kept=\(kept) "
            + "quality=\"\(read.quality.map(CO2SessionText.qualityLine) ?? "none")\"")

        let air = CO2SessionAir(peopleChanges: [.init(at: read.startedAt, people: Self.enteredPeople)], airChangedAt: [], airCleanerRunning: false)
        let volume = Self.statedVolumeCubicMeters
        let started = ProcessInfo.processInfo.systemUptime
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try CO2AirRules.estimate(session: read, minutes: minutes, air: air, volumeCubicMeters: volume) }
        }.value
        let seconds = String(format: "%.1f", ProcessInfo.processInfo.systemUptime - started)
        let stated = "people=\(Self.enteredPeople) volume=\(volume) m3 seconds=\(seconds)"
        switch outcome {
        case .success(let estimate):
            let risk: String = estimate.infectionRiskPercent.map { "\($0)" } ?? "none"
            let fit = "exhalation=\(estimate.exhalationRate) rmsPPM=\(estimate.rootMeanSquarePPM) readingsUsed=\(estimate.readingsUsed) fits=\(estimate.fitsTheReadings)"
            pass("session \(name): fresh air", "outcome=estimate \(stated) ach=\(estimate.airChangesPerHour) litersPerSecond=\(estimate.litersPerSecond) \(fit) riskPercent=\(risk) model=\(estimate.modelVersion)")
        case .failure(let error):
            // A refusal is the rules answering: the outcome is the fact.
            let keptPPM: [Double] = minutes.filter(\.isKept).compactMap { minute in minute.reading?.co2PPM.map { Double($0) } }
            let swing = Int(CO2AirRules.swingPPM(keptPPM))
            pass("session \(name): fresh air", "outcome=refused reason=\(error) \(stated) swingPPM=\(swing)")
        }
        // The real button's path: this room has no scan, so it says what it needs.
        await model.workOutAir(of: read.id, air: air)
        note("session \(name): the real work out with no scan", "airNote=\"\(model.airNote(of: read.id) ?? "none")\"")
    }

    // MARK: background

    func runBackground() async throws {
        let (project, room) = try await makeRoom(named: "Drive Background")
        let model = await makeSensorModel(project: project, room: room)
        let page = NavigationStack { CO2PageView(projectID: project.id, roomID: room.id, model: model, canPlaceWithCamera: false) }
        show(page)
        guard let sensor = await findOwnersSensor(model) else { return }
        await model.prepare(sensor)
        check(model.setupFailed == nil, "setup before the session", "setupFailed=\(model.setupFailed ?? "no")")
        await pause(4)

        // Start, as the sheet's Start does.
        model.start(sensor: sensor, placement: .notPlaced(heightMeters: nil), notes: "iPad drive")
        guard let session = model.running else {
            fail("the session started", "nothing runs")
            return
        }
        pass("the session started", "id=\(session.id.uuidString) intervalSeconds=\(session.sensorIntervalSeconds.map(String.init) ?? "unknown")")

        // The sensor logs once a minute: this lets it log more than one reading.
        await pause(130)
        let live = readings(of: session, in: model, source: .live)
        check(live > 0, "readings noted while the page shows", "live=\(live) from the sensor's announcements in 130 s")

        var cameFromBackground = false
        let (wentAway, cameBack) = await goThroughTheBackground()
        if wentAway {
            cameFromBackground = cameBack
            check(cameBack, "the app left the front and came back", "wentAway=\(wentAway) cameBack=\(cameBack)")
        } else {
            note("the app left the front and came back", "not sent there, the Mac's script didn't move it")
        }
        if cameFromBackground {
            let caught = await wait(upTo: 30) { readings(of: session, in: model, source: .history) > 0 }
            check(caught, "catch up from the log on coming to the front", "history=\(readings(of: session, in: model, source: .history)) live=\(readings(of: session, in: model, source: .live))")
        }

        // The page appearing again, the other way the catch up is reached.
        show(nil)
        await pause(1)
        show(page)
        let before = readings(of: session, in: model, source: .history)
        let caught = await wait(upTo: 30) { readings(of: session, in: model, source: .history) > 0 }
        check(caught, "catch up from the log when the page appears", "historyBefore=\(before) history=\(readings(of: session, in: model, source: .history)) stillRunning=\(model.running?.id == session.id)")
        let soFar = model.minutes(of: session).filter { $0.reading != nil }.count
        check(soFar > 0, "minutes appear on the running session", "minutesWithReading=\(soFar) of \(model.minutes(of: session).count)")

        await pause(4)
        await model.stop()
        guard let stopped = model.sessions.first(where: { $0.id == session.id }) else {
            fail("the session stopped", "the model lost the session")
            return
        }
        check(stopped.stoppedAt != nil && model.running == nil, "the session stopped", "stoppedAt=\(stopped.stoppedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none")")
        check(stopped.logReadAt != nil, "its log read at the stop", "logReadAt=\(stopped.logReadAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none")")
        let minutes = model.minutes(of: stopped)
        check(minutes.contains { $0.reading != nil }, "minutes in the finished session", "minutes=\(minutes.count) withReading=\(minutes.filter { $0.reading != nil }.count) history=\(readings(of: session, in: model, source: .history)) "
            + "live=\(readings(of: session, in: model, source: .live)) quality=\"\(stopped.quality.map(CO2SessionText.qualityLine) ?? "none")\"")
        model.pageDisappeared()
    }

    private func readings(of session: CO2Session, in model: RoomSensorModel, source: CO2ReadingSource) -> Int {
        model.readings.filter { $0.session.id == session.id && $0.source == source }.count
    }

    /// Asks the Mac's script to put another app in front and to bring this one back, which is a real
    /// trip through the background that needs no tap. This code stops while the app is away. Returns
    /// whether the app left the front, and whether it came back.
    private func goThroughTheBackground() async -> (wentAway: Bool, cameBack: Bool) {
        leftTheFront = false
        cameBackToTheFront = false
        let center = NotificationCenter.default
        let away = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.leftTheFront = true }
        }
        let back = center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBackToTheFront = true }
        }
        defer {
            center.removeObserver(away)
            center.removeObserver(back)
        }
        signal("WANTS BACKGROUND")
        _ = await wait(upTo: 90) { leftTheFront }
        if leftTheFront {
            _ = await wait(upTo: 300) { cameBackToTheFront }
            await pause(2)
        }
        return (leftTheFront, cameBackToTheFront)
    }
}
#endif
