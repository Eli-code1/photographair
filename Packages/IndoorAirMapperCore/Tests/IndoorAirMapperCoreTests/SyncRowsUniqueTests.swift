import XCTest
@testable import IndoorAirMapperCore

/// 2026-10-22: the same picture twice in one batch made the lab refuse the whole batch.
final class SyncRowsUniqueTests: XCTestCase {
    func testPicturesWithTheSameHashGoOnce() {
        let a: SyncRow = ["sha256": .text("aaa"), "kind": .text("photo")]
        let b: SyncRow = ["sha256": .text("aaa"), "kind": .text("scan")]
        let c: SyncRow = ["sha256": .text("ccc"), "kind": .text("scan")]
        let unique = SyncRows.uniqueByKey([a, b, c], list: .pictures)
        XCTAssertEqual(unique.count, 2)
        XCTAssertEqual(unique.first?["kind"], .text("photo"), "the first of each key stays")
    }

    func testAppendOnlyListsKeepEveryRow() {
        let row: SyncRow = ["roomID": .text("r")]
        XCTAssertEqual(SyncRows.uniqueByKey([row, row], list: .roomVersions).count, 2)
        XCTAssertNil(SyncRows.keyColumn(of: .ventVersions))
        XCTAssertEqual(SyncRows.keyColumn(of: .devices), "deviceID")
    }
}
