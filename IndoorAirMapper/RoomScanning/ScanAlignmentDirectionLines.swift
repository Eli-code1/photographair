import Foundation
import IndoorAirMapperCore

/// One line per wall direction of a check, for the flight recorder and for the output of the
/// device self test: `facing=90 samples=1677 share=0.64 asked=0.50 front=0.05 frontMedian=0.350
/// behind=0.31 behindMedian=0.131 inOpening=240`.
///
/// Walls that face each other are judged apart. When a good scan ends suspect because of one
/// wall, these lines show which wall it was, what share of its samples lay on it, what share
/// the check asked of it, on which side of the wall the others lay and how far away, and how
/// many were left out because they met the wall in a door, a window, or an opening.
enum ScanAlignmentDirectionLines {
    /// `rule` is the rule the result was judged by.
    static func lines(of result: ScanAlignmentResult, judgedBy rule: ScanAlignmentRule) -> [String] {
        result.directions
            .sorted { $0.facingDegrees < $1.facingDegrees }
            .map { direction in
                let share = direction.share.map(format) ?? "none"
                let asked = format(rule.minimumShare(facingDegrees: direction.facingDegrees))
                // A direction that is under its share and excused says so.
                return "facing=\(Int(direction.facingDegrees.rounded()) % 360) samples=\(direction.sampleCount) "
                    + "share=\(share) asked=\(asked)" + (direction.isCluttered ? " cluttered=true" : "")
                    + " " + direction.sidesLine
            }
    }

    /// What was taken for the floor: `judged=false samples=7 found=0.202 under=0`. `found` is
    /// the height over the floor of the room model, negative when under it.
    static func floorLine(_ title: String, of result: ScanAlignmentResult) -> String {
        let found = result.floorFoundMeters.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "none"
        return title + " judged=\(result.floorWasJudged) samples=\(result.floorSampleCount) found=\(found) "
            + "under=\(result.underFloorSampleCount) lowest=\(meters(result.floorLowestMeters)) "
            + "highest=\(meters(result.floorHighestMeters)) atModelFloor=\(result.samplesAtModelFloorCount) "
            + "sinceScan=\(meters(result.floorChangeSinceScanMeters))"
    }

    /// What the check found and how much it weighs: `kind=small findings=floorHeightDoesNotMatch`.
    static func findingsLine(_ title: String, of result: ScanAlignmentResult, notChecked: ScanAlignmentNotCheckedReason? = nil) -> String {
        let findings = ScanFindings.today(of: result, notChecked: notChecked).map(\.rawValue)
        return title + " kind=\(result.findingKind?.rawValue ?? "none") passes=\(result.passes) "
            + "findings=\(findings.isEmpty ? "none" : findings.joined(separator: ","))"
    }

    /// Where the samples that face up lie over the floor of the room model, in bands of
    /// 10 cm: `-0.4:97 0.0:300 0.7:80`. It shows whether the floor was seen where the room
    /// model has it, next to a floor that was found elsewhere.
    static func heightsLine(_ title: String, of samples: [ScanAlignmentSample], geometry: RoomGeometry) -> String {
        let bands = ScanAlignmentCheck.upFacingHeights(of: samples, geometry: geometry)
            .map { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0.fromMeters) + ":\($0.count)" }
        return title + " " + (bands.isEmpty ? "none" : bands.joined(separator: " "))
    }

    private static func meters(_ value: Double?) -> String {
        value.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "none"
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
