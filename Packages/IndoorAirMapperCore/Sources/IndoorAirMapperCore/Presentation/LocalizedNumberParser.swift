import Foundation

/// Parses and formats meter values typed by a person, tolerant of both "." and ","
/// as the decimal separator regardless of the device's active locale (spec §25, Review Focus 5).
/// A field on a device set to a region that writes "1,24" must still accept "1.24", and vice
/// versa: the researcher should never be blocked from saving a number because of a region setting.
public enum LocalizedNumberParser {
    public static func parseMeters(_ text: String, locale: Locale = .current) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Drop an optional trailing unit ("1.24 m" or "1.24m"). Meters is the only unit this
        // parser ever sees, so a bare trailing "m"/"M" is unambiguous.
        if trimmed.hasSuffix("m") || trimmed.hasSuffix("M") {
            trimmed.removeLast()
            trimmed = trimmed.trimmingCharacters(in: .whitespaces)
        }
        guard !trimmed.isEmpty else { return nil }

        var sign = ""
        if trimmed.hasPrefix("-") {
            sign = "-"
            trimmed.removeFirst()
        }

        // Anything other than digits and the two possible separators means the text was never a
        // plausible number (letters, stray units, multiple signs), so bail out instead of guessing.
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else {
            return nil
        }

        guard let normalized = Self.normalizeSeparators(trimmed, locale: locale) else { return nil }
        guard let value = Double(sign + normalized), value.isFinite else { return nil }
        return value
    }

    public static func formatMeters(_ value: Double, fractionDigits: Int = 2, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        let numberText = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(fractionDigits)f", value)
        return "\(numberText) m"
    }

    /// Reduces text containing at most one "." and one "," to a plain "." decimal string.
    /// Returns nil when the same separator appears more than once ("1.2.3"), which cannot be
    /// interpreted as a single number.
    private static func normalizeSeparators(_ text: String, locale: Locale) -> String? {
        let dotCount = text.filter { $0 == "." }.count
        let commaCount = text.filter { $0 == "," }.count

        switch (dotCount, commaCount) {
        case (0, 0):
            return text
        case (1, 0):
            return text
        case (0, 1):
            return text.replacingOccurrences(of: ",", with: ".")
        case (1, 1):
            // One separator is decimal, the other is a thousands grouping mark. The device
            // locale's own decimal separator decides which is which, so "1.234,56" reads
            // correctly under de_DE and "1,234.56" reads correctly under en_US.
            let decimalIsComma = locale.decimalSeparator == ","
            let groupingChar: Character = decimalIsComma ? "." : ","
            let decimalChar: Character = decimalIsComma ? "," : "."
            return text
                .replacingOccurrences(of: String(groupingChar), with: "")
                .replacingOccurrences(of: String(decimalChar), with: ".")
        default:
            return nil
        }
    }
}
