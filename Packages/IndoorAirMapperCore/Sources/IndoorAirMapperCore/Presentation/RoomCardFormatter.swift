import Foundation

/// Text shown for each room in a project's room list (spec §11).
public enum RoomCardFormatter {
    public static func scanStatus(_ status: ScanStatus) -> String {
        switch status {
        case .complete: return "✓ Scan complete"
        case .notScanned: return "Not scanned yet"
        }
    }

    public static func samplerCount(_ count: Int) -> String {
        ProjectCardFormatter.counted(count, "sampler", "samplers")
    }

    public static func hvacCount(_ count: Int) -> String {
        ProjectCardFormatter.counted(count, "HVAC feature", "HVAC features")
    }
}
