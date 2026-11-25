import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 94 (code audit TEST-13): the sync tests left about 75 temporary folders behind on every run, and a full disk once
/// stalled a run for nine hours. A folder from `SyncTestFixtures.temporaryDirectory` now goes at the end of its test.
final class SyncTempFolderTests: XCTestCase {
    /// A test that makes a folder and says where.
    final class MakesAFolder: XCTestCase {
        nonisolated(unsafe) static var made: URL?
        func testMakesAFolder() throws {
            Self.made = try SyncTestFixtures.temporaryDirectory("goes-at-the-end")
            XCTAssertTrue(FileManager.default.fileExists(atPath: Self.made!.path))
        }
    }

    override func setUp() {
        super.setUp()
        SyncTestFolders.shared.observe()
    }

    func testAFolderGoesAtTheEndOfItsTest() throws {
        let test = MakesAFolder(selector: #selector(MakesAFolder.testMakesAFolder))
        test.run()
        let made = try XCTUnwrap(MakesAFolder.made)
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path), "left behind: \(made.path)")
    }
}
