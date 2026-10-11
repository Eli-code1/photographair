#if DEBUG
import Foundation

/// Review A, I1: how often the annotation screen and its highlight layer are drawn. Printed once
/// a second while something is drawn; the form harness counts over one second of a moving
/// camera. DEBUG builds only.
@MainActor
enum AnnotateRedrawCount {
    private static var window: [String: Int] = [:]
    private static var windowStart = ProcessInfo.processInfo.systemUptime
    private static var measured: [String: Int] = [:]

    static func tick(_ name: String) {
        window[name, default: 0] += 1
        measured[name, default: 0] += 1
        let now = ProcessInfo.processInfo.systemUptime
        guard now - windowStart >= 1 else { return }
        print("annotate redraws in the last \(String(format: "%.1f", now - windowStart)) s: \(summary(of: window))")
        window = [:]
        windowStart = now
    }

    /// For the harness: counting starts again.
    static func startMeasuring() {
        measured = [:]
    }

    /// "screen=N highlights=M" since `startMeasuring()`.
    static var measuredSummary: String {
        summary(of: measured)
    }

    private static func summary(of counts: [String: Int]) -> String {
        "screen=\(counts["screen", default: 0]) highlights=\(counts["highlights", default: 0])"
    }
}
#endif
