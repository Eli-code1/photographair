import XCTest
@testable import IndoorAirMapperCore

final class USDZArchiveWriterTests: XCTestCase {
    private func entry(_ path: String, _ text: String) -> USDZArchiveWriter.Entry {
        USDZArchiveWriter.Entry(path: path, contents: Data(text.utf8))
    }

    /// Where the data of each file starts, read from the archive itself.
    private func dataOffsets(in archive: Data) throws -> [(path: String, offset: Int, method: UInt16, extraLength: Int)] {
        var result: [(String, Int, UInt16, Int)] = []
        var offset = 0
        while let signature = archive.littleEndianUInt32(at: offset), signature == ZipFormat.localFileHeaderSignature {
            let method = try XCTUnwrap(archive.littleEndianUInt16(at: offset + 8))
            let size = Int(try XCTUnwrap(archive.littleEndianUInt32(at: offset + 18)))
            let nameLength = Int(try XCTUnwrap(archive.littleEndianUInt16(at: offset + 26)))
            let extraLength = Int(try XCTUnwrap(archive.littleEndianUInt16(at: offset + 28)))
            let nameStart = offset + ZipFormat.localFileHeaderSize
            let name = String(decoding: archive[nameStart..<(nameStart + nameLength)], as: UTF8.self)
            let dataStart = nameStart + nameLength + extraLength
            result.append((name, dataStart, method, extraLength))
            offset = dataStart + size
        }
        return result
    }

    func testDataOfEveryFileStartsAtAMultipleOf64() throws {
        // Names of every length from 1 to 70 move the start of the data through every position.
        let entries = (1...70).map { entry(String(repeating: "a", count: $0) + ".usda", String(repeating: "x", count: $0 * 7)) }
        let archive = try USDZArchiveWriter.archive(entries: entries)

        let found = try dataOffsets(in: archive)
        XCTAssertEqual(found.count, 70)
        for file in found {
            XCTAssertEqual(file.offset % 64, 0, "\(file.path) starts at \(file.offset)")
        }
    }

    func testNothingIsCompressedAndTheFirstFileIsTheScene() throws {
        let archive = try USDZArchiveWriter.archive(entries: [entry("room.usda", String(repeating: "same ", count: 500)), entry("notes.txt", "second")])
        let found = try dataOffsets(in: archive)

        XCTAssertEqual(found.map(\.path), ["room.usda", "notes.txt"])
        XCTAssertEqual(found.map(\.method), [ZipFormat.methodStored, ZipFormat.methodStored])
        let first = found[0]
        XCTAssertEqual(String(decoding: archive[first.offset..<(first.offset + 10)], as: UTF8.self), "same same ")
    }

    func testPaddingIsNeverShorterThanAnExtraFieldCanBe() {
        for headerOffset in 0..<200 {
            for nameLength in 1..<80 {
                let padding = USDZArchiveWriter.paddingLength(headerOffset: headerOffset, nameLength: nameLength)
                XCTAssertTrue(padding == 0 || padding >= 4, "padding \(padding)")
                XCTAssertLessThan(padding, 68)
                XCTAssertEqual((headerOffset + 30 + nameLength + padding) % 64, 0)
            }
        }
    }

    func testTheExportsOwnReaderGetsTheSameBytesBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("USDZArchiveWriterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("room.usdz")
        let entries = [entry("room.usda", "#usda 1.0\n"), entry("second.txt", "Café")]
        try USDZArchiveWriter.archive(entries: entries).write(to: file)

        let reader = try ZipArchiveReader(url: file)
        XCTAssertEqual(reader.entries.map(\.path), ["room.usda", "second.txt"])
        XCTAssertEqual(try reader.data(forEntryPath: "room.usda"), Data("#usda 1.0\n".utf8))
        XCTAssertEqual(try reader.data(forEntryPath: "second.txt"), Data("Café".utf8))
    }

    func testSameInputAndDateGiveTheSameBytes() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let entries = [entry("room.usda", "#usda 1.0\n")]
        XCTAssertEqual(try USDZArchiveWriter.archive(entries: entries, modificationDate: date), try USDZArchiveWriter.archive(entries: entries, modificationDate: date))
    }

    func testEmptyAndUnsafeInputIsRefused() {
        XCTAssertThrowsError(try USDZArchiveWriter.archive(entries: []))
        for path in ["", "/room.usda", "../room.usda", "a\\b.usda", "a//b.usda"] {
            XCTAssertThrowsError(try USDZArchiveWriter.archive(entries: [entry(path, "x")]), path)
        }
    }
}
