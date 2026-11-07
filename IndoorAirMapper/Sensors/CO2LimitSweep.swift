import Foundation
import IndoorAirMapperCore

/// Build 84: at launch, when the app comes to the front, and before the project screen shows which rooms are
/// reading, every running reading past its last safe date stops at that date and is saved (`CO2SensorLimitStop`).
/// A room open on screen stops its own through its model; the other rooms' files are changed here; a store without
/// files (UI tests) keeps its readings in memory.
@MainActor enum CO2LimitSweep {
    static func run(store: any ProjectStoring, when: String, onChange: () -> Void) async {
        let open = OpenRoomSensors.models
        for model in open { model.stopReadingsPastTheirLimit(when: when) }
        let openRooms = Set(open.map(\.roomID))
        let kept = RoomSensorModel.stopKeptReadingsPastTheirLimit(skipping: openRooms)
        let stopped = await CO2SensorLimitStop.sweep(store: store, now: CO2Clock.now(), skipping: openRooms)
        guard kept > 0 || !stopped.isEmpty else { return }
        AppLog.record("sensor", "co2 readings stopped by themselves at the sensor's limit files=\(stopped.count) kept=\(kept) when=\(when)")
        // The running reading's reminder no longer applies; the log's own follows the same rule as a Stop.
        let reminders = CO2ReadingReminders.make()
        for found in stopped { await reminders.afterStop(for: found.session) }
        onChange()
    }
}
