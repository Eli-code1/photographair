import Foundation
import IndoorAirMapperCore

/// Used by the `-seedDemoProject` launch argument and the Settings "Load Demo Project" button.
enum DemoSeeder {
    /// Safe to call twice: the demo uses fixed ids, so installing it again would overwrite a demo
    /// project the researcher may have edited. If one is already there, it is left alone. Audit GEOM-4: found by its
    /// fixed id, not its name. Audit APP-15: an install cut short is finished (`DemoClassroom.installIfNeeded`).
    static func seed(into store: any ProjectStoring) async throws {
        let bundle: DemoProjectBundle
        switch try await DemoClassroom.installIfNeeded(into: store) {
        case .alreadyThere:
            return
        case .installed(let installed):
            bundle = installed
        case .repaired(let repaired):
            AppLog.record("app", "demo project finished after an install that was cut short")
            bundle = repaired
        }
        await addCO2Reading(to: bundle, store: store)
    }

    /// Task b103: the demo room's one finished CO2 reading, made up (`DemoClassroom.co2Reading`), so the CO2 page, its
    /// answer and the Airflow tab of Review in 3D show something without a sensor (App Review). It goes in the room's
    /// folder; a store without files (UI tests) keeps it where the room's CO2 page keeps its readings for the launch.
    /// A reading that can't be added leaves the demo as it is: the project is already there.
    private static func addCO2Reading(to bundle: DemoProjectBundle, store: any ProjectStoring) async {
        guard let reading = DemoClassroom.co2Reading(for: bundle, now: Date()) else { return }
        let room = bundle.room.id.uuidString
        guard let directory = await store.roomDirectoryURL(projectID: bundle.project.id, roomID: bundle.room.id) else {
            await RoomSensorModel.keep(sample: reading)
            AppLog.record("sensor", "demo co2 reading kept for this launch room=\(room)")
            return
        }
        do {
            let added = try DemoClassroom.saveCO2Reading(reading, in: directory)
            AppLog.record("sensor", "demo co2 reading \(added ? "added" : "already there") room=\(room)")
        } catch {
            AppLog.record("sensor", "demo co2 reading not added room=\(room): \(error.localizedDescription)")
        }
    }
}
