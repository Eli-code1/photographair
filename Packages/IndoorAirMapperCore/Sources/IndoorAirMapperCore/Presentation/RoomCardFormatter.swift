import Foundation

/// Text shown for each room in a project's room list (spec §11).
public enum RoomCardFormatter {
    public static func scanStatus(_ status: ScanStatus) -> String {
        switch status {
        case .complete: return "✓ Scan complete"
        case .notScanned: return "Not scanned yet"
        }
    }

    /// Design E (review D, D3): the one line under a room's name, "Scanned, 2 samplers, 3 vents",
    /// in words, not a green check mark.
    public static func rowLine(scanStatus: ScanStatus, samplerCount: Int, ventCount: Int) -> String {
        switch scanStatus {
        case .complete: return "Scanned, \(self.samplerCount(samplerCount)), \(hvacCount(ventCount))"
        case .notScanned: return "Not scanned yet"
        }
    }

    public static func samplerCount(_ count: Int) -> String {
        ProjectCardFormatter.counted(count, "sampler", "samplers")
    }

    public static func hvacCount(_ count: Int) -> String {
        ProjectCardFormatter.counted(count, "vent", "vents")
    }
}
