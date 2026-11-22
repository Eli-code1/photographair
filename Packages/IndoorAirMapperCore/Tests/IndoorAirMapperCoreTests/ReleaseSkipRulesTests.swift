import XCTest

/// A skipped test looks like a passed one in a run side by side, so no test may skip quietly (2026-11-22). A test
/// whose made-up room or reading no longer gives what it needs fails. A test that needs something outside the package
/// (the app's sources, the docs, Apple's USD tools) goes through `ReleaseSkipRules.cannotRun`, which skips while you
/// work and fails in the release checks.
final class ReleaseSkipRulesTests: XCTestCase {
    /// The only skips allowed outside `ReleaseSkipRules`: each one either fails the test first or is not a test.
    private static let allowed: [String: Int] = [
        "ProjectStoringConformanceTests.swift": 1, // the shared base class runs only through its subclasses
        "AirExchangeBuildUpStudyTests.swift": 1, // B92_STUDY_OFFSET, a study switch, runs one seed set
        "FrameCorrectionEstimatorTests.swift": 1, // after XCTFail
        "PlacementSurfaceTargetingTests.swift": 1, // after XCTFail
        "VentRectangleFromCornersTests.swift": 1, // after XCTFail
        "WorldOriginChangeTests.swift": 1, // after XCTFail
        "SitOnFurnitureTests.swift": 1, // after XCTFail
    ]

    private var testsFolder: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent() }

    func testNoTestSkipsQuietly() throws {
        var found: [String: Int] = [:]
        let names = try FileManager.default.contentsOfDirectory(atPath: testsFolder.path).filter { $0.hasSuffix(".swift") }
        for name in names where name != "ReleaseSkipRules.swift" && name != "ReleaseSkipRulesTests.swift" {
            let source = try String(contentsOf: testsFolder.appendingPathComponent(name), encoding: .utf8)
            let count = source.components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .map { $0.components(separatedBy: "XCTSkip").count - 1 }
                .reduce(0, +)
            if count > 0 { found[name] = count }
        }
        XCTAssertEqual(found, Self.allowed, "a skip outside ReleaseSkipRules: fail the test, or use ReleaseSkipRules.cannotRun")
    }

    func testTheReleaseChecksTurnACannotRunIntoAFailure() {
        XCTAssertTrue(ReleaseSkipRules.isReleaseCheck(environment: ["IAM_RELEASE_CHECK": "1"], markerExists: false))
        XCTAssertTrue(ReleaseSkipRules.isReleaseCheck(environment: [:], markerExists: true))
        XCTAssertFalse(ReleaseSkipRules.isReleaseCheck(environment: [:], markerExists: false))
        XCTAssertFalse(ReleaseSkipRules.isReleaseCheck(environment: ["IAM_RELEASE_CHECK": "0"], markerExists: false))
    }

    func testTheMarkerSitsInThePackageFolder() {
        XCTAssertEqual(ReleaseSkipRules.markerURL.lastPathComponent, ".release-check")
        let packageFile = ReleaseSkipRules.markerURL.deletingLastPathComponent().appendingPathComponent("Package.swift")
        XCTAssertTrue(FileManager.default.fileExists(atPath: packageFile.path))
    }
}
