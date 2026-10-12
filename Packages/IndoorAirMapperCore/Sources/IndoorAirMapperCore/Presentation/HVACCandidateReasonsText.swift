import Foundation

/// Task 66, point 4. The owner: "we want this to work regardless of the setting ... not adding in
/// the minutiae of how everything is being chosen." The reasons of a candidate (`HVACCandidateWhy`)
/// left the user's screens; they stay in the export, the flight recorder, and here: a row of
/// Settings, Diagnostics for the researchers.
public enum HVACCandidateReasonsText {
    public static let title = "Candidate reasons"
    public static let none = "No candidates in this room."

    /// "Candidate 2, Ceiling, 0.6 by 0.6 m, Likely".
    public static func heading(_ row: HVACCandidateRow) -> String {
        "\(HVACCandidateText.candidateTitle(row.number)), \(row.placeAndSizeText), \(row.confidenceText)"
    }

    /// The reasons as one line, the strongest first.
    public static func reasons(_ row: HVACCandidateRow) -> String {
        row.whyReasons.isEmpty ? "-" : row.whyReasons.joined(separator: "; ")
    }
}
