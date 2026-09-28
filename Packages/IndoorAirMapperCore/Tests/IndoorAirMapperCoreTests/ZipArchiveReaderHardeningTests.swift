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

    // MARK: Sizes

    func testInflateRefusesASizeThatNoDeflateStreamOfThatLengthCanReach() throws {
        let deflated = try XCTUnwrap(ZipCodec.deflate(contents))
        XCTAssertLessThanOrEqual(contents.count, ZipCodec.maximumInflatedSize(ofCompressedSize: deflated.count))
        XCTAssertEqual(ZipCodec.inflate(deflated, expectedSize: contents.count), contents)

        XCTAssertEqual(ZipCodec.maximumInflatedSize(ofCompressedSize: 10), 10_320)
        XCTAssertEqual(ZipCodec.maximumInflatedSize(ofCompressedSize: Int.max), Int.max, "no overflow")
        XCTAssertNil(ZipCodec.inflate(Data(count: 10), expectedSize: 10_321))
        XCTAssertNil(ZipCodec.inflate(deflated, expectedSize: 3_000_000_000))
    }

    func testEntryThatClaimsFourGigabytesIsRefused() throws {
        // The uncompressed size, in the central record and in the local header at the start of
        // the file: the largest value that is not the ZIP64 marker.
        archive.write(UInt32.max - 1, at: archive.directoryOffset + 24)
        archive.write(UInt32.max - 1, at: 22)
        let reader = try archive.reader()
        assertThrows(.checksumMismatch(path: path)) { _ = try reader.data(forEntryPath: path) }
    }

    // MARK: Local header against central record

    /// The archive has one entry, so its local header is at the start of the file.
    private let localHeader = 0

    func testLocalHeaderThatNamesAnotherFileIsRefused() throws {
        let nameStart = localHeader + ZipFormat.localFileHeaderSize
        XCTAssertEqual(archive.bytes.subdata(in: nameStart ..< nameStart + path.utf8.count), Data(path.utf8))
        archive.bytes[nameStart + path.utf8.count - 5] = UInt8(ascii: "x")

        let reader = try archive.reader()
        XCTAssertEqual(reader.entries.map(\.path), [path], "the central directory still names a.txt")
        assertThrows(.headerMismatch(path: path)) { _ = try reader.data(forEntryPath: path) }
    }

    func testNameWithAccentsReadsHoweverTheCallerSpellsIt() throws {
        let composed = "notes \u{E9}.txt"
        let decomposed = "notes e\u{301}.txt"
        XCTAssertEqual(composed, decomposed)
        XCTAssertNotEqual(Data(composed.utf8), Data(decomposed.utf8))
        let accents = try ZipTestArchive(files: [composed: contents])
        defer { accents.remove() }
        let reader = try accents.reader()
        XCTAssertEqual(try reader.data(forEntryPath: "\(ZipTestArchive.root)/\(composed)"), contents)
        XCTAssertEqual(try reader.data(forEntryPath: "\(ZipTestArchive.root)/\(decomposed)"), contents)
    }

    func testLocalHeaderWithAnotherMethodIsRefused() throws {
        archive.write(ZipFormat.methodStored, at: localHeader + 8)
        let reader = try archive.reader()
        assertThrows(.headerMismatch(path: path)) { _ = try reader.data(forEntryPath: path) }
    }

    func testLocalHeaderWithAnotherChecksumOrSizeIsRefused() throws {
        for (offset, name) in [(14, "checksum"), (18, "compressed size"), (22, "uncompressed size")] {
            var changed: ZipTestArchive = archive
            let value = try XCTUnwrap(changed.bytes.littleEndianUInt32(at: localHeader + offset), name)
            changed.write(value ^ 1, at: localHeader + offset)
            let reader = try changed.reader()
            assertThrows(.headerMismatch(path: path)) { _ = try reader.data(forEntryPath: path) }
        }
    }

    func testLocalHeaderThatLeavesChecksumAndSizesToADataDescriptorIsRead() throws {
        // Tools that write an archive as a stream set bit 3 and put zeros in the local header.
        // The values that count are then the ones of the central record.
        archive.write(ZipFormat.utf8NameFlag | ZipFormat.dataDescriptorFlag, at: localHeader + 6)
        for offset in [14, 18, 22] {
            archive.write(UInt32(0), at: localHeader + offset)
        }
        XCTAssertEqual(try archive.reader().data(forEntryPath: path), contents)
    }
}
