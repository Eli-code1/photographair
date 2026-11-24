import Foundation

/// Task 83 (the scan evaluation of 2026-11-24): the scan-finished screen says what the scan found, so a missed door
/// or window gets scanned again while the person is still in the room. Doors, open doorways and windows are where air
/// comes and goes, which is what the app is for. Plain counts, no judgement.
public enum ScanFoundLine {
    public static func text(walls: Int, doors: Int, openings: Int, windows: Int) -> String? {
        guard walls > 0 else { return nil }
        var parts = [count(walls, "wall", "walls")]
        if doors > 0 { parts.append(count(doors, "door", "doors")) }
        if openings > 0 { parts.append(count(openings, "open doorway", "open doorways")) }
        if windows > 0 { parts.append(count(windows, "window", "windows")) }
        if doors == 0, openings == 0, windows == 0 {
            return "The scan found \(parts[0]) and no doors or windows."
        }
        let last = parts.removeLast()
        return "The scan found \(parts.joined(separator: ", ")) and \(last)."
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "1 \(one)" : "\(n) \(many)"
    }
}
