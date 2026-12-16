import Foundation
import IndoorAirMapperCore
import Observation

/// Task 82, task 89: the CO2 of one room, for the room screen and its CO2 page. Every reading
/// of the room comes from a guided session (`CO2Session`): the person starts a reading with the
/// sensor placed, the iPad notes the sensor's readings as it announces them while the session
/// runs, and Stop downloads the sensor's log and keeps only the session's minutes. Nothing
/// outside a session is written. Keeps `co2-sessions.json`, `co2-readings.csv` and
/// `co2-sensor.json` (the sensor of the last session) in the room folder; a store without files
/// (UI tests) keeps them in memory for the launch. Turns listening on and off by `AranetScanRules`.
@MainActor @Observable final class RoomSensorModel {
    let projectID: UUID
    let roomID: UUID
    private(set) var chosen: ChosenCO2Sensor?
    private(set) var readings: [CO2Reading] = []
    private(set) var sessions: [CO2Session] = []
    /// The session whose log is being read.
    private(set) var readingLogOf: UUID?
    /// The session whose fresh air is being worked out.
    private(set) var workingOutAirOf: UUID?
    /// The room's size from its scan, nil without one.
    private(set) var roomVolume: Double?
    /// Audit H6: the scan gave only a rough size (`RoomDimensions.volumeIsApproximate`), said beside the answer.
    private(set) var roomVolumeIsRough = false
    /// Task b85j: the scan and the vents, so the sensor's spot can be checked (`MonitorPlacementCheck`). Observed,
    /// so the advice appears as soon as they're loaded.
    private var roomGeometry: RoomGeometry?
    /// Task 133: the same scan moved into its own frame (`CameraRoomModel`), where the sensor's place from the camera
    /// lies, for the check of that place. The size and the floor come from `roomGeometry` as saved.
    private var roomGeometryInTheScanFrame: RoomGeometry?
    /// Task 111: the spot placed on the Room Scanned screen that waits for the room's next reading
    /// (`CO2SensorSpotFromTheScan.waiting`), nil when there is none.
    private(set) var spotFromTheScan: CO2SensorSpotFromTheScan?
    private var roomVents: [HVACAnnotation] = []
    /// The last fresh air worked out on this iPad, for Settings > Diagnostics: label and value rows.
    static var lastAirExchangeRows: [(label: String, value: String)] = []
    /// The sensor being set up right now.
    private(set) var preparing: String?
    /// Audit CO2UI-4: the sensor being set up and the one chosen meanwhile.
    private var setupQueue = CO2SetupQueue()
    /// The sensor whose setup didn't finish, so the sheet offers another try.
    private(set) var setupFailed: String?
    /// Build 75: the running readings of every room, as the store said at the last look.
    private(set) var runningEverywhere: [CO2RunningReading] = []
    /// The store was looked through, so the sheet knows whether a sensor is free.
    private(set) var hasLookedForRunningReadings = false
    /// A reading in another room is stopping so that one can start here.
    private(set) var isStoppingElsewhere = false
    /// Says why the room's earlier readings aren't showing; nil when they are.
    private(set) var sessionsLine: String?
    /// The file couldn't be opened just now, so nothing may be written over it until it can.
    private(set) var sessionsFileIsHeld = false
    /// Audit CO2UI-7: what isn't saved, for the page's line.
    private(set) var saveWatch = CO2SaveWatch()

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let scanner: any CO2SensorScanning
    @ObservationIgnored private let onChange: () -> Void
    @ObservationIgnored private var directory: URL?
    @ObservationIgnored private var lastLiveTime: Date?
    /// What the sensors said after setup: an advertisement may still carry the old interval.
    @ObservationIgnored private var preparedIntervals: [String: Int] = [:]
    /// Audit CO2UI-10: per finished reading, the reads by itself that brought a log down and left it waiting, for its
    /// back-off (review 2, M4).
    @ObservationIgnored private var waitingBackOffs: [UUID: CO2CatchUp.WaitingLogBackOff] = [:]
    /// Audit CO2UI-13: the interval a sensor gave over the connection, kept even when its setup wasn't done.
    @ObservationIgnored private(set) var reportedIntervals: [String: Int] = [:]
    /// Audit CO2UI-13: failed setups per sensor, for the sheet's line.
    private(set) var failedSetups: [String: Int] = [:]
    @ObservationIgnored private var roomScreenShows = false
    @ObservationIgnored private var pageShows = false
    @ObservationIgnored private var cameraStartedAt: Date?
    @ObservationIgnored private var quietTask: Task<Void, Never>?
    @ObservationIgnored private var pageWasOpened = false
    @ObservationIgnored private let reminders: any CO2ReadingReminding
    /// The reminder being scheduled.
    @ObservationIgnored private var reminderTask: Task<Void, Never>?
    /// The quiet read of the log during a running session. One connection at a time: anything else
    /// that reads the log waits for this first.
    @ObservationIgnored private var catchUpTask: Task<Void, Never>?
    /// The app came to the front or the page opened: read the log once the sensor is heard.
    @ObservationIgnored private var catchUpWanted = false
    /// The last download tried, by either read: they share one spacing.
    @ObservationIgnored private var lastLogTry: Date?
    /// The last quiet read brought nothing in, so the next try needn't wait the whole five minutes.
    @ObservationIgnored private var lastCatchUpGotNothing = false
    /// The read of a finished reading's log that started when the sensor was heard.
    @ObservationIgnored private var waitingLogTask: Task<Void, Never>?
    /// A finished reading's first fall, worked out once, by the same reasoning as `finishedMinutes`.
    @ObservationIgnored private var finishedFalls: [UUID: (readings: Int, openings: [Date], volume: Double?, fall: CO2Fall?)] = [:]
    /// b87 fix round 1 (B1): a finished reading's openings from the room's log, as the running look read them, so
    /// its question asks about the same fall the page used.
    @ObservationIgnored private var finishedOpenings: [UUID: [Date]] = [:]
    /// When the running reading's openings were last read (N5: on the page's minute tick, not only on opening it).
    @ObservationIgnored private var runningAirChangesReadAt: Date?
    /// A finished reading's minutes and its answer to `CO2AirRules.whyNot`, worked out once: a list of past
    /// readings and a form that redraws on every tap shouldn't go through 4,000 minutes each time.
    @ObservationIgnored private var finishedMinutes: [UUID: (readings: Int, minutes: [CO2SessionMinute])] = [:]
    /// Audit CO2UI-15: a finished reading's "why no air exchange", worked out once per readings count and room size
    /// (the page asked for every past reading on every redraw, four times a second during a log read).
    @ObservationIgnored private var finishedWhyNot: [UUID: (readings: Int, volume: Double?, clockMoved: Double?, refusal: CO2AirRules.Refusal?)] = [:]
    /// False for the short-lived model that stops a reading of another room: the radio and its
    /// announcements stay with the room on screen.
    @ObservationIgnored private let listens: Bool
    /// Build 84: wakes at the running reading's last safe date, so it stops by itself on time while the app is open.
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    /// Build 84: the window, door, or fan changes the room's log holds since the running reading began, for the look.
    @ObservationIgnored private var runningAirChanges: [Date] = []
    /// Build 84: the running reading's last look, kept while its minutes, readings and room stay the same.
    @ObservationIgnored private var lastLook: (key: LookKey, look: CO2ReadingCoach.Look)?
    /// What the method said about the running reading's ended falls, so each look reads only the newest again.
    @ObservationIgnored private var lookMemory: (session: UUID, memory: CO2ReadingCoach.Memory)?

    private struct LookKey: Equatable {
        var session: UUID
        var minutes: Int
        var readingsHeld: Int
        var airChanges: [Date]
        var volume: Double?
        var nearPeople: Bool
    }

    /// In-memory keeping for a store without files.
    private struct Memory {
        var chosen: ChosenCO2Sensor?
        var readings: [CO2Reading] = []
        var sessions: [CO2Session] = []
    }

    @MainActor private static var memory: [UUID: Memory] = [:]

    /// What a store without files keeps, by room, for looking through all the rooms.
    static var keptSessions: [UUID: [CO2Session]] { memory.mapValues(\.sessions) }

    /// Task b103: the demo room's sample reading in a store without files (UI tests), as a store with files keeps it
    /// in the room's folder (`DemoSeeder`). Added once, beside whatever the room already keeps.
    static func keep(sample: DemoCO2Reading) {
        let kept = memory[sample.session.roomID] ?? Memory()
        guard let added = sample.adding(to: kept.sessions, readings: kept.readings) else { return }
        memory[sample.session.roomID] = Memory(chosen: kept.chosen, readings: added.readings, sessions: added.sessions)
    }

    /// Review of task 98, minor 4: a UI test switches the page's own gap check off, so only coming back to the front
    /// can read the log and the test proves that path. Debug builds only.
    static let gapCheckOffArgument = "-uiTestingNoGapCheck"
    #if DEBUG
    static let gapCheckOff = ProcessInfo.processInfo.arguments.contains(gapCheckOffArgument)
    #else
    static let gapCheckOff = false
    #endif

    #if DEBUG
    /// UI tests: readings a store without files already has when the app opens.
    static func debugKeep(sessions: [CO2Session], roomID: UUID) {
        memory[roomID, default: Memory()].sessions = sessions
    }
    #endif

    init(projectID: UUID, roomID: UUID, store: any ProjectStoring, scanner: any CO2SensorScanning, reminders: (any CO2ReadingReminding)? = nil, listens: Bool = true, onChange: @escaping () -> Void) {
        self.reminders = reminders ?? CO2ReadingReminders.make()
        self.listens = listens
        self.projectID = projectID
        self.roomID = roomID
        self.store = store
        self.scanner = scanner
        self.onChange = onChange
    }

    var access: CO2SensorAccess { scanner.access }
    /// Task b85: how far a log read has got, for whichever read runs (a stop's, the quiet catch-up,
    /// the waiting log, the setup's). A stop's read that is still waiting its turn shows as just begun.
    /// Nil when no log is being read.
    var logProgress: CO2LogProgress? {
        scanner.logProgress ?? (readingLogOf != nil ? .starting : nil)
    }
    var sensorsInRange: [CO2SensorInRange] { scanner.sensorsInRange }
    var running: CO2Session? { sessions.last { $0.isRunning } }
    var pastSessions: [CO2Session] { sessions.filter { !$0.isRunning }.reversed() }

    /// The sensor of the running session as the radio last heard it.
    var runningSensor: CO2SensorInRange? {
        guard let running else { return nil }
        return scanner.sensorsInRange.first { $0.id == running.sensorID }
    }

    /// "None yet", "Reading now", "3 readings".
    var rowValue: String {
        CO2SessionText.rowValue(sessions: sessions.count, running: running != nil)
    }

    /// `stillWanted`: audit CO2UI-8, asked before the model takes the sensor's announcements, so a room screen left
    /// during its first load doesn't take them from the next room's screen.
    func load(stillWanted: () -> Bool = { true }) async {
        directory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID)
        if let directory {
            do {
                // A file of build 72 is kept; its readings are marked "before guided sessions".
                if try CO2ReadingsFile.markOlderReadings(in: directory) {
                    AppLog.record("sensor", "readings of build 72 marked before guided sessions room=\(roomID.uuidString)")
                }
            } catch {
                AppLog.record("sensor", "older readings not marked room=\(roomID.uuidString): \(error.localizedDescription)")
            }
            chosen = ChosenCO2Sensor.load(from: directory)
            readings = (try? CO2ReadingsFile.load(from: directory)) ?? []
            // A damaged file moves aside before the next Start can write over it; one not opened just now is held.
            let opened = CO2SessionsFile.open(in: directory, at: Date())
            if let error = opened.readError {
                AppLog.record("sensor", "co2-sessions.json not readable room=\(roomID.uuidString): \(error)")
            }
            if let name = opened.setAsideAs {
                AppLog.record("sensor", "co2-sessions.json set aside as \(name) room=\(roomID.uuidString)")
            }
            if let error = opened.setAsideError {
                AppLog.record("sensor", "co2-sessions.json not set aside room=\(roomID.uuidString): \(error)")
            }
            if let loaded = opened.sessions { sessions = loaded }
            sessionsLine = opened.line
            sessionsFileIsHeld = opened.isHeld
        } else {
            let kept = Self.memory[roomID] ?? Memory()
            chosen = kept.chosen
            readings = kept.readings
            sessions = kept.sessions
        }
        #if DEBUG
        // Review of task 99: on a store on disk only when it is a test store, never on the app's own.
        if HVACCandidateDebugStore.seedsMayWrite(arguments: ProcessInfo.processInfo.arguments, directory: directory),
           let seed = CO2ShotSeed.seed(roomID: roomID) {
            sessions = seed.sessions
            readings = seed.readings
            try? await CO2ShotSeed.saveLog(seed.openingLog, projectID: projectID, store: store)
            if let directory {
                // Task 99 (audit TEST-2): the screen tests run on a store on disk, so the seed goes into the room's files.
                // The seed stands for the room's whole CO2 history, as in memory: the demo's reading makes way for it.
                try? CO2SessionsFile.save(sessions, to: directory)
                try? Data(CO2ReadingsFile.csv(readings).utf8).write(to: directory.appendingPathComponent(CO2ReadingsFile.fileName), options: .atomic)
            } else {
                Self.memory[roomID] = Memory(chosen: nil, readings: readings, sessions: sessions)
            }
        }
        #endif
        // Build 84: a reading that reached its last safe date while the app was closed stops at that date.
        stopReadingsPastTheirLimit(when: "the room opened")
        lastLiveTime = readings.filter { $0.source == .live && $0.session.id == running?.id }.map(\.time).max()
        await refreshRoomVolume()
        #if DEBUG
        // Task 111: the screen test of the sheet that opens with a spot placed on the Room Scanned screen, on a test store.
        if ProcessInfo.processInfo.arguments.contains(CO2ScanEndPlacing.uiTestSpotArgument), let directory,
           HVACCandidateDebugStore.seedsMayWrite(arguments: ProcessInfo.processInfo.arguments, directory: directory),
           let capturedAt = roomGeometry?.capturedAt, CO2SensorSpotFromTheScan.load(from: directory) == nil {
            // Task 117: `-uiTestingCO2SpotFromTheScanIsOld` places it 25 hours ago, past the 24 hours it counts for.
            let isOld = ProcessInfo.processInfo.arguments.contains(CO2ScanEndPlacing.uiTestOldSpotArgument)
            let placedAt = Date().addingTimeInterval(isOld ? -25 * 60 * 60 : 0)
            try? CO2SensorSpotFromTheScan(position: CodableVector3(x: 1, y: 0.8, z: -2), placedAt: placedAt, scanCapturedAt: capturedAt).save(to: directory)
        }
        #endif
        refreshSpotFromTheScan()
        guard listens, stillWanted() else { return }
        scanner.onAdvertisement = { [weak self] sensor in self?.noteAdvertisement(sensor) }
        updateScanning()
    }

    // MARK: A session

    /// Starts a spot reading with this sensor, placed or not, at the height given. Task 111: `offeredSpot` is the spot
    /// placed on the Room Scanned screen that the sheet opened with; its file then names this reading.
    func start(sensor: CO2SensorInRange, placement: CO2SensorPlacement, notes: String, offeredSpot: CO2SensorSpotFromTheScan? = nil) {
        guard running == nil else { return }
        // One sensor has one running reading across all rooms. The sheet offers the way out.
        guard readingsElsewhere(on: sensor.id).isEmpty else {
            AppLog.record("sensor", "co2 session not started, the sensor reads in another room sensor=\(sensor.id) room=\(roomID.uuidString)")
            return
        }
        let now = CO2Clock.now()
        var session = CO2Session(roomID: roomID, sensorID: sensor.id, purpose: .spotReading, startedAt: now, placement: placement, notes: notes, sensorIntervalSeconds: preparedIntervals[sensor.id] ?? reportedIntervals[sensor.id] ?? sensor.intervalSeconds)
        // Audit SENS-8: the steady clock beside the start, to notice the iPad's clock being changed during the reading.
        session.startClock = CO2Clock.steadyMark()
        sessions.append(session)
        saveSessions()
        if let offeredSpot { noteSpotFromTheScan(offeredSpot, takenBy: session) }
        choose(sensor, at: now)
        AppLog.record("sensor", "co2 session starts id=\(session.id.uuidString) sensor=\(sensor.id) room=\(roomID.uuidString) placed=\(placement.isPlaced) steadyClock=\(session.startClock != nil) height=\(placement.heightMeters.map { String($0) } ?? "none") interval=\(sensor.intervalSeconds.map(String.init) ?? "unknown")")
        lastLiveTime = nil
        noteAdvertisement(sensor)
        updateScanning()
        let reminders = reminders
        reminderTask = Task { await reminders.schedule(for: session) }
        armLimitTimer()
        // N5: the last reading's openings don't belong to this one.
        runningAirChanges = []
        runningAirChangesReadAt = Date()
        Task { await refreshRunningAirChanges() }
    }

    /// Stops the running session, then reads the sensor's log for it.
    func stop() async {
        guard let session = running, let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        let now = Date(timeIntervalSince1970: CO2Clock.now().timeIntervalSince1970.rounded(.down))
        sessions[index].stoppedAt = now
        noteClock(of: index, when: "stop")
        sessions[index].quality = quality(of: sessions[index])
        saveSessions()
        AppLog.record("sensor", "co2 session stops id=\(session.id.uuidString) room=\(roomID.uuidString)")
        armLimitTimer()
        runningAirChanges = []
        updateScanning()
        catchUpWanted = false
        let scheduling = reminderTask
        scheduling?.cancel()
        reminderTask = nil
        // A read that started by itself holds the connection: this one waits, or it would be turned away.
        await CO2StopRead.afterReadUnderWay(waitingLogTask) {
            await self.readLog(of: session.id)
        }
        // The reminder goes only when the log is in. Until then it says what still needs doing.
        await scheduling?.value
        if let stopped = sessions.first(where: { $0.id == session.id }) {
            await reminders.afterStop(for: stopped)
        } else {
            reminders.remove(for: session)
        }
    }

    /// After the person's own Stop on this page, once the finished reading has opened: the question about the
    /// reminder, if it's not been asked. Not from `stopElsewhereAndStart`, where someone is starting a reading.
    /// Only over the finished reading: someone who has moved on gets the question next time.
    func askReminderPermissionAfterStop(stillShowing: () -> Bool) async {
        try? await Task.sleep(for: .seconds(CO2ReminderPermission.secondsAfterStop))
        guard stillShowing() else {
            AppLog.record("sensor", "co2 reminder permission waits for next time, the reading is no longer on screen")
            return
        }
        await reminders.askPermissionAfterStop(aReadingIsRunning: running != nil)
        // A yes just now covers a reading already waiting for its log.
        for session in sessions where session.isWaitingForLog {
            await reminders.afterStop(for: session)
        }
    }

    /// Downloads the sensor's log and keeps the readings between the session's start and stop. A log that
    /// can't be read now waits: the next time the sensor is heard the iPad tries again by itself. True when a log
    /// came down and was kept (review 2, M4: only then does a reading still waiting back off).
    @discardableResult
    func readLog(of sessionID: UUID) async -> Bool {
        guard let session = sessions.first(where: { $0.id == sessionID }), session.stoppedAt != nil else { return false }
        guard readingLogOf == nil else {
            AppLog.record("sensor", "co2 session log not read id=\(sessionID.uuidString): another log read is under way")
            return false
        }
        readingLogOf = sessionID
        lastLogTry = CO2Clock.now()
        // A failed read tries again after the usual wait, not sooner.
        lastCatchUpGotNothing = false
        defer { readingLogOf = nil }
        // A quiet read still under way holds the connection: this read would be refused.
        await catchUpTask?.value
        do {
            let log = try await scanner.fetchHistory(of: session.sensorID)
            try keep(log, for: session)
            return true
        } catch {
            AppLog.record("sensor", "co2 session log not read id=\(sessionID.uuidString) sensor=\(session.sensorID) reason=\(Self.reason(of: error)): \(String(describing: error))")
            return false
        }
    }

    /// Why a log read didn't happen, in a few words for the flight recorder.
    static func reason(of error: Error) -> String {
        guard let sensorError = error as? CO2SensorError else { return "failed" }
        switch sensorError {
        case .busy: return "another connection to the sensor was open"
        case .notInRange: return "the sensor was not heard"
        case .notReady: return "Bluetooth was not ready"
        case .timedOut: return "the sensor did not answer in time"
        case .disconnected: return "the sensor disconnected"
        case .noLog: return "the sensor gave no whole log"
        case .noCharacteristic: return "the sensor lacks what the log needs"
        }
    }

    /// Keeps the session's minutes of a download, and marks its log as read when the download held any of them.
    private func keep(_ log: [CO2Reading], for session: CO2Session) throws {
        let inside = session.readings(fromLog: log)
        let outcome = CO2LogRead.outcome(session: session, log: log)
        let added = try append(CO2ReadingsJoin.notYetHeld(inside, existing: readings.filter { $0.session.id == session.id }))
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        // Audit SENS-8: before the log counts as read, while a moved clock still matters.
        noteClock(of: index, when: "log download")
        sessions[index] = CO2LogRead.kept(sessions[index], log: log, readAt: Date(timeIntervalSince1970: CO2Clock.now().timeIntervalSince1970.rounded(.down)))
        sessions[index].quality = quality(of: sessions[index])
        saveSessions()
        if !sessions[index].isWaitingForLog { removeReminder(for: session) }
        let line = sessions[index].quality.map(CO2SessionText.qualityLine) ?? ""
        AppLog.record("sensor", "co2 session log download id=\(session.id.uuidString) log=\(log.count) inside=\(inside.count) added=\(added) read=\(outcome.marksRead) agedOffBefore=\(outcome.agedOffBefore.map { ISO8601DateFormatter().string(from: $0) } ?? "none") quality=\(line)")
    }

    /// Audit SENS-8: compares the iPad's clock with its steady clock since the reading's start, and keeps a move of
    /// more than a minute on the reading. True when the reading changed (the caller saves it).
    @discardableResult
    private func noteClock(of index: Int, when: String) -> Bool {
        let before = sessions[index].clockMovedSeconds
        sessions[index] = sessions[index].notingClock(at: CO2Clock.now(), mark: CO2Clock.steadyMark())
        guard let moved = sessions[index].clockMovedSeconds, moved != before else { return false }
        AppLog.record("sensor", "co2 session clock moved id=\(sessions[index].id.uuidString) seconds=\(Int(moved)) when=\(when)")
        return true
    }

    // MARK: One sensor, one running reading

    /// The readings that hold this sensor in other rooms.
    func readingsElsewhere(on sensorID: String) -> [CO2RunningReading] {
        CO2OneSensorRule.runningElsewhere(sensorID: sensorID, roomID: roomID, among: runningEverywhere)
    }

    func refreshRunningReadings() async {
        runningEverywhere = await CO2RunningReadings.all(store: store, kept: Self.keptSessions)
        hasLookedForRunningReadings = true
    }

    /// Stops the readings that hold the sensor in other rooms, each by the same Stop and the same
    /// keeping as on its own page, then starts here. A log that can't be read now waits on that
    /// room's page, with its reading kept. Setup rewrites the sensor's log, so it only runs when
    /// those logs are safely in; otherwise the new reading starts with the interval the sensor has.
    func stopElsewhereAndStart(sensor: CO2SensorInRange, placement: CO2SensorPlacement, notes: String, offeredSpot: CO2SensorSpotFromTheScan? = nil) async {
        guard !isStoppingElsewhere, running == nil else { return }
        isStoppingElsewhere = true
        defer { isStoppingElsewhere = false }
        await refreshRunningReadings()
        var everyLogIsIn = true
        for other in readingsElsewhere(on: sensor.id) {
            let room = RoomSensorModel(projectID: other.projectID, roomID: other.roomID, store: store, scanner: scanner, reminders: reminders, listens: false, onChange: onChange)
            await room.load()
            await room.stop()
            let logIsIn = room.sessions.first { $0.id == other.id }?.logReadAt != nil
            if !logIsIn { everyLogIsIn = false }
            AppLog.record("sensor", "co2 session stopped for a start in another room id=\(other.id.uuidString) sensor=\(sensor.id) room=\(other.roomID.uuidString) startsIn=\(roomID.uuidString) logRead=\(logIsIn)")
        }
        if everyLogIsIn {
            await prepare(sensor)
        }
        // The line review of 2026-12-16: the readings are read again whatever the setup did. A setup held by another
        // sensor returns at once, and the start then saw the reading it had just stopped and quietly refused.
        await refreshRunningReadings()
        start(sensor: sensor, placement: placement, notes: notes, offeredSpot: offeredSpot)
    }

    /// Task 111: the spot's file keeps where it was and names the reading that started from it, so it is never offered
    /// again and nothing of it is lost (the reading keeps the place in its own placement as before).
    private func noteSpotFromTheScan(_ spot: CO2SensorSpotFromTheScan, takenBy session: CO2Session) {
        spotFromTheScan = nil
        let taken = spot.takenBy(readingID: session.id, placement: session.placement)
        AppLog.record("sensor", "co2 sensor spot from the scan taken by session=\(session.id.uuidString) kept=\(taken.readingKeptIt == true) room=\(roomID.uuidString)")
        guard let directory else { return }
        do {
            try taken.save(to: directory)
        } catch {
            AppLog.record("sensor", "co2-sensor-spot.json not saved room=\(roomID.uuidString): \(error.localizedDescription)")
        }
    }

    // MARK: The reading goes on with the app closed

    /// The app came to the front or the page opened. With a running session the sensor's log is
    /// read quietly, so the chart catches up; the session goes on, and its log still counts as
    /// unread until Stop reads it. The sensor may be out of range, so a failure only gets logged.
    func catchUpRunningSession() {
        // Build 84: first, a reading past its last safe date stops at that date; the catch-up then has nothing to read.
        stopReadingsPastTheirLimit(when: "the app came to the front or the page opened")
        guard let session = running else { return }
        AppLog.record("sensor", "co2 session catch up asked id=\(session.id.uuidString) sensorHeard=\(runningSensor != nil)")
        catchUpWanted = true
        catchUpIfDue()
    }

    private var logConnectionIsBusy: Bool {
        catchUpTask != nil || waitingLogTask != nil || readingLogOf != nil || preparing != nil
    }

    /// The sensor of a finished reading whose log hasn't come in was heard: read it, nothing to tap.
    private func readWaitingLogIfDue(_ sensor: CO2SensorInRange) {
        // Audit CO2UI-10: reads that brought a log down and left a reading waiting back off. Review 2, M4: the oldest
        // waiting reading that isn't backing off, so a newer one never waits behind it.
        guard let waiting = CO2CatchUp.waitingLogToRead(sessions, sensorID: sensor.id, backOffs: waitingBackOffs, now: CO2Clock.now()) else { return }
        let step = CO2CatchUp.step(sensorHeard: true, isBusy: logConnectionIsBusy, cameraRuns: cameraStartedAt != nil, lastTry: lastLogTry, lastTryGotNothing: lastCatchUpGotNothing, now: CO2Clock.now())
        guard step == .read else { return }
        AppLog.record("sensor", "co2 session log read by itself id=\(waiting.id.uuidString) sensor=\(sensor.id)")
        waitingLogTask = Task { [weak self] in
            let logCameDown = await self?.readLog(of: waiting.id) ?? false
            guard let self else { return }
            let stillWaiting = self.sessions.first(where: { $0.id == waiting.id })?.isWaitingForLog == true
            self.waitingBackOffs[waiting.id] = CO2CatchUp.backOff(afterRead: logCameDown, stillWaiting: stillWaiting,
                                                                  previous: self.waitingBackOffs[waiting.id], now: CO2Clock.now())
            self.waitingLogTask = nil
        }
    }

    /// While the page shows a running reading and its sensor is heard, a gap in the minutes is filled from the
    /// sensor's log by itself: no button for something automatic. The look is made only when another try
    /// would be allowed, so a long reading's minutes aren't worked out at every announcement.
    private func lookForGapOnThePage() {
        guard !Self.gapCheckOff, pageShows, !catchUpWanted, let session = running,
              CO2CatchUp.mayLookForGap(lastTry: lastLogTry, lastTryGotNothing: lastCatchUpGotNothing, now: CO2Clock.now()),
              CO2CatchUp.hasGap(minutes: minutes(of: session), sensorIntervalSeconds: session.sensorIntervalSeconds) else { return }
        AppLog.record("sensor", "co2 session has a gap, catching up id=\(session.id.uuidString)")
        catchUpWanted = true
    }

    private func catchUpIfDue() {
        guard catchUpWanted, let session = running else { return }
        let now = CO2Clock.now()
        let step = CO2CatchUp.step(sensorHeard: runningSensor != nil, isBusy: logConnectionIsBusy,
                                   cameraRuns: cameraStartedAt != nil, lastTry: lastLogTry, lastTryGotNothing: lastCatchUpGotNothing, now: now)
        switch step {
        case .wait, .skip:
            // Kept, not dropped (build 81): it runs when the sensor is next heard once the wait is over.
            return
        case .read:
            break
        }
        catchUpWanted = false
        lastLogTry = now
        catchUpTask = Task { [weak self, scanner] in
            var gotNothing = true
            do {
                let log = try await scanner.fetchHistory(of: session.sensorID)
                gotNothing = try self?.keepSoFar(log, sessionID: session.id) == 0
            } catch {
                AppLog.record("sensor", "co2 session catch up not read id=\(session.id.uuidString) sensor=\(session.sensorID) reason=\(Self.reason(of: error)): \(String(describing: error))")
            }
            self?.lastCatchUpGotNothing = gotNothing
            self?.catchUpTask = nil
        }
    }

    /// The minutes so far of a download, marked as the session's. Its log isn't marked as read and
    /// its quality waits for Stop.
    /// Returns how many readings of the log belong to the session, nil when the session is gone. A catch-up that reads nothing says why.
    @discardableResult
    private func keepSoFar(_ log: [CO2Reading], sessionID: UUID) throws -> Int? {
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return nil }
        let inside = session.readingsSoFar(fromLog: log)
        let added = try append(CO2ReadingsJoin.notYetHeld(inside, existing: readings.filter { $0.session.id == sessionID }))
        if let index = sessions.firstIndex(where: { $0.id == sessionID }), noteClock(of: index, when: "catch up") { saveSessions() }
        AppLog.record("sensor", "co2 session caught up id=\(sessionID.uuidString) log=\(log.count) inside=\(inside.count) added=\(added)")
        if let why = CO2CatchUp.whyNothing(logCount: log.count, insideCount: inside.count, newest: log.map(\.time).max(), startedAt: session.startedAt) {
            AppLog.record("sensor", "co2 session catch up read nothing id=\(sessionID.uuidString): \(why)")
        }
        return inside.count
    }

    // MARK: The sensor's limit (build 84)

    /// A running reading whose last safe date has passed stops at that date (`CO2SensorLimitStop`), is saved, and
    /// then waits for its log like any reading the person stopped: the iPad reads it when it next hears the sensor.
    func stopReadingsPastTheirLimit(when: String) {
        let outcome = CO2SensorLimitStop.apply(sessions, readings: readings, now: CO2Clock.now())
        defer { armLimitTimer() }
        guard !outcome.stopped.isEmpty else { return }
        sessions = outcome.sessions
        saveSessions()
        catchUpWanted = false
        let scheduling = reminderTask
        scheduling?.cancel()
        reminderTask = nil
        let reminders = reminders
        for session in sessions where outcome.stopped.contains(session.id) {
            AppLog.record("sensor", "co2 session stopped by itself at the sensor's limit id=\(session.id.uuidString) room=\(roomID.uuidString) stoppedAt=\(session.stoppedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none") when=\(when)")
            // The running reading's reminder no longer applies; the log's own reminder follows the same rule as a Stop.
            Task {
                await scheduling?.value
                await reminders.afterStop(for: session)
            }
        }
        updateScanning()
    }

    /// One timer, for the earliest running reading's last safe date. None while nothing runs.
    private func armLimitTimer() {
        limitTask?.cancel()
        limitTask = nil
        guard listens, let date = CO2SensorLimitStop.nextDate(sessions) else { return }
        let wait = CO2Clock.realSeconds(max(date.timeIntervalSince(CO2Clock.now()), 0))
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.stopReadingsPastTheirLimit(when: "its time came with the app open")
        }
    }

    /// Build 84: the readings a store without files keeps (UI tests), in rooms not open on screen.
    static func stopKeptReadingsPastTheirLimit(skipping open: Set<UUID>) -> Int {
        var count = 0
        for (roomID, kept) in memory where !open.contains(roomID) {
            let outcome = CO2SensorLimitStop.apply(kept.sessions, readings: kept.readings, now: CO2Clock.now())
            guard !outcome.stopped.isEmpty else { continue }
            memory[roomID]?.sessions = outcome.sessions
            count += outcome.stopped.count
            AppLog.record("sensor", "co2 sessions stopped by themselves at the sensor's limit count=\(outcome.stopped.count) room=\(roomID.uuidString) by=sweep")
        }
        return count
    }

    /// A Stop can come while the schedule is under way: it ends first, so nothing scheduled outlives the
    /// reading.
    private func removeReminder(for session: CO2Session) {
        let scheduling = reminderTask
        scheduling?.cancel()
        reminderTask = nil
        let reminders = reminders
        Task {
            await scheduling?.value
            reminders.remove(for: session)
        }
    }

    // MARK: Fresh air

    /// Saves who was in the room and works out the fresh air, away from the main thread.
    func workOutAir(of sessionID: UUID, air: CO2SessionAir) async {
        guard workingOutAirOf == nil, let session = sessions.first(where: { $0.id == sessionID }) else { return }
        // Review of task 98: a reading whose clock was moved gives no answer at all; the refusal is saved and nothing is
        // worked out from its misplaced minutes.
        if session.clockWasMoved, let index = sessions.firstIndex(where: { $0.id == sessionID }) {
            // `answers` gives the clock's own "no answer" at once, so the saved answer is cleared the way Work Out clears it.
            let none = CO2AirExchange.answers(session: session, minutes: [], air: air, volumeCubicMeters: nil, placement: nil)
            var refused = CO2SessionAir.workedOut(air, answers: none, before: sessions[index].air)
            refused.estimate = nil
            refused.refusal = CO2AirRules.Refusal.clockChanged.rawValue
            sessions[index].air = refused
            saveSessions()
            AppLog.record("sensor", "co2 air refused id=\(sessionID.uuidString): clockChanged")
            return
        }
        workingOutAirOf = sessionID
        defer { workingOutAirOf = nil }
        await refreshRoomVolume()
        let volume = roomVolume
        let minutes = minutes(of: session)
        let placement = placementCheck(of: session)
        // The CAiMIRA fit for comparison, and the free-background method (task b85j), the answer the page shows.
        // Task b97: the rise after people came in beside it, offered on the page and never the answer by itself.
        let (result, answers) = await Task.detached(priority: .userInitiated) {
            (Result { try CO2AirRules.estimate(session: session, minutes: minutes, air: air, volumeCubicMeters: volume) },
             CO2AirExchange.withRisk(CO2AirExchange.answers(session: session, minutes: minutes, air: air, volumeCubicMeters: volume, placement: placement),
                                     air: air, volumeCubicMeters: volume, minutes: minutes))
        }.value
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        let before = sessions[index].air
        var saved = CO2SessionAir.workedOut(air, answers: answers, before: before)
        let exchange = answers.firm
        let caimira = try? result.get()
        AppLog.record("sensor", "co2 air exchange id=\(sessionID.uuidString) \(AirExchangeText.recorderLine(exchange, caimira: caimira))")
        if let rise = answers.rise {
            AppLog.record("sensor", "co2 air rise id=\(sessionID.uuidString) roughAnswerUsed=\(saved.usesRoughAnswer) usedBefore=\(before?.usesRoughAnswer ?? false) \(AirExchangeText.recorderLine(rise, caimira: nil))")
        }
        Self.lastAirExchangeRows = AirExchangeText.diagnosticsRows(exchange, caimira: caimira)
        switch result {
        case .success(let estimate):
            saved.estimate = estimate
            AppLog.record("sensor", "co2 air id=\(sessionID.uuidString) volume=\(estimate.volumeCubicMeters) ach=\(estimate.airChangesPerHour) exhalation=\(estimate.exhalationRate) rms=\(estimate.rootMeanSquarePPM) readings=\(estimate.readingsUsed) fits=\(estimate.fitsTheReadings) airCleaner=\(air.airCleanerRunning ?? false) risk=\(estimate.infectionRiskPercent ?? -1) model=\(estimate.modelVersion)")
        case .failure(let error):
            saved.refusal = (error as? CO2AirRules.Refusal)?.rawValue ?? CO2AirRules.notWorkedOut
            AppLog.record("sensor", "co2 air refused id=\(sessionID.uuidString): \(error)")
        }
        sessions[index].air = saved
        saveSessions()
    }

    /// Task b97: Use the Rough Answer on a stopped reading's page. The rise's answer becomes the reading's, rough,
    /// until Leave It Out or a later Work Out that finds a fall.
    func useRoughAnswer(of sessionID: UUID) {
        guard workingOutAirOf == nil, let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let used = sessions[index].air?.usingRoughAnswer() else { return }
        sessions[index].air = used
        saveSessions()
        AppLog.record("sensor", "co2 rough answer used id=\(sessionID.uuidString) \(Self.rateAndRange(used.exchange))")
    }

    /// Task b97: Leave It Out, the way back, with no dialog: the offer comes back as it was.
    func leaveOutRoughAnswer(of sessionID: UUID) {
        guard workingOutAirOf == nil, let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let left = sessions[index].air?.leavingOutRoughAnswer() else { return }
        sessions[index].air = left
        saveSessions()
        AppLog.record("sensor", "co2 rough answer left out id=\(sessionID.uuidString) \(Self.rateAndRange(left.riseAnswer))")
    }

    private static func rateAndRange(_ result: AirExchangeResult?) -> String {
        let rate = result?.ratePerHour.map { String(format: "%.2f", $0) } ?? "none"
        let range = result?.rateRange.map { String(format: "%.2f to %.2f", $0.lowerBound, $0.upperBound) } ?? "none"
        return "rate=\(rate) range=\(range)"
    }

    /// Build 84: what the running reading still needs, by the free-background method (`CO2ReadingCoach`). The page
    /// asks every minute and on Stop; the answer is kept until a minute or a reading is added, so a 12 hour reading's
    /// look runs once a minute at most.
    func coachLook(of session: CO2Session, minutes: [CO2SessionMinute]) -> CO2ReadingCoach.Look {
        // N5: the openings again on the minute tick, read in the background; the next look uses them.
        if runningAirChangesReadAt.map({ Date().timeIntervalSince($0) >= CO2Clock.realSeconds(60) }) ?? true {
            runningAirChangesReadAt = Date()
            Task { await refreshRunningAirChanges() }
        }
        let nearPeople = placementCheck(of: session)?.monitorNearPeople ?? false
        let key = LookKey(session: session.id, minutes: minutes.count, readingsHeld: readings.count, airChanges: runningAirChanges, volume: roomVolume, nearPeople: nearPeople)
        if let lastLook, lastLook.key == key { return lastLook.look }
        var memory = lookMemory?.session == session.id ? lookMemory?.memory ?? CO2ReadingCoach.Memory() : CO2ReadingCoach.Memory()
        let look = CO2ReadingCoach.assess(minutes: minutes, volumeCubicMeters: roomVolume, airChangedAt: runningAirChanges, monitorNearPeople: nearPeople,
                                          memory: &memory).look
        lookMemory = (session.id, memory)
        lastLook = (key, look)
        return look
    }

    /// The openings the room's log holds since the running reading began.
    private func refreshRunningAirChanges() async {
        guard let session = running else {
            runningAirChanges = []
            return
        }
        guard let logs = OpeningStateLogStorage.logStore(for: store),
              let log = try? await logs.loadOpeningStateLog(projectID: projectID, roomID: roomID) else { return }
        // The reading may have stopped, or another begun, while the log was read.
        guard running?.id == session.id else { return }
        runningAirChanges = CO2AirPrefill.airChanges(log: log, start: session.startedAt, stop: CO2Clock.now())
    }

    /// The first clear fall of a finished reading's kept minutes.
    /// The fall a finished reading's form asks "What happened?" about. b87 fix round 1 (B1): the one the running page
    /// used when it said there was enough (`CO2ReadingCoach.fallToAsk`), otherwise the first clear fall as before.
    func fallToAsk(of session: CO2Session) -> CO2Fall? {
        let held = readings.count
        let openings = finishedOpenings[session.id] ?? []
        if let kept = finishedFalls[session.id], kept.readings == held, kept.openings == openings, kept.volume == roomVolume { return kept.fall }
        let fall = CO2ReadingCoach.fallToAsk(minutes: minutes(of: session), volumeCubicMeters: roomVolume, airChangedAt: openings,
                                             monitorNearPeople: placementCheck(of: session)?.monitorNearPeople ?? false)
        finishedFalls[session.id] = (held, openings, roomVolume, fall)
        return fall
    }

    /// The openings the room's log holds inside a finished reading, for `fallToAsk`.
    func loadOpenings(of session: CO2Session) async {
        guard let stop = session.stoppedAt, let logs = OpeningStateLogStorage.logStore(for: store),
              let log = try? await logs.loadOpeningStateLog(projectID: projectID, roomID: roomID) else { return }
        finishedOpenings[session.id] = CO2AirPrefill.airChanges(log: log, start: session.startedAt, stop: stop)
    }

    /// Saves the answer to the question about a fall, right away: it's never asked twice. The people and
    /// times stay what Work out last used, and the row comes back with the form.
    func saveFallAnswer(of sessionID: UUID, question: CO2SessionAir.FallQuestion?) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), let question else { return }
        sessions[index].air = CO2SessionAir.answered(question, to: sessions[index].air)
        saveSessions()
        AppLog.record("sensor", "co2 fall question id=\(sessionID.uuidString) suggested=\(question.suggestedAt) from=\(question.fromPPM) to=\(question.toPPM) answer=\(question.answer.rawValue)")
    }

    /// What the fit said when it last refused this reading.
    func airNote(of sessionID: UUID) -> String? {
        let saved = sessions.first { $0.id == sessionID }?.air?.refusal
        // Asked to scan, and scanned since.
        if saved == CO2AirRules.Refusal.noRoomSize.rawValue, roomVolume != nil { return nil }
        return CO2SessionText.savedRefusalLine(saved)
    }

    /// Why this reading can't give the fresh air, whoever was in the room. The fit's own guards.
    func whyNoAir(of session: CO2Session) -> CO2AirRules.Refusal? {
        let held = readings.count
        // Review of task 98: a clock move noted after the answer was kept (a log download that added no rows) asks again.
        if session.stoppedAt != nil, let kept = finishedWhyNot[session.id], kept.readings == held, kept.volume == roomVolume,
           kept.clockMoved == session.clockMovedSeconds { return kept.refusal }
        let refusal = CO2AirRules.whyNot(minutes: minutes(of: session), volumeCubicMeters: roomVolume, sensorIntervalSeconds: session.sensorIntervalSeconds,
                                         clockMovedSeconds: session.clockMovedSeconds)
        if session.stoppedAt != nil { finishedWhyNot[session.id] = (held, roomVolume, session.clockMovedSeconds, refusal) }
        return refusal
    }

    /// The window, door, or fan changes the room's log already knows inside this reading.
    func prefilledAirChanges(of session: CO2Session) async -> [Date] {
        guard let stop = session.stoppedAt, let logs = OpeningStateLogStorage.logStore(for: store),
              let log = try? await logs.loadOpeningStateLog(projectID: projectID, roomID: roomID) else { return [] }
        return CO2AirPrefill.leavingEnoughBeside(CO2AirPrefill.airChanges(log: log, start: session.startedAt, stop: stop), minutes: minutes(of: session))
    }

    /// Where this reading's sensor sat in the scanned room, nil when it wasn't placed with the camera.
    func placementCheck(of session: CO2Session) -> MonitorPlacementCheck? {
        guard session.placement.isPlaced else { return nil }
        return MonitorPlacementCheck.check(position: session.placement.position, statedHeightMeters: session.placement.heightMeters,
                                           geometry: roomGeometryInTheScanFrame, vents: roomVents)
    }

    /// Review of task 111: a scan or a camera screen of the room closed, so the scan is read again, and with it the spot
    /// placed at the end of the scan (a scan started from the room screen ends after this model loaded).
    func reloadTheScan() async {
        await refreshRoomVolume()
    }

    private func refreshRoomVolume() async {
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        roomGeometry = geometry
        roomGeometryInTheScanFrame = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        // Task 133: in the scan's frame, as `roomGeometryInTheScanFrame`, for the sensor's check.
        roomVents = (try? await store.loadAnnotationsInTheScanFrame(projectID: projectID, roomID: roomID))?.hvac ?? []
        var volume = geometry?.dimensions?.volumeCubicMeters
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(CO2ShotSeed.noRoomSizeArgument) { volume = nil }
        #endif
        if volume != roomVolume { roomVolume = volume }
        let isRough = volume != nil && geometry?.dimensions?.volumeIsApproximate == true
        if isRough != roomVolumeIsRough { roomVolumeIsRough = isRough }
        // Review of task 111: the spot is read with the scan, so one saved after this model loaded reaches the next
        // reading, and a newer scan of the room clears the spot of the scan it replaced.
        refreshSpotFromTheScan()
    }

    /// Task 111: the spot placed on the Room Scanned screen of the room's scan as it is now, that no reading has started
    /// from yet (`CO2SensorSpotFromTheScan.waiting`). Task 117: only for 24 hours after it was placed (the iPad's own
    /// clock, not the test clock of the CO2 page); a spot found older is marked in its file, which stays as a record, and
    /// the Start a Reading sheet opens as if nothing was placed. The sheet asks again as it opens, so a page left open
    /// past the 24 hours doesn't offer it.
    func refreshSpotFromTheScan(now: Date = Date()) {
        let spot = directory.flatMap { CO2SensorSpotFromTheScan.load(from: $0) }
        let capturedAt = roomGeometry?.capturedAt
        if let directory, let marked = CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: capturedAt, now: now) {
            do {
                try marked.save(to: directory)
                AppLog.record("sensor", "co2 sensor spot from the scan not used reason=\(marked.notUsedBecause?.rawValue ?? "none") placedAt=\(marked.placedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none") room=\(roomID.uuidString)")
                onChange()
            } catch {
                AppLog.record("sensor", "co2-sensor-spot.json not saved room=\(roomID.uuidString): \(error.localizedDescription)")
            }
        }
        let waiting = CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: capturedAt, now: now)
        guard waiting != spotFromTheScan else { return }
        AppLog.record("sensor", "co2 sensor spot from the scan \(waiting == nil ? "none for this scan" : "waits") room=\(roomID.uuidString)")
        spotFromTheScan = waiting
    }

    /// b87b: the scanned floor's height in the room's scan, the floor `MonitorPlacementCheck` reads, for the start
    /// sheet's height box. Nil without a scan.
    var floorY: Float? { roomGeometry?.floorY }

    /// The minutes of a session up to its stop, or up to now while it runs.
    func minutes(of session: CO2Session, now: Date = CO2Clock.now()) -> [CO2SessionMinute] {
        let held = readings.count
        if session.stoppedAt != nil, let kept = finishedMinutes[session.id], kept.readings == held { return kept.minutes }
        let minutes = CO2SessionRules.minutes(start: session.startedAt, stop: session.stoppedAt ?? now, sensorID: session.sensorID, readings: readings.filter { $0.session.id == session.id })
        if session.stoppedAt != nil { finishedMinutes[session.id] = (held, minutes) }
        return minutes
    }

    private func quality(of session: CO2Session) -> CO2SessionQuality {
        CO2SessionQuality(minutes(of: session))
    }

    // MARK: The sensor's interval

    /// Task 89: "Set to 1 minute" for a sensor that logs less often.
    /// Gets a chosen sensor ready, once, if it still needs it. Nothing to tap. Audit CO2UI-4: one at a time; a sensor
    /// chosen while another is being set up is set up when that one ends (the last choice wins), and Start waits.
    func prepare(_ sensor: CO2SensorInRange) async {
        switch setupQueue.chose(sensor.id) {
        case .waitForTheOne, .alreadyUnderWay: return
        case .setUpNow: break
        }
        var current: CO2SensorInRange? = sensor
        while let sensor = current {
            await prepareOne(sensor)
            current = nil
            while current == nil, let next = setupQueue.ended() {
                current = sensorsInRange.first { $0.id == next }
            }
        }
    }

    /// A setup runs or a chosen sensor waits for one: Start waits for it.
    var setupHoldsStart: Bool { setupQueue.holdsStart || preparing != nil }

    private func prepareOne(_ sensor: CO2SensorInRange) async {
        await refreshRunningReadings()
        // The sensor's log still holds that reading's minutes, and setup rewrites the log.
        guard readingsElsewhere(on: sensor.id).isEmpty else { return }
        guard preparing == nil, preparedIntervals[sensor.id] == nil,
              AranetSetup.isNeeded(sharesReadings: sensor.sharesReadings, intervalSeconds: sensor.intervalSeconds) else { return }
        preparing = sensor.id
        setupFailed = nil
        defer { preparing = nil }
        // One connection at a time: a read that started by itself ends first.
        await waitingLogTask?.value
        do {
            let outcome = try await scanner.prepare(sensor.id) { [weak self] log in
                // The room is gone: the log has nowhere to go, so the sensor's copy stays as it is.
                guard let self else { throw CO2SensorError.noLog }
                try await self.keepBeforeSetup(log, sensorID: sensor.id)
            }
            if outcome.intervalSeconds > 0 { reportedIntervals[sensor.id] = outcome.intervalSeconds }
            if outcome.isDone {
                preparedIntervals[sensor.id] = outcome.intervalSeconds
            } else {
                setupFailed = sensor.id
                failedSetups[sensor.id, default: 0] += 1
            }
            if let refusal = outcome.logRefusal {
                AppLog.record("sensor", "setup left the interval alone sensor=\(sensor.id): \(refusal)")
            }
            AppLog.record("sensor", "setup \(outcome.isDone ? "done" : "not done") sensor=\(sensor.id) smartHome=\(outcome.smartHomeOn) interval=\(outcome.intervalSeconds)")
        } catch {
            setupFailed = sensor.id
            failedSetups[sensor.id, default: 0] += 1
            AppLog.record("sensor", "setup refused sensor=\(sensor.id): \(String(describing: error))")
        }
    }

    /// What the sensor held just before its interval changes: the whole download goes into its own
    /// file, and any finished session of this room still waiting for this sensor's log gets its
    /// minutes. A file that can't be saved throws, and the interval stays as it was.
    private func keepBeforeSetup(_ log: [CO2Reading], sensorID: String) async throws {
        AppLog.record("sensor", "log downloaded before setup sensor=\(sensorID) readings=\(log.count)")
        // Asked again: this may run before `load` has finished.
        if !log.isEmpty {
            guard let folder = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) else {
                throw CO2SensorError.noLog
            }
            let url = try CO2SensorLogFile.save(log, sensorID: sensorID, at: CO2Clock.now(), to: folder)
            AppLog.record("sensor", "log before setup saved file=\(url.lastPathComponent) room=\(roomID.uuidString)")
            onChange()
        }
        try keepWaiting(log, sensorID: sensorID)
        // Audit CO2UI-9: finished readings of other rooms still waiting for this sensor's log get their minutes
        // from the same download, since the setup rewrites the log on the sensor.
        for other in await CO2RunningReadings.waitingForLog(sensorID: sensorID, exceptRoom: roomID, store: store, kept: Self.keptSessions) {
            let room = RoomSensorModel(projectID: other.projectID, roomID: other.roomID, store: store, scanner: scanner, reminders: reminders, listens: false, onChange: onChange)
            await room.load()
            try room.keepWaiting(log, sensorID: sensorID)
            AppLog.record("sensor", "log before setup kept for another room id=\(other.id.uuidString) room=\(other.roomID.uuidString)")
        }
    }

    /// The minutes of a download for this room's finished readings of the sensor still waiting for their log.
    func keepWaiting(_ log: [CO2Reading], sensorID: String) throws {
        for session in AranetSetup.sessionsWaitingForLog(sessions, sensorID: sensorID) {
            try keep(log, for: session)
        }
    }

    // MARK: Keeping

    private func choose(_ sensor: CO2SensorInRange, at now: Date) {
        let record = ChosenCO2Sensor(sensorID: sensor.id, peripheralID: sensor.peripheralID, chosenAt: now)
        chosen = record
        if let directory {
            do {
                try record.save(to: directory)
            } catch {
                AppLog.record("sensor", "chosen sensor not saved room=\(roomID.uuidString): \(error.localizedDescription)")
            }
        } else {
            Self.memory[roomID, default: Memory()].chosen = record
        }
    }

    private func saveSessions() {
        if sessionsFileIsHeld {
            AppLog.record("sensor", "co2-sessions.json not saved, it couldn't be opened room=\(roomID.uuidString)")
        } else if let directory {
            do {
                try CO2SessionsFile.save(sessions, to: directory)
                if saveWatch.sessionsUnsaved { saveWatch.sessionsSaved(true) }
            } catch {
                saveWatch.sessionsSaved(false)
                AppLog.record("sensor", "co2-sessions.json not saved room=\(roomID.uuidString): \(error.localizedDescription)")
            }
        } else {
            Self.memory[roomID, default: Memory()].sessions = sessions
        }
        onChange()
    }

    /// Only a running session's sensor is noted, and only from the session's start on.
    private func noteAdvertisement(_ sensor: CO2SensorInRange) {
        if sensor.id == running?.sensorID {
            lookForGapOnThePage()
            catchUpIfDue()
        }
        readWaitingLogIfDue(sensor)
        guard let session = running, sensor.id == session.sensorID, let reading = sensor.reading,
              var live = CO2Reading(reading, sensorID: sensor.id, now: sensor.seenAt),
              live.time >= session.startedAt,
              CO2ReadingsJoin.isNewMeasurement(lastTime: lastLiveTime, time: live.time) else { return }
        live.session = .session(session.id)
        do {
            try append([live])
            lastLiveTime = live.time
        } catch {
            AppLog.record("sensor", "readings not saved room=\(roomID.uuidString): \(error.localizedDescription)")
        }
    }

    @discardableResult
    private func append(_ new: [CO2Reading]) throws -> Int {
        var added = 0
        if let directory {
            // Audit CO2UI-6: nothing new for what this screen holds (the file only grows) touches no file, and an
            // append hands back the file's readings instead of a second read.
            let new = saveWatch.toSave(with: new)
            guard !CO2ReadingsFile.additions(to: readings, adding: new).isEmpty else { return 0 }
            do {
                let result = try CO2ReadingsFile.appending(new, to: directory)
                added = result.added
                readings = result.all
                if !saveWatch.unsavedReadings.isEmpty { saveWatch.readingsSaved() }
            } catch {
                // Audit CO2UI-7: written with the next readings, and the page says so meanwhile.
                saveWatch.readingsFailed(CO2ReadingsFile.additions(to: readings, adding: new))
                throw error
            }
        } else {
            let additions = CO2ReadingsFile.additions(to: readings, adding: new)
            added = additions.count
            readings += additions
            Self.memory[roomID, default: Memory()].readings = readings
        }
        if added > 0 { onChange() }
        return added
    }

    // MARK: When the iPad listens

    func roomScreenAppeared() {
        roomScreenShows = true
        updateScanning()
    }

    func roomScreenDisappeared() {
        roomScreenShows = false
        quietTask?.cancel()
        updateScanning()
    }

    /// The CO2 page counts as a screen of the room, and opening it may ask for Bluetooth.
    func pageAppeared() {
        pageShows = true
        pageWasOpened = true
        updateScanning()
        catchUpRunningSession()
        Task {
            await refreshRoomVolume()
            await refreshRunningAirChanges()
        }
    }

    func pageDisappeared() {
        pageShows = false
        updateScanning()
    }

    /// The camera started or stopped (the session holds this room, or not).
    func cameraRuns(_ runs: Bool) {
        quietTask?.cancel()
        cameraStartedAt = runs ? Date() : nil
        updateScanning()
        if runs {
            // Look again when the camera's first seconds are over.
            quietTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(AranetScanRules.quietSecondsAfterCameraStart))
                guard !Task.isCancelled else { return }
                self?.updateScanning()
            }
        }
    }

    private func updateScanning() {
        guard listens else { return }
        let screen: CO2SensorScreen
        if let cameraStartedAt {
            screen = .cameraScreen(secondsSinceCameraStarted: Date().timeIntervalSince(cameraStartedAt))
        } else if roomScreenShows || pageShows {
            screen = .roomScreen
        } else {
            screen = .none
        }
        // On a camera screen the iPad listens only while a session runs (its readings count).
        if AranetScanRules.scans(screen: screen, sensorChosen: running != nil) {
            scanner.startScanning(askingPermission: pageWasOpened || running != nil)
        } else {
            scanner.stopScanning()
        }
    }
}
