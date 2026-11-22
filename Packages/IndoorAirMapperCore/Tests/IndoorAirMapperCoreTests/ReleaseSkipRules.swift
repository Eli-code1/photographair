import Foundation
import XCTest

/// For a test that needs something outside the package: the app's sources, the docs, Apple's USD tools.
/// While you work it skips when that thing is missing. In the release checks it fails, because a run side by side
/// shows a skipped test as passed, so a check that never ran would look like one that held (2026-11-22).
/// The release checks say so with a `.release-check` file in the package folder (the gate makes it for the package
/// run and takes it away after) or with `IAM_RELEASE_CHECK=1`.
enum ReleaseSkipRules {
    static var markerURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".release-check")
    }

    static func isReleaseCheck(environment: [String: String], markerExists: Bool) -> Bool {
        markerExists || environment["IAM_RELEASE_CHECK"] == "1"
    }

    static var isReleaseCheck: Bool {
        isReleaseCheck(
            environment: ProcessInfo.processInfo.environment,
            markerExists: FileManager.default.fileExists(atPath: markerURL.path)
        )
    }

    /// Ends the test: a skip while you work, a failure in the release checks.
    static func cannotRun(_ reason: String, file: StaticString = #filePath, line: UInt = #line) -> Error {
        if isReleaseCheck {
            XCTFail("The release checks need this test to run, and it couldn't: \(reason)", file: file, line: line)
        }
        return XCTSkip(reason)
    }
}
