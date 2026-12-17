import Foundation

extension CO2AirRules {
    /// Show the newest good fall in Review. Otherwise use the newest rough fall or
    /// accepted rise. An offered rise has no result to show here.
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
