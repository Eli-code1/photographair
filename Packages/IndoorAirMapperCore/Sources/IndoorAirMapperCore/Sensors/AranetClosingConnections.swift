import Foundation

/// Audit CO2UI-3: which Bluetooth callbacks end the download under way. The system says goodbye to a connection the
/// app closed some moments later, and a next download may have connected meanwhile. That goodbye, and any callback of
/// another sensor, must not end it.
public struct AranetClosingConnections: Equatable, Sendable {
    /// Per sensor (the iPad's handle for it), connections the app closed whose goodbye hasn't come yet.
    private var waiting: [String: Int] = [:]

    public init() {}

    /// The app closed a connection to `peripheralID` that was open or opening.
    public mutating func closed(_ peripheralID: String) {
        waiting[peripheralID, default: 0] += 1
    }

    /// A failed connect or a disconnect of `peripheralID` came in while the download of `downloading` runs (nil: none
    /// runs). True when it is the download's own connection that ended; the goodbye of a closed one is let go.
    public mutating func callbackEndsTheDownload(from peripheralID: String, downloading: String?) -> Bool {
        if let count = waiting[peripheralID], count > 0 {
            waiting[peripheralID] = count > 1 ? count - 1 : nil
            return false
        }
        return peripheralID == downloading
    }
}
