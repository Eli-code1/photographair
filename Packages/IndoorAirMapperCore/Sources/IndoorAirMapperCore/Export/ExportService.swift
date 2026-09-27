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

    public init(store: any ProjectStoring, outputDirectory: URL, appVersion: String) {
        self.store = store
        self.outputDirectory = outputDirectory
        self.appVersion = appVersion
    }

    public func exportProject(id: UUID) async throws -> ExportResult {
        // Whole seconds, matching the precision of every other date in the export.
        let exportedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(Self.stagingFolderPrefix + UUID().uuidString, isDirectory: true)
        let content = staging.appendingPathComponent("content", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        } catch {
            throw ExportError.failedToCreateArchive(reason: "the temporary export folder could not be created")
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        let packaged = try await ProjectPackager(store: store, appVersion: appVersion, exportedAt: exportedAt).stage(projectID: id, into: content)
        let archiveFileName = packaged.archiveBaseName + ".zip"
        let stagedArchive = staging.appendingPathComponent(archiveFileName)
        do {
            try ZipArchiveWriter.createArchive(at: stagedArchive, fromDirectory: content, rootFolderName: packaged.archiveBaseName, modificationDate: exportedAt)
        } catch {
            AppLog.export.error("ZIP creation failed: \(String(describing: error), privacy: .public)")
            throw ExportError.failedToCreateArchive(reason: "the ZIP file could not be written")
        }

        let report = ExportValidator.validate(archiveURL: stagedArchive, expectation: packaged.expectation)
        guard report.passed else {
            let details = report.failureDetails
            AppLog.export.error("Export validation failed with \(details.count, privacy: .public) problems")
            throw ExportError.validationFailed(details: details)
        }

        let archiveURL = try publish(stagedArchive, named: archiveFileName)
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

    /// Moves the validated archive into place, replacing an earlier export of the same project.
    private func publish(_ stagedArchive: URL, named fileName: String) throws -> URL {
        let destination = outputDirectory.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: stagedArchive)
            } else {
                try FileManager.default.moveItem(at: stagedArchive, to: destination)
            }
        } catch {
            AppLog.export.error("Moving the archive into place failed: \(String(describing: error), privacy: .public)")
            throw ExportError.failedToCreateArchive(reason: "the finished file could not be saved")
        }
        return destination
    }
}
