import Foundation

/// Audit CO2UI-4: one sensor is set up at a time (setup holds its connection). A sensor chosen while another is being
/// set up waits and is set up when that one ends; before, it was never set up and Start was offered.
public struct CO2SetupQueue: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Set this one up now.
        case setUpNow
        /// Another sensor's setup is under way: this one follows when it ends.
        case waitForTheOne
        /// This sensor is the one being set up.
        case alreadyUnderWay
    }

    public private(set) var settingUp: String?
    public private(set) var next: String?

    public init() {}

    /// The person (or the sheet by itself) chose `sensorID`. The last choice wins.
    public mutating func chose(_ sensorID: String) -> Step {
        guard let settingUp else {
            settingUp = sensorID
            next = nil
            return .setUpNow
        }
        if settingUp == sensorID {
            next = nil
            return .alreadyUnderWay
        }
        next = sensorID
        return .waitForTheOne
    }

    /// The setup under way ended. Returns the sensor to set up next, now marked as being set up, or nil.
    public mutating func ended() -> String? {
        settingUp = next
        next = nil
        return settingUp
    }

    /// A setup runs or waits: Start waits for the chosen sensor's.
    public var holdsStart: Bool { settingUp != nil }
}
