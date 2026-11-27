import Foundation

/// Design batch E, point 2 (review D, rank 13, K1): the three exports of the Export screen, as three
/// rows of one list, each with a short subtitle.
public enum ExportChoice: String, CaseIterable, Sendable {
    /// Everything as one ZIP file: the one validated ZIP of the research export.
    case projectFiles
    /// One model file for each room: RoomPlan's .usdz, the shape of the room only.
    case modelsOnly
    /// One .usdz file for each room, with samplers and vents included: drawn by the app, with the samplers,
    /// vents, reference points, and measurements at their recorded positions.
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
        case .projectFiles: return "Everything as one ZIP file"
        case .modelsOnly: return "One model file for each room"
        case .modelsWithPlacements: return "One .usdz file for each room, with samplers and vents included"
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
