import XCTest
@testable import IndoorAirMapperCore

/// Shared setup for the export tests: a disk store in a temp root, an output folder beside it,
/// and helpers that read entries back out of the finished archive.
class ExportServiceTestCase: ProjectStoreTestCase {
    var outputDirectory: URL { root.appendingPathComponent("Exports", isDirectory: true) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    /// This test's own staging folder, so tests running side by side never see each other's.
    var stagingRoot: URL { root.appendingPathComponent("Staging", isDirectory: true) }

    func makeService(_ store: any ProjectStoring) -> ExportService {
        var service = ExportService(store: store, outputDirectory: outputDirectory, appVersion: "1.0-test")
        service.stagingRoot = stagingRoot
        return service
    }

    /// 1 room, 2 samplers, 2 HVAC (spec §106), fixture geometry.
    func makeSyntheticProject(_ store: ProjectStore, name: String = "Engineering 214") async throws -> (Project, RoomRecord) {
        var (project, room) = try await makeProjectAndRoom(store, name: name)
        room.geometrySource = .fixture
        try await store.saveRoom(room)
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.samplers = [
            try PersistenceFixtures.sampler("TEST-001", at: SIMD3(0.5, 1.2, -1.0)),
            try PersistenceFixtures.sampler("TEST-002", at: SIMD3(2.25, 0.9, -3.5))
        ]
        var returnVent = try PersistenceFixtures.hvac()
        returnVent.id = UUID()
        returnVent.type = .returnAir
        returnVent.transform = try SpatialTransform(translation: SIMD3(-1, 2.7, 1))
        annotations.hvac = [try PersistenceFixtures.hvac(), returnVent]
        try await store.saveAnnotations(annotations, projectID: project.id)
        project = try await store.loadProject(id: project.id)
        return (project, room)
    }

    func reader(_ result: ExportResult) throws -> ZipArchiveReader {
        try ZipArchiveReader(url: result.archiveURL)
    }

    func entry(_ result: ExportResult, _ path: String) throws -> Data {
        let base = String(result.archiveFileName.dropLast(".zip".count))
        return try reader(result).data(forEntryPath: base + "/" + path)
    }

    func text(_ result: ExportResult, _ path: String) throws -> String {
        String(decoding: try entry(result, path), as: UTF8.self)
    }

    func jsonObject(_ result: ExportResult, _ path: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: try entry(result, path))
        return try XCTUnwrap(object as? [String: Any], "\(path) root is not an object")
    }

    func zipFilesInOutput() throws -> [String] {
        let children = try FileManager.default.contentsOfDirectory(at: outputDirectory, includingPropertiesForKeys: [.isDirectoryKey])
        return try children.flatMap { url -> [String] in
            if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                return try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.hasSuffix(".zip") }
            }
            return url.pathExtension == "zip" ? [url.lastPathComponent] : []
        }.sorted()
    }

    func stagingFolders() throws -> [String] {
        guard FileManager.default.fileExists(atPath: stagingRoot.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).filter { $0.hasPrefix(ExportService.stagingFolderPrefix) }
    }

    func expectValidationFailure(_ service: ExportService, projectID: UUID, file: StaticString = #filePath, line: UInt = #line) async -> [String] {
        do {
            _ = try await service.exportProject(id: projectID)
            XCTFail("expected validationFailed", file: file, line: line)
        } catch let ExportError.validationFailed(details) {
            return details
        } catch {
            XCTFail("expected validationFailed, got \(error)", file: file, line: line)
        }
        return []
    }

    /// RFC 4180 records, so quoted line breaks inside a field stay in that field.
    func csvRecords(_ text: String) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var inQuotes = false
        var characters = Array(text)[...]
        while let character = characters.popFirst() {
            if inQuotes {
                if character == "\"" {
                    if characters.first == "\"" { field.append("\""); characters = characters.dropFirst() } else { inQuotes = false }
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                inQuotes = true
            } else if character == "," {
                record.append(field); field = ""
            } else if character == "\r\n" || character == "\n" {
                record.append(field); field = ""
                records.append(record); record = []
            } else {
                field.append(character)
            }
        }
        return records
    }

    /// Path, size, and modification date of everything under `folder`, for before and after comparisons.
    func snapshot(_ folder: URL) throws -> [String] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        let base = folder.resolvingSymlinksInPath().pathComponents.count
        var lines: [String] = []
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)
        while let item = enumerator?.nextObject() as? URL {
            let values = try item.resourceValues(forKeys: Set(keys))
            let path = item.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
            let date = values.contentModificationDate?.timeIntervalSince1970 ?? -1
            lines.append("\(path) dir=\(values.isDirectory == true) size=\(values.fileSize ?? -1) modified=\(date)")
        }
        return lines.sorted()
    }
}
