import Foundation

/// Text shown on the Export screen before and after an export runs (spec §77, §81).
public enum ExportSummaryFormatter {
    /// "1 room, 2 samplers, 3 HVAC features, 4 photos". Each count is pluralized on its own.
    public static func counts(roomCount: Int, samplerCount: Int, hvacCount: Int, photoCount: Int) -> String {
        [
            ProjectCardFormatter.counted(roomCount, "room", "rooms"),
            ProjectCardFormatter.counted(samplerCount, "sampler", "samplers"),
            ProjectCardFormatter.counted(hvacCount, "HVAC feature", "HVAC features"),
            ProjectCardFormatter.counted(photoCount, "photo", "photos")
        ].joined(separator: ", ")
    }

    /// "2.4 MB". Always uses "." as the decimal separator, regardless of device locale, because this
    /// text is read back by a researcher filling out a paper or spreadsheet record of the export.
    public static func fileSize(_ bytes: Int) -> String {
        let units: [(threshold: Double, divisor: Double, suffix: String)] = [
            (1_000_000_000, 1_000_000_000, "GB"),
            (1_000_000, 1_000_000, "MB"),
            (1_000, 1_000, "KB")
        ]
        let value = Double(bytes)
        for unit in units where value >= unit.threshold {
            return String(format: "%.1f %@", locale: posix, value / unit.divisor, unit.suffix)
        }
        return "\(bytes) \(bytes == 1 ? "byte" : "bytes")"
    }

    private static let posix = Locale(identifier: "en_US_POSIX")
}
