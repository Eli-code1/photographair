import Foundation

/// Writes samplers.csv and hvac.csv (spec §79) following RFC 4180: CRLF record endings,
/// fields quoted when they contain a comma, quote, or line break, quotes doubled.
public enum CSVExporter {
    public static let samplerHeader = "room_id,sampler_id,sampler_type,x_m,y_m,z_m,height_above_floor_m,notes"
    public static let hvacHeader = "room_id,hvac_id,type,x_m,y_m,z_m,width_m,height_m,detection_method,user_confirmed,blows_both_ways"

    private static let lineEnding = "\r\n"

    /// Characters that make Excel, Numbers, and LibreOffice treat a cell as a formula. Tab and
    /// carriage return are included because some spreadsheet apps strip them and then evaluate
    /// what follows (OWASP CSV injection guidance).
    private static let formulaTriggers: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\t", "\r", "\n"]
    private static let quotingTriggers: Set<Unicode.Scalar> = [",", "\"", "\n", "\r"]

    /// Escapes one TEXT field. Numeric fields are written by `number(_:)` and never pass through
    /// here, so a negative coordinate is not turned into text.
    public static func escape(_ field: String) -> String {
        var value = field
        if let first = value.unicodeScalars.first, formulaTriggers.contains(first) {
            value = "'" + value
        }
        let needsQuoting = value.unicodeScalars.contains(where: quotingTriggers.contains)
        guard needsQuoting else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// `height_above_floor_m` is the height of the position the user marked for the sampler
    /// above the floor of the room model (`floorY`), empty when the model has no floor. It is
    /// derived, never typed. The column is not called intake height, because the app knows where
    /// the sampler was marked and not where on the device the air goes in. There is no column
    /// for a cartridge: a cartridge is swapped, so it is not a property of the place.
    public static func samplersCSV(roomID: String, samplers: [SamplerAnnotation], floorY: Float? = nil) -> String {
        let rows = samplers.map { sampler -> [String] in
            let position = sampler.transform.position
            let heightAboveFloor = floorY.map { Double(position.y - $0) }
            return [
                escape(roomID),
                escape(sampler.samplerID),
                escape(sampler.samplerType ?? ""),
                number(Double(position.x)),
                number(Double(position.y)),
                number(Double(position.z)),
                number(heightAboveFloor),
                escape(sampler.notes ?? "")
            ]
        }
        return document(header: samplerHeader, rows: rows)
    }

    public static func hvacCSV(roomID: String, hvac: [HVACAnnotation]) -> String {
        let rows = hvac.map { annotation -> [String] in
            let position = annotation.transform.position
            return [
                escape(roomID),
                escape(annotation.id.uuidString),
                escape(annotation.type.rawValue),
                number(Double(position.x)),
                number(Double(position.y)),
                number(Double(position.z)),
                number(annotation.widthMeters),
                number(annotation.heightMeters),
                escape(annotation.detectionMethod.rawValue),
                annotation.userConfirmed ? "true" : "false",
                // Added last, so scripts that read the older columns by number keep working.
                annotation.blowsBothWays == true ? "true" : "false"
            ]
        }
        return document(header: hvacHeader, rows: rows)
    }

    private static func document(header: String, rows: [[String]]) -> String {
        var output = header + lineEnding
        for row in rows {
            output += row.joined(separator: ",") + lineEnding
        }
        return output
    }

    /// The POSIX locale pins "." as the decimal separator and disables grouping, so files read the
    /// same on every device regardless of region settings.
    private static let numberLocale = Locale(identifier: "en_US_POSIX")

    /// Fixed 4 decimal places (0.1 mm), well below LiDAR placement accuracy. Missing or
    /// non-finite values become an empty field so no position is ever invented (spec §138).
    private static func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        let text = String(format: "%.4f", locale: numberLocale, value)
        // Values that round to zero from below would otherwise print as "-0.0000".
        return text == "-0.0000" ? "0.0000" : text
    }
}
