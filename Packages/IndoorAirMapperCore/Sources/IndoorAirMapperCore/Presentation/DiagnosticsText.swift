import Foundation

/// Task b110, rulings 3 to 5 (the owner, 2026-11-18): Diagnostics stays one plain row at the bottom of Settings, trimmed
/// to what a tester or support can use: the iPad ID, the version, and the sync and scan facts. The parts only a developer
/// uses (test views, previews, candidate reasons, the vent answers list, Load Demo Project and the switches) are in a
/// Developer section that shows after 8 taps on the version line ("if you tap the app 8 times it'll show up") and hides
/// again on the next launch.
public enum DiagnosticsText {
    public static let title = SettingsText.diagnosticsRow
    /// The iPad ID and the version, at the top.
    public static let thisIPadSection = "This iPad"
    public static let developerSection = "Developer"
    public static let tapsToShowDeveloper = 8

    /// Every text of the screen that is new with task b110, for the table of `AppMessage`.
    public static var allTexts: [String] {
        [thisIPadSection, developerSection]
    }
}

/// The taps on the version line of Diagnostics. Kept in memory for the launch only, never saved, so the next launch
/// starts with the Developer section hidden.
public struct DeveloperSectionUnlock: Equatable, Sendable {
    public private(set) var taps = 0

    public init() {}

    public var isShown: Bool { taps >= DiagnosticsText.tapsToShowDeveloper }

    public mutating func tapVersionLine() {
        taps += 1
    }

    /// Fix round 1 (review M9): the 8 taps come in a row, on one visit. Leaving Diagnostics before the eighth starts the
    /// count again; once shown, the section stays for the launch.
    public mutating func screenClosed() {
        if !isShown { taps = 0 }
    }
}
