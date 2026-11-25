import XCTest
@testable import IndoorAirMapperCore

/// Audit STORE-10: an export cut short left a full copy of the project in tmp, and the last export of a project sat
/// in Caches for months, since only the next export cleaned up.
final class ExportLeftoversTests: XCTestCase {
    private func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leftovers-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testALaunchRemovesHalfMadeExportsAndOldFinishedOnes() throws {
        let tmp = try folder("tmp")
        let output = try folder("out")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let staging = tmp.appendingPathComponent(ExportService.stagingFolderPrefix + UUID().uuidString)
        let models = tmp.appendingPathComponent(RoomModelExportService.stagingFolderPrefix + UUID().uuidString)
        let other = tmp.appendingPathComponent("scan-\(UUID().uuidString)")
        let old = output.appendingPathComponent("\(Int(now.timeIntervalSince1970) - 2 * 86_400)-\(UUID().uuidString)")
        let fresh = output.appendingPathComponent("\(Int(now.timeIntervalSince1970) - 60)-\(UUID().uuidString)")
        for url in [staging, models, other, old, fresh] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

        ExportLeftovers.sweep(temporaryDirectory: tmp, outputDirectories: [output], now: now)

        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: models.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "another feature's folder stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "a fresh export may still be on its way")
    }
}
