import Foundation

public struct ExportCheck: Equatable, Sendable {
    public var name: String
    public var passed: Bool
    public var detail: String?

    public init(name: String, passed: Bool, detail: String? = nil) {
        self.name = name
        self.passed = passed
        self.detail = detail
    }
}

/// The checks run on a finished archive before it is shown to the user (spec §81).
public struct ExportValidationReport: Equatable, Sendable {
    public var checks: [ExportCheck]

    public init(checks: [ExportCheck]) {
        self.checks = checks
    }

    /// A report with no checks does not pass, so an archive that was never validated is never offered.
    public var passed: Bool {
        !checks.isEmpty && checks.allSatisfy(\.passed)
    }
}

public struct ExportResult: Equatable, Sendable {
    public var archiveURL: URL
    /// For example "IndoorAirMapper-Engineering214.zip".
    public var archiveFileName: String
    public var report: ExportValidationReport
    public var roomCount: Int
    public var samplerCount: Int
    public var hvacCount: Int

    public init(archiveURL: URL, archiveFileName: String, report: ExportValidationReport, roomCount: Int, samplerCount: Int, hvacCount: Int) {
        self.archiveURL = archiveURL
        self.archiveFileName = archiveFileName
        self.report = report
        self.roomCount = roomCount
        self.samplerCount = samplerCount
        self.hvacCount = hvacCount
    }
}

public protocol ProjectExporting: Sendable {
    /// Throws `ExportError`.
    func exportProject(id: UUID) async throws -> ExportResult
}
