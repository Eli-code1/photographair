import Foundation

extension CO2AirRules {
    /// Build 79: the reading whose fresh air the Airflow tab of Review in 3D shows. Of the stopped readings
    /// with an answer the CO2 page shows (the new method's rate since task b85j), the one that stopped last.
    /// Nil when there's none, and then the tab shows nothing about CO2. Task b97 (design E): a firm answer from any
    /// reading wins over a newer rough one the person used; a rough one shows only when no reading has a firm one.
    public static func newestAnswer(in sessions: [CO2Session]) -> CO2Session? {
        let answered = sessions.compactMap { session -> (session: CO2Session, kind: AirExchangeText.AnswerKind)? in
            guard session.stoppedAt != nil, let air = session.air else { return nil }
            // Task b85j: only the new answer's rate. A reading worked out before it shows no number anywhere.
            guard let answer = AirExchangeText.panelAnswer(for: air) else { return nil }
            return (session, AirExchangeText.answerKind(answer))
        }
        let firm = answered.filter { $0.kind == .firm }
        return (firm.isEmpty ? answered : firm).map(\.session)
            .max { ($0.stoppedAt ?? .distantPast) < ($1.stoppedAt ?? .distantPast) }
    }
}
