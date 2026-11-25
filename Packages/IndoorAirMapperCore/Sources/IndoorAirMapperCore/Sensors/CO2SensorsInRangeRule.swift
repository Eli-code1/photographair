import Foundation

/// Audit CO2UI-11: which sensors the list of sensors in range still shows. A sensor not heard for 5 minutes is gone,
/// and with Bluetooth off none is in range.
public enum CO2SensorsInRangeRule {
    public static let keepSeconds: TimeInterval = 300

    public static func isCurrent(seenAt: Date, now: Date, radioIsOn: Bool) -> Bool {
        radioIsOn && now.timeIntervalSince(seenAt) < keepSeconds
    }
}
