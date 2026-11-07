import Foundation

extension CO2AirRules {
    /// Build 79: the reading whose fresh air the Airflow tab of Review in 3D shows. Of the stopped readings
    /// with an answer the CO2 page shows (the new method's rate; for a reading worked out before task b85j, a
    /// CAiMIRA number that fits its readings), the one that stopped last.
    /// Nil when there's none, and then the tab shows nothing about CO2.
    public static func newestAnswer(in sessions: [CO2Session]) -> CO2Session? {
        sessions
            .filter { session in
                guard session.stoppedAt != nil, let air = session.air else { return false }
                // Task b85j: the new answer's rate; the old rule only for a reading worked out before this build.
                if let exchange = air.exchange { return exchange.hasRate }
                return air.estimate?.fitsTheReadings == true
            }
            .max { ($0.stoppedAt ?? .distantPast) < ($1.stoppedAt ?? .distantPast) }
    }
}
