#if DEBUG
import Foundation
import IndoorAirMapperCore

/// `-seedCO2SensorSpots` (debug builds, store without files): made-up readings in the demo
/// classroom for the UI tests of the review: a running reading's sensor by the window end of the
/// room, two past readings at one spot on the table, one past reading by the door side, one not
/// placed, and one whose position isn't finite. So three markers.
@MainActor
enum CO2SensorSpotSeeder {
    static let launchArgument = "-seedCO2SensorSpots"

    static func seedIfRequested(arguments: [String], store: any ProjectStoring) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            guard let project = try await store.listProjects().first(where: { $0.project.name == DemoClassroom.projectName })?.project,
                  let room = try await store.roomSummaries(projectID: project.id).first?.room,
                  await store.roomDirectoryURL(projectID: project.id, roomID: room.id) == nil else {
                AppLog.record("sensor", "made-up CO2 readings not seeded: no demo room in a store without files")
                return
            }
            RoomSensorModel.debugKeep(sessions: sessions(roomID: room.id), roomID: room.id)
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
