import XCTest
@testable import IndoorAirMapperCore

/// What the reader does with archives that are damaged or made to mislead. The export is checked
/// with this reader before it is shared, so what it accepts must be what other tools will read.
final class ZipArchiveReaderHardeningTests: XCTestCase {
    private let path = "\(ZipTestArchive.root)/a.txt"
    private let contents = Data(String(repeating: "Sampler S1 placed near the supply diffuser.\n", count: 400).utf8)
    private var archive: ZipTestArchive!

    override func setUpWithError() throws {
        archive = try ZipTestArchive(files: ["a.txt": contents])
    }

    override func tearDown() {
        archive?.remove()
    }

    private func assertThrows(_ expected: ZipArchiveError, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? ZipArchiveError, expected, file: file, line: line)
        }
    }

    func testTheUnchangedArchiveReads() throws {
        XCTAssertEqual(try archive.reader().data(forEntryPath: path), contents)
        XCTAssertEqual(ZipTestArchive.methods(in: archive.bytes), [path: ZipFormat.methodDeflate])
    }

    // MARK: ZIP64

    func testEntryCountThatIsTheZip64MarkerIsRefused() throws {
        // 0xFFFF says "the real count is in the ZIP64 record", which this reader does not read.
        archive.write(UInt16.max, at: archive.endRecordOffset + 8)
        archive.write(UInt16.max, at: archive.endRecordOffset + 10)
        assertThrows(.notAZipFile) { _ = try archive.reader() }
    }
}
