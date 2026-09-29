import Foundation

/// Root of hvac-answers.json in an export (Task 33): the user's answers about vents in the rooms
/// of this project, as the app keeps them on the iPad, with the date from which the app learns
/// from them.
public struct ExportHVACAnswersDocument: Codable, Equatable, Sendable {
    public static let fileName = HVACAnswerLog.fileName

    public var schemaVersion: Int
    public var projectID: UUID
    /// Answers from this date on are the ones the app learns from. Null: all of them.
    public var countsFrom: Date?
    /// False when the app's answers file could not be read; the entries are then empty.
    public var answersReadable: Bool
    public var entries: [HVACAnswerEntry]

    init(projectID: UUID, log: HVACAnswerLog?) {
        schemaVersion = SchemaVersion.current
        self.projectID = projectID
        countsFrom = log?.countsFrom
        answersReadable = log != nil
        // Task 41: the feature print of a picture is for the likeness on the iPad only, like the
        // picture itself it is never exported. The labels are words and go with the answer.
        entries = (log?.entries(ofProject: projectID) ?? []).map { entry in
            var exported = entry
            exported.facts.featurePrint = nil
            return exported
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, projectID, countsFrom, answersReadable, entries
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(projectID, forKey: .projectID)
        try container.encode(countsFrom, forKey: .countsFrom)
        try container.encode(answersReadable, forKey: .answersReadable)
        try container.encode(entries, forKey: .entries)
    }

    /// A store without an answer log exports an empty, readable list. A log that cannot be read
    /// never stops the export: its entries are left out and the file says so.
    static func make(store: any ProjectStoring, projectID: UUID) async -> ExportHVACAnswersDocument {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else {
            return ExportHVACAnswersDocument(projectID: projectID, log: HVACAnswerLog())
        }
        do {
            return ExportHVACAnswersDocument(projectID: projectID, log: try await logStore.loadHVACAnswerLog())
        } catch {
            AppLog.export.error("hvac-answers.json could not be read, the export has an empty list: \(String(describing: error), privacy: .public)")
            return ExportHVACAnswersDocument(projectID: projectID, log: nil)
        }
    }
}
