import Foundation

extension CO2AirRules {
    /// Build 79: the reading whose fresh air the Airflow tab of Review in 3D shows. Of the stopped readings
    /// with numbers that fit their readings (what the CO2 page shows as its answer), the one that stopped last.
    /// Nil when there's none, and then the tab shows nothing about CO2.
    public static func newestAnswer(in sessions: [CO2Session]) -> CO2Session? {
        sessions
            .filter { $0.stoppedAt != nil && $0.air?.estimate?.fitsTheReadings == true }
            .max { ($0.stoppedAt ?? .distantPast) < ($1.stoppedAt ?? .distantPast) }
    }
}
