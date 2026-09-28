import Foundation

/// The name of the app as it is written into files. Texts that end up in a file take it from
/// here, so that a new name is changed in one place.
public enum AppIdentity {
    public static let name = "Indoor Air Mapper"

    /// The name as the start of a file name: letters and digits only, accents folded, for
    /// example "IndoorAirMapper".
    public static let nameForFiles = nameForFiles(of: name)

    static func nameForFiles(of name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let kept = folded.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
        let result = String(String.UnicodeScalarView(kept))
        return result.isEmpty ? "App" : result
    }
}
