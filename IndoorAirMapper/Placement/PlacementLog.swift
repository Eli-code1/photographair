import IndoorAirMapperCore

/// Where placement test lines are recorded. One function so it can be pointed at the flight recorder
/// (`AppLog.record("placement", ...)`, controller commit c5789dc) after the merge. Until then it writes to the app
/// log. The lines hold counts, ids, and the model's words about room geometry, never user notes or user IDs.
enum PlacementLog {
    static func record(_ line: String) {
        AppLog.app.info("placement \(line, privacy: .public)")
    }
}
