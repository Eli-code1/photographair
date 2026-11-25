import Foundation

/// Build 75: one sensor has one running reading, across all rooms. Found on the owner's iPad: a
/// reading started in room D893 on Aranet4 003CA was never stopped, and another started on the same
/// sensor in room A882 a minute later. A room only knows its own readings, so this looks through
/// the room folders of the store.

/// A reading that hasn't been stopped, and the room it belongs to.
public struct CO2RunningReading: Equatable, Identifiable, Sendable {
    public var projectID: UUID
    public var roomID: UUID
    public var roomName: String
    public var session: CO2Session

    public var id: UUID { session.id }

    public init(projectID: UUID, roomID: UUID, roomName: String, session: CO2Session) {
        self.projectID = projectID
        self.roomID = roomID
        self.roomName = roomName
        self.session = session
    }
}

public enum CO2OneSensorRule {
    /// The readings that hold this sensor in other rooms, oldest first. Builds before this rule
    /// could leave more than one.
    public static func runningElsewhere(sensorID: String, roomID: UUID, among running: [CO2RunningReading]) -> [CO2RunningReading] {
        running
            .filter { $0.session.sensorID == sensorID && $0.roomID != roomID }
            .sorted { $0.session.startedAt < $1.session.startedAt }
    }
}

public enum CO2RunningReadings {
    /// The running readings of every room of the store. `kept` holds the sessions of a store
    /// without files (UI tests), by room. A file that can't be read is logged and counts as none.
    public static func all(store: any ProjectStoring, kept: [UUID: [CO2Session]] = [:]) async -> [CO2RunningReading] {
        guard let projects = try? await store.listProjects() else {
            AppLog.record("sensor", "running readings not looked for: the projects can't be listed")
            return []
        }
        var found: [CO2RunningReading] = []
        for project in projects {
            found += await ofProject(project.id, store: store, kept: kept)
        }
        return found
    }

    /// Audit CO2UI-9: the finished readings of this sensor in other rooms of every project whose minutes haven't come
    /// off the sensor yet. A setup that rewrites the sensor's log hands them their minutes from its download first.
    public static func waitingForLog(sensorID: String, exceptRoom roomID: UUID, store: any ProjectStoring, kept: [UUID: [CO2Session]] = [:]) async -> [CO2RunningReading] {
        guard let projects = try? await store.listProjects() else { return [] }
        var found: [CO2RunningReading] = []
        for project in projects {
            for summary in await rooms(of: project.id, store: store) where summary.id != roomID {
                let sessions = await sessions(ofRoom: summary.id, projectID: project.id, store: store, kept: kept)
                found += AranetSetup.sessionsWaitingForLog(sessions, sensorID: sensorID).filter(\.isWaitingForLog).map {
                    CO2RunningReading(projectID: project.id, roomID: summary.id, roomName: summary.room.name, session: $0)
                }
            }
        }
        return found
    }

    /// The running readings of one project, for its list of rooms.
    public static func ofProject(_ projectID: UUID, store: any ProjectStoring, kept: [UUID: [CO2Session]] = [:]) async -> [CO2RunningReading] {
        var found: [CO2RunningReading] = []
        for summary in await rooms(of: projectID, store: store) {
            let sessions = await sessions(ofRoom: summary.id, projectID: projectID, store: store, kept: kept)
            found += sessions.filter(\.isRunning).map {
                CO2RunningReading(projectID: projectID, roomID: summary.id, roomName: summary.room.name, session: $0)
            }
        }
        return found
    }

    /// Every reading of a room, read just before the room is deleted, so its reminder goes too.
    public static func sessions(ofRoom roomID: UUID, projectID: UUID, store: any ProjectStoring, kept: [UUID: [CO2Session]] = [:]) async -> [CO2Session] {
        guard let folder = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) else {
            return kept[roomID] ?? []
        }
        do {
            return try CO2SessionsFile.load(from: folder)
        } catch {
            AppLog.record("sensor", "co2-sessions.json not readable room=\(roomID.uuidString): \(error.localizedDescription)")
            return []
        }
    }

    /// Every reading of a project, read just before the project is deleted.
    public static func sessions(ofProject projectID: UUID, store: any ProjectStoring, kept: [UUID: [CO2Session]] = [:]) async -> [CO2Session] {
        var found: [CO2Session] = []
        for summary in await rooms(of: projectID, store: store) {
            found += await sessions(ofRoom: summary.id, projectID: projectID, store: store, kept: kept)
        }
        return found
    }

    private static func rooms(of projectID: UUID, store: any ProjectStoring) async -> [RoomSummary] {
        do {
            return try await store.roomSummaries(projectID: projectID)
        } catch {
            AppLog.record("sensor", "running readings not looked for project=\(projectID.uuidString): \(error.localizedDescription)")
            return []
        }
    }
}
