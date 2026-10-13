import Foundation

/// Design batch E, point 1 (review D, rank 12): Settings in four short sections and the
/// Diagnostics row at the bottom. The feature switches, System Status and the learned answers
/// moved into Diagnostics; the Release Notes page is cut (the What's new card stays).
public enum SettingsText {
    public enum Section: String, CaseIterable, Sendable {
        case ventTypes, researchPictures, demo, about
    }

    /// The sections of Settings, in their order on the screen.
    public static let sections: [Section] = Section.allCases

    public static func title(of section: Section) -> String {
        switch section {
        case .ventTypes: return "Vent types"
        case .researchPictures: return "Research pictures"
        case .demo: return "Demo"
        case .about: return "About"
        }
    }

    /// L3: the row is always there, at the bottom; no switch hides it.
    public static let diagnosticsRow = "Diagnostics"
    /// L1: the privacy sentence is the footer under About.
    public static let privacyFooter = "Room scans stay on this iPad unless you export or share them."
    /// L12: the two picture switches, in Research pictures.
    public static let saveScanPicturesSwitch = "Save scan pictures"
    public static let saveVentPicturesSwitch = "Save vent pictures"
    public static let loadDemoButton = "Load Demo Project"
    public static let versionLabel = "Version"
    /// L4: the switches that left Settings, in Diagnostics.
    public static let tryingOutSection = "Trying out"

    /// L9: "PhotographAir 0.2.0 (63)".
    public static func versionLine(version: String, build: String) -> String {
        "\(AppIdentity.screenName) \(version) (\(build))"
    }

    /// Every text of the Settings screen, for the table of `AppMessage`.
    public static var allTexts: [String] {
        sections.map(title(of:)) + [
            diagnosticsRow, privacyFooter, saveScanPicturesSwitch, saveVentPicturesSwitch, loadDemoButton, versionLabel,
            tryingOutSection, versionLine(version: "0.2.0", build: "63"),
            PicturesForResearch.countsLine(pictures: 12, answered: 3), PicturesForResearch.rowTitle,
        ]
    }
}
