import Foundation
import IndoorAirMapperCore

/// One line per wall direction of a check, for the flight recorder and for the output of the
/// device self test: `facing=90 samples=1677 share=0.64 asked=0.50`.
///
/// Walls that face each other are judged apart. When a good scan ends suspect because of one
/// wall, these lines show which wall it was, what share of its samples lay on it, and what
/// share the check asked of it.
enum ScanAlignmentDirectionLines {
    /// `rule` is the rule the result was judged by.
    static func lines(of result: ScanAlignmentResult, judgedBy rule: ScanAlignmentRule) -> [String] {
        result.directions
            .sorted { $0.facingDegrees < $1.facingDegrees }
            .map { direction in
                let share = direction.share.map(format) ?? "none"
                let asked = format(rule.minimumShare(facingDegrees: direction.facingDegrees))
                return "facing=\(Int(direction.facingDegrees.rounded()) % 360) samples=\(direction.sampleCount) "
                    + "share=\(share) asked=\(asked)"
            }
    }

    private static func format(_ share: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), share)
    }

    /// Writes the lines to the flight recorder, each behind `title`.
    static func record(_ category: String, _ title: String, of result: ScanAlignmentResult, judgedBy rule: ScanAlignmentRule) {
        for line in lines(of: result, judgedBy: rule) {
            AppLog.record(category, title + " " + line)
        }
    }
}
