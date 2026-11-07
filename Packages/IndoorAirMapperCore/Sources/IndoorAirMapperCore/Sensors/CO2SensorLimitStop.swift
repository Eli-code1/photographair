import Foundation

/// Build 84 (the owner asked why a reading can't stop by itself): a running reading whose last safe date
/// (`CO2LogLimit.lastSafeDate`) has passed counts as stopped at that date, even when the app was closed then.
/// Past it, the Aranet4's log writes over the reading's first minutes, one a minute. After the stop it is like any
/// reading the person stopped: it waits for its log, and the iPad reads it as soon as it hears the sensor. An
/// unknown interval counts as the shortest the app sets, so the date comes early rather than late.
public enum CO2SensorLimitStop {
    public struct Outcome: Equatable, Sendable {
        /// Every session, those that reached their date stopped at it; the rest as they were, in the same order.
        public var sessions: [CO2Session]
        /// The ids of the sessions stopped just now, in their order.
        public var stopped: [UUID]
    }

    /// A reading in another room's folder that the sweep stopped and saved.
    public struct Stopped: Equatable, Sendable {
        public var projectID: UUID
        public var roomID: UUID
        public var session: CO2Session
    }

    /// Running, and its date has come. A clock that went back (now before the start) stops nothing.
    public static func isDue(_ session: CO2Session, now: Date) -> Bool {
        guard session.isRunning, now >= session.startedAt else { return false }
        return now >= CO2LogLimit.lastSafeDate(for: session)
    }

    /// Stops every running reading whose date has come, at that date (never at `now`), marks it, and works out its
    /// quality from its own readings among `readings`, as a Stop would. A reading stopped by hand is never touched.
    public static func apply(_ sessions: [CO2Session], readings: [CO2Reading], now: Date) -> Outcome {
        var result = sessions
        var stopped: [UUID] = []
        for index in result.indices where isDue(result[index], now: now) {
            let stop = CO2LogLimit.lastSafeDate(for: result[index])
            result[index].stoppedAt = stop
            result[index].stoppedBySensorLimit = true
            let session = result[index]
            let own = readings.filter { $0.session.id == session.id }
            result[index].quality = CO2SessionQuality(CO2SessionRules.minutes(start: session.startedAt, stop: stop, sensorID: session.sensorID, readings: own))
            stopped.append(session.id)
        }
        return Outcome(sessions: result, stopped: stopped)
    }

    /// When the next running reading reaches its date, for the timer while the app is open. Nil with none running.
    public static func nextDate(_ sessions: [CO2Session]) -> Date? {
        sessions.filter(\.isRunning).map(CO2LogLimit.lastSafeDate(for:)).min()
    }

    /// Every room folder of the store, except the rooms in `skipping` (open on screen: their own model stops
    /// them and saves, so two copies never write one file). Each room's sessions are read, stopped and saved
    /// without a pause between, on the main actor where the screens save theirs. A file that can't be read is
    /// left alone, as everywhere else. A store without files has nothing here: the app keeps those in memory.
    @MainActor
    public static func sweep(store: any ProjectStoring, now: Date, skipping: Set<UUID> = []) async -> [Stopped] {
        guard let projects = try? await store.listProjects() else {
            AppLog.record("sensor", "co2 readings past the sensor's limit not looked for: the projects can't be listed")
            return []
        }
        var found: [Stopped] = []
        for project in projects {
            guard let rooms = try? await store.roomSummaries(projectID: project.id) else { continue }
            for room in rooms where !skipping.contains(room.id) {
                guard let folder = await store.roomDirectoryURL(projectID: project.id, roomID: room.id) else { continue }
                found += stopInFolder(folder, projectID: project.id, roomID: room.id, now: now)
            }
        }
        return found
    }

    @MainActor
    private static func stopInFolder(_ folder: URL, projectID: UUID, roomID: UUID, now: Date) -> [Stopped] {
        let sessions: [CO2Session]
        do {
            sessions = try CO2SessionsFile.load(from: folder)
        } catch {
            AppLog.record("sensor", "co2-sessions.json not readable for the sensor's limit room=\(roomID.uuidString): \(error.localizedDescription)")
            return []
        }
        guard sessions.contains(where: { isDue($0, now: now) }) else { return [] }
        let readings = (try? CO2ReadingsFile.load(from: folder)) ?? []
        let outcome = apply(sessions, readings: readings, now: now)
        do {
            try CO2SessionsFile.save(outcome.sessions, to: folder)
        } catch {
            AppLog.record("sensor", "co2-sessions.json not saved after the sensor's limit room=\(roomID.uuidString): \(error.localizedDescription)")
            return []
        }
        let stopped = outcome.sessions.filter { outcome.stopped.contains($0.id) }
        for session in stopped {
            AppLog.record("sensor", "co2 session stopped by itself at the sensor's limit id=\(session.id.uuidString) room=\(roomID.uuidString) by=sweep")
        }
        return stopped.map { Stopped(projectID: projectID, roomID: roomID, session: $0) }
    }
}
