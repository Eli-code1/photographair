import Foundation

/// Exports a whole project as one validated ZIP (spec §77 to §81, design D6).
///
/// Everything is built in a private staging folder under the temporary directory, zipped there,
/// and re-opened and validated there. Only a passing archive is moved into `outputDirectory`, so
/// a failed export never leaves a partial ZIP behind and never replaces an earlier good one. The
/// staging folder is removed however the export ends. The project itself is only read (spec §134).
public struct ExportService: ProjectExporting {
    static let stagingFolderPrefix = "IndoorAirMapperExport-"

    private let store: any ProjectStoring
    private let outputDirectory: URL
    private let appVersion: String
    /// Task b102: the lab's term map (`OntologyTerms.json`) as the app ships it, put at the top of
    /// every ZIP and named in manifest.json. Nil leaves it out (the package's own tests).
    private let ontologyTerms: Data?
    /// Where the private staging folder goes. The temporary directory in the app; a test gives its own folder, so
    /// tests running side by side never see each other's staging folders.
    var stagingRoot = FileManager.default.temporaryDirectory

    public init(store: any ProjectStoring, outputDirectory: URL, appVersion: String, ontologyTerms: Data? = nil) {
        self.store = store
        self.outputDirectory = outputDirectory
        self.appVersion = appVersion
        self.ontologyTerms = ontologyTerms
    }

    public func exportProject(id: UUID) async throws -> ExportResult {
        // Whole seconds, matching the precision of every other date in the export.
        let exportedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let staging = stagingRoot.appendingPathComponent(Self.stagingFolderPrefix + UUID().uuidString, isDirectory: true)
        let content = staging.appendingPathComponent("content", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        } catch {
            throw ExportError.failedToCreateArchive(reason: "the temporary export folder could not be created")
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        let packaged = try await ProjectPackager(store: store, appVersion: appVersion, exportedAt: exportedAt, ontologyTerms: ontologyTerms).stage(projectID: id, into: content)
        let archiveFileName = packaged.archiveBaseName + ".zip"
        let stagedArchive = staging.appendingPathComponent(archiveFileName)
        do {
            try ZipArchiveWriter.createArchive(at: stagedArchive, fromDirectory: content, rootFolderName: packaged.archiveBaseName, modificationDate: exportedAt)
        } catch {
            AppLog.export.error("ZIP creation failed: \(String(describing: error), privacy: .public)")
            throw Self.archiveError(for: error)
        }

        let report = ExportValidator.validate(archiveURL: stagedArchive, expectation: packaged.expectation)
        guard report.passed else {
            let details = report.failureDetails
            AppLog.export.error("Export validation failed with \(details.count, privacy: .public) problems")
            throw ExportError.validationFailed(details: details)
        }

        let archiveURL = try publish(stagedArchive, named: archiveFileName, now: exportedAt)
        AppLog.export.info("Exported \(packaged.roomCount, privacy: .public) rooms, \(packaged.samplerCount, privacy: .public) samplers, \(packaged.hvacCount, privacy: .public) HVAC")
        return ExportResult(
            archiveURL: archiveURL,
            archiveFileName: archiveFileName,
            report: report,
            roomCount: packaged.roomCount,
            samplerCount: packaged.samplerCount,
            hvacCount: packaged.hvacCount
        )
    }

    /// Gives the share sheet its own copy for the lifetime of a transfer.
    private func publish(_ stagedArchive: URL, named fileName: String, now: Date) throws -> URL {
        RoomModelExportFolder.removeExports(olderThan: RoomModelExportFolder.keepSeconds, in: outputDirectory, now: now)
        let folder = outputDirectory.appendingPathComponent(RoomModelExportFolder.ownFolderName(at: now), isDirectory: true)
        let destination = folder.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: stagedArchive, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            AppLog.export.error("Moving the archive into the output folder failed: \(String(describing: error), privacy: .public)")
            throw ExportError.failedToCreateArchive(reason: "the finished file could not be saved")
        }
        return destination
    }
}

extension ExportService {
    /// Audit STORE-4: a project past what one ZIP file holds says so; trying again can't help there.
    static func archiveError(for error: any Error) -> ExportError {
        if case .tooLarge = error as? ZipArchiveError { return .projectTooLarge }
        return .failedToCreateArchive(reason: "the ZIP file could not be written")
    }
}
