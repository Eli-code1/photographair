import Foundation

/// The name of the app as it is shown and as it is written into files. Every text takes it from
/// here.
///
/// The same code is built under two names: the test app and the app for TestFlight
/// (Config/PhotographAir.xcconfig). So the name is the one the iPad shows under the icon. Where
/// there is no such name (the tests of the package) it is the name of the test app.
public enum AppIdentity {
    public static let fallbackName = "Indoor Air Mapper"

    /// Design batch A: the name every screen says, in every build. The owner's TestFlight app is
    /// PhotographAir ("Indoor air mapper is no longer available it says"), so a screen never says
    /// another name, also in the test app. Files keep `name`.
    public static let screenName = "PhotographAir"

    public static let name: String = name(shownUnderTheIcon: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)

    static func name(shownUnderTheIcon shown: String?) -> String {
        let trimmed = shown?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fallbackName : trimmed
    }

    /// The name as the start of a file name: letters and digits only, accents folded, for
    /// example "PhotographAir" (or "IndoorAirMapper" for the test app).
    public static let nameForFiles = nameForFiles(of: name)

    static func nameForFiles(of name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let kept = folded.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
        let result = String(String.UnicodeScalarView(kept))
        return result.isEmpty ? "App" : result
    }
}
