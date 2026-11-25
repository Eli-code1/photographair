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

        ExportLeftovers.sweep(temporaryDirectory: tmp, outputDirectories: [output], now: now, launchedAt: Date().addingTimeInterval(60))

        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: models.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "another feature's folder stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "a fresh export may still be on its way")
    }

    /// Review of task 93, F1: the sweep runs in the background after launch, so an export started right after opening
    /// the app could lose its staging folder. Only folders made before the launch go, and only once per process.
    func testAnExportStartedAfterTheLaunchKeepsItsStagingFolder() throws {
        let tmp = try folder("tmp-late")
        let launchedAt = Date()
        let before = tmp.appendingPathComponent(ExportService.stagingFolderPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.creationDate: launchedAt.addingTimeInterval(-60)], ofItemAtPath: before.path)
        let after = tmp.appendingPathComponent(ExportService.stagingFolderPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: after, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.creationDate: launchedAt.addingTimeInterval(5)], ofItemAtPath: after.path)

        ExportLeftovers.sweep(temporaryDirectory: tmp, outputDirectories: [], now: launchedAt.addingTimeInterval(10), launchedAt: launchedAt)

        XCTAssertFalse(FileManager.default.fileExists(atPath: before.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: after.path), "an export started after the launch keeps its folder")
    }

    func testTheSweepRunsOncePerProcess() {
        var gate = ExportLeftovers.OncePerProcess()
        XCTAssertTrue(gate.claim())
        XCTAssertFalse(gate.claim(), "a scene that comes back doesn't sweep again")
    }
}
