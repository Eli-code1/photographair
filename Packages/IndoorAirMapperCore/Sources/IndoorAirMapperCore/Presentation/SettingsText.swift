import Foundation

/// Design batch E, point 1 (review D, rank 12): Settings in four short sections and the
/// Diagnostics row at the bottom. The feature switches, System Status and the learned answers
/// moved into Diagnostics; the Release Notes page is cut (the What's new card stays).
public enum SettingsText {
    public enum Section: String, CaseIterable, Sendable {
        // Task b110: no Demo section; Load Demo Project is in Diagnostics, Developer.
        case about, sync, ventTypes, researchPictures
    }

    /// The sections of Settings, in their order on the screen.
    public static let sections: [Section] = Section.allCases

    public static func title(of section: Section) -> String {
        switch section {
        case .ventTypes: return "Vent types"
        case .researchPictures: return "Research pictures"
        case .about: return "About"
        // Task 81: what the iPad sends to the lab, under About.
        case .sync: return SyncText.sectionTitle
        }
    }

    /// L3: the row is always there, at the bottom; no switch hides it.
    public static let diagnosticsRow = "Diagnostics"
    /// L1: the privacy sentence is the footer under About.
    /// When nothing is sent: the person said no, or the build has no key.
    public static let privacyFooterNotSending = "Nothing goes to the lab from this iPad. Rooms and pictures stay here unless you export or share them."
    public static let privacyFooter = "Rooms, readings, and the pictures you approve upload to LabKey. You look at each picture, and any you mark stay on this iPad."
    /// L12: the two picture switches, in Research pictures.
    public static let saveScanPicturesSwitch = "Save scan pictures"
    public static let saveVentPicturesSwitch = "Save vent pictures"
    /// Task b110: in Diagnostics, Developer (the needs-LiDAR screen keeps Look at the Demo Room).
    public static let loadDemoButton = "Load Demo Project"
    /// Polish pass 2026-11-16: the alert after Load Demo Project, from the package (it was written in the view).
    public static let demoAddedTitle = "Demo Project Added"
    public static let demoAddedMessage = "\(DemoClassroom.projectName) is now in your project list."
    /// Task 78: the row in About that opens the page of every build's notes.
    public static let releaseNotesRow = "Release notes"
    public static let releaseNotesTitle = "Release notes"

    /// The row's value: the newest build with notes, "Build 66". Empty when there are no notes. Task 139: from the store
    /// version on, an entry with a version says it, "Version 1.0".
    public static func releaseNotesValue(newestBuild: Int?, version: String? = nil) -> String {
        guard let newestBuild else { return "" }
        return releaseNotesBuildLabel(build: newestBuild, version: version)
    }

    /// Task b85: the top line of one build on the Release Notes page, "Build 66". Task 139: "Version 1.0" for an entry
    /// with a version.
    public static func releaseNotesBuildLabel(build: Int, version: String? = nil) -> String {
        if let version, !version.isEmpty { return "Version \(version)" }
        return "Build \(build)"
    }

    /// The title of one build's section: "Build 66, Title".
    public static func releaseNotesEntryTitle(build: Int, title: String) -> String {
        "Build \(build), \(title)"
    }
    /// Task b102: the row in About with the name and version of the lab's vocabulary the app's words follow.
    public static let vocabularyRow = "Vocabulary"
    /// L4: the switches that left Settings, in Diagnostics.
    public static let tryingOutSection = "Trying out"

    /// L9, task b80 (the owner, 2026-11-02): one grey line in the About footer, "PhotographAir 0.2.0, build 79".
    public static func versionLine(version: String, build: String) -> String {
        "\(AppIdentity.screenName) \(version), build \(build)"
    }

    /// Every text of the Settings screen, for the table of `AppMessage`.
    public static var allTexts: [String] {
        sections.map(title(of:)) + [
            diagnosticsRow, privacyFooter, privacyFooterNotSending, saveScanPicturesSwitch, saveVentPicturesSwitch, loadDemoButton, releaseNotesRow, releaseNotesValue(newestBuild: 66),
            tryingOutSection, versionLine(version: "0.2.0", build: "63"), vocabularyRow,
            PicturesForResearch.countsLine(pictures: 12, answered: 3), PicturesForResearch.rowTitle,
            demoAddedTitle, demoAddedMessage,
        ]
    }
}
