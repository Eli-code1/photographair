import XCTest
@testable import IndoorAirMapperCore

/// The camera-only test's scans move from Caches (which iOS may clear) to a kept folder, never lost on the way.
final class LocalScanFolderMoveTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("scanmove-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func scan(_ name: String, in folder: URL, text: String) throws {
        let dir = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: dir.appendingPathComponent("capture.json"))
    }

    private func text(_ name: String, in folder: URL) throws -> String {
        String(decoding: try Data(contentsOf: folder.appendingPathComponent("\(name)/capture.json")), as: UTF8.self)
    }

    func testEveryScanMovesAcross() throws {
        let old = base.appendingPathComponent("old"), new = base.appendingPathComponent("new")
        try scan("a", in: old, text: "A")
        try scan("b", in: old, text: "B")
        XCTAssertEqual(LocalScanFolderMove.move(from: old, to: new), 2)
        XCTAssertEqual(try text("a", in: new), "A")
        XCTAssertEqual(try text("b", in: new), "B")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.appendingPathComponent("a").path))
    }

    /// A scan of the same name already kept stays as it is, and the old one stays where it was.
    func testAScanAlreadyThereIsNeverOverwritten() throws {
        let old = base.appendingPathComponent("old"), new = base.appendingPathComponent("new")
        try scan("a", in: old, text: "old")
        try scan("a", in: new, text: "new")
        XCTAssertEqual(LocalScanFolderMove.move(from: old, to: new), 0)
        XCTAssertEqual(try text("a", in: new), "new")
        XCTAssertEqual(try text("a", in: old), "old")
    }

    func testNoOldFolderMovesNothing() {
        XCTAssertEqual(LocalScanFolderMove.move(from: base.appendingPathComponent("none"), to: base.appendingPathComponent("new")), 0)
    }
}
