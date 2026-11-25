import Foundation

/// Design batch E, point 2 (review D, rank 13, K1): the three exports of the Export screen, as three
/// rows of one list, each with a short subtitle.
public enum ExportChoice: String, CaseIterable, Sendable {
    /// Everything, as the one validated ZIP of the research export.
    case projectFiles
    /// One .usdz file per room, the shape of the room only.
    case modelsOnly
    /// One .usdz file per room, with the samplers and vents placed in it.
    case modelsWithPlacements
}

public enum ExportChoiceText {
    /// K2: the screen's name.
    public static let screenTitle = "Export"

    public static func title(of choice: ExportChoice) -> String {
        switch choice {
        case .projectFiles: return "Project Files"
        case .modelsOnly: return "3D Models Only"
        case .modelsWithPlacements: return "3D Models With Samplers and Vents"
        }
    }

    public static func subtitle(of choice: ExportChoice) -> String {
        switch choice {
        case .projectFiles: return "Everything, as one ZIP file for the researchers"
        case .modelsOnly: return "One .usdz file per room, the room only"
        case .modelsWithPlacements: return "One .usdz file per room, with what was placed"
        }
    }

    /// "Demo Classroom: 1 room, 2 samplers, 3 vents, 0 photos"; the counts alone when the name is not known.
    public static func summary(projectName: String?, counts: String) -> String {
        guard let name = projectName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return counts }
        return "\(name): \(counts)"
    }

    /// Audit CO2UI-17: beside the spinner while the project export runs (it was typed in the view).
    public static let exporting = "Exporting\u{2026}"
    public static let okButton = "OK"

    public static var allTexts: [String] {
        [screenTitle, exporting, okButton] + ExportChoice.allCases.flatMap { [title(of: $0), subtitle(of: $0)] }
            + [summary(projectName: "Demo Classroom", counts: ExportSummaryFormatter.counts(roomCount: 1, samplerCount: 2, hvacCount: 3, photoCount: 0))]
    }
}
