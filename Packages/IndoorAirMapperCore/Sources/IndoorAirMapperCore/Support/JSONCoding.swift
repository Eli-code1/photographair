import Foundation

/// The one encoder and decoder configuration used for every JSON file the app writes or reads.
public enum JSONCoding {
    /// Pretty printed with sorted keys so files diff cleanly and read well in a text editor.
    /// Dates are ISO 8601 with whole seconds, so callers that need exact round trips should use whole-second dates.
    /// The default non-conforming float strategy is kept on purpose: encoding NaN or infinity throws,
    /// so a bad number can never reach disk or an export.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        // Slashes are left unescaped so relative paths such as "photos/001.heic" stay readable.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
