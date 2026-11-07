import Foundation

extension CO2AirRules {
    /// Build 79: the reading whose fresh air the Airflow tab of Review in 3D shows. Of the stopped readings
    /// with an answer the CO2 page shows (the new method's rate since task b85j), the one that stopped last.
    /// Nil when there's none, and then the tab shows nothing about CO2.
    public static func newestAnswer(in sessions: [CO2Session]) -> CO2Session? {
        sessions
            .filter { session in
                guard session.stoppedAt != nil, let air = session.air else { return false }
                // Task b85j: only the new answer's rate. A reading worked out before it shows no number anywhere.
                return AirExchangeText.panelAnswer(for: air) != nil
            }
            .max { ($0.stoppedAt ?? .distantPast) < ($1.stoppedAt ?? .distantPast) }
    }
}
