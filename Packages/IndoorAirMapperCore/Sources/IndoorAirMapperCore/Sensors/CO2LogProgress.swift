import Foundation

/// Task b85: how far along the reading of the sensor's log is. The download asks for each
/// parameter in turn, so what has arrived is counted across all of them, over the total
/// times the number of parameters. Before the sensor has said its total, nothing is known and
/// the screen shows only the working mark.
public struct CO2LogProgress: Equatable, Sendable {
    /// Values received so far, across all parameters.
    public var received: Int
    /// Readings the sensor holds, per parameter; 0 until it has said.
    public var total: Int
    public var parameters: Int

    public init(received: Int, total: Int, parameters: Int = AranetHistoryParameter.allCases.count) {
        self.received = received
        self.total = total
        self.parameters = parameters
    }

    /// From a download as it stands.
    public init(_ history: AranetHistory, parameters: Int = AranetHistoryParameter.allCases.count) {
        let received = AranetHistoryParameter.allCases.reduce(0) { $0 + history.received($1) }
        self.init(received: received, total: history.totalReadings, parameters: parameters)
    }

    /// The read has begun and the total isn't known yet.
    public static let starting = CO2LogProgress(received: 0, total: 0)

    /// The bar fills only when the total is known.
    public var isKnown: Bool { total > 0 && parameters > 0 }

    /// From 0 to 1.
    public var fraction: Double {
        guard isKnown else { return 0 }
        return min(max(Double(received) / Double(total * parameters), 0), 1)
    }

    /// The status line, in plain words.
    public var line: String {
        isKnown ? CO2SessionText.readingTheLog(percent: Int((fraction * 100).rounded())) : CO2SessionText.readingTheLog
    }
}
