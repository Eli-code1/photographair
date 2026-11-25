#if DEBUG
import Foundation
import IndoorAirMapperCore

/// `-seedCO2SensorSpots` (debug builds): made-up readings in the demo classroom for the UI tests of the review: a
/// running reading's sensor by the window end of the room, two past readings at one spot on the table, one past
/// reading by the door side, one not placed, and one whose position isn't finite (which the placement makes "not
/// placed", review of task 99). So three markers. Task 99 (audit TEST-2): on a test store on disk they go into the
/// room's co2-sessions.json.
@MainActor
enum CO2SensorSpotSeeder {
    static let launchArgument = "-seedCO2SensorSpots"

    static func seedIfRequested(arguments: [String], store: any ProjectStoring) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            guard let project = try await store.listProjects().first(where: { $0.project.name == DemoClassroom.projectName })?.project,
                  let room = try await store.roomSummaries(projectID: project.id).first?.room else {
                AppLog.record("sensor", "made-up CO2 readings not seeded: no demo room")
                return
            }
            let made = sessions(roomID: room.id)
            if let directory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id) {
                // Review of task 99: never into the app's own store, only a test store on disk.
                guard HVACCandidateDebugStore.seedsMayWrite(arguments: arguments, directory: directory) else {
                    AppLog.record("sensor", "made-up CO2 readings not seeded: not a test store")
                    return
                }
                try CO2SessionsFile.save(made, to: directory)
            } else {
                RoomSensorModel.debugKeep(sessions: made, roomID: room.id)
            }
        } catch {
            AppLog.record("sensor", "made-up CO2 readings not seeded: \(error.localizedDescription)")
        }
    }

    private static func sessions(roomID: UUID) -> [CO2Session] {
        let now = Date()
        func session(_ position: CodableVector3?, hoursAgo: Double, running: Bool = false) -> CO2Session {
            let started = now.addingTimeInterval(-hoursAgo * 3600)
            var session = CO2Session(roomID: roomID, sensorID: "Aranet4 00000", purpose: .spotReading, startedAt: started, placement: CO2SensorPlacement(position: position, heightMeters: nil), notes: "")
            if !running { session.stoppedAt = started.addingTimeInterval(1800) }
            return session
        }
        return [
            session(CodableVector3(x: 2.6, y: 1.1, z: -1.8), hoursAgo: 0.5, running: true),
            session(CodableVector3(x: -0.4, y: 0.8, z: 0.9), hoursAgo: 48),
            session(CodableVector3(x: -0.36, y: 0.8, z: 0.93), hoursAgo: 24),
            session(CodableVector3(x: -2.8, y: 1.4, z: 1.9), hoursAgo: 72),
            session(nil, hoursAgo: 96),
            session(CodableVector3(x: .nan, y: 1, z: 0), hoursAgo: 120),
        ]
    }
}
#endif
