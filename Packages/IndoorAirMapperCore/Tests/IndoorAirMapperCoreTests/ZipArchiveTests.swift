import XCTest
@testable import IndoorAirMapperCore

final class ZipArchiveTests: XCTestCase {
    private var workFolder: URL!
    private let fileManager = FileManager.default
    private let root = "Engineering214"
    /// 2026-09-27 10:30:00 local time, so DOS timestamps are reproducible.
    private let fixedDate: Date = {
        var components = DateComponents(year: 2026, month: 9, day: 27, hour: 10, minute: 30, second: 0)
        components.timeZone = .current
        return Calendar(identifier: .gregorian).date(from: components) ?? Date(timeIntervalSince1970: 0)
    }()

    override func setUpWithError() throws {
        workFolder = fileManager.temporaryDirectory.appendingPathComponent("ZipArchiveTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: workFolder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workFolder, fileManager.fileExists(atPath: workFolder.path) {
            try fileManager.removeItem(at: workFolder)
        }
    }

    // MARK: Helpers

    /// Deterministic pseudo random bytes (SplitMix64) so failures are reproducible.
    private func seededRandomBytes(count: Int, seed: UInt64) -> Data {
        var state = seed
        var bytes = [UInt8]()
        bytes.reserveCapacity(count)
        while bytes.count < count {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            withUnsafeBytes(of: z.littleEndian) { bytes.append(contentsOf: $0.prefix(count - bytes.count)) }
        }
        return Data(bytes)
    }

    private func write(_ data: Data, to relativePath: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(relativePath)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func makeFolder(_ name: String) throws -> URL {
        let url = workFolder.appendingPathComponent(name)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The sample tree from the brief. Returns the source folder and its expected contents.
    private func makeSampleTree() throws -> (URL, [String: Data]) {
        let source = try makeFolder("source")
        let files: [String: Data] = [
            "a.txt": Data("Sampler S1 placed near the supply diffuser.\n".utf8),
            "nested/b.json": Data(#"{"schemaVersion": 1, "samplers": []}"#.utf8),
            "nested/deep/c.bin": seededRandomBytes(count: 1_048_576, seed: 214),
            // Packs well, so the tree always has an entry that is deflated next to ones that are stored.
            "nested/samplers.csv": Data(String(repeating: "room-214,AE-104,Apollo,0.5000,1.2000,-1.0000\r\n", count: 2000).utf8),
            "empty.txt": Data()
        ]
        for (path, data) in files {
            try write(data, to: path, in: source)
        }
        return (source, files)
    }

    private func archive(_ source: URL, name: String = "out.zip") throws -> URL {
        let url = workFolder.appendingPathComponent(name)
        try ZipArchiveWriter.createArchive(at: url, fromDirectory: source, rootFolderName: root, modificationDate: fixedDate)
        return url
    }

    private func assertThrows(_ expected: ZipArchiveError, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? ZipArchiveError, expected, file: file, line: line)
        }
    }

    /// Offset of the first entry's data, read from the first local file header.
    private func firstEntryDataOffset(_ bytes: Data) -> Int {
        let nameLength = Int(bytes[26]) | Int(bytes[27]) << 8
        let extraLength = Int(bytes[28]) | Int(bytes[29]) << 8
        return 30 + nameLength + extraLength
    }

    // MARK: Round trip

    func testSampleTreeRoundTripsByteForByteUnderTheRootFolder() throws {
        let (source, files) = try makeSampleTree()
        let reader = try ZipArchiveReader(url: try archive(source))

        let expectedPaths = files.keys.map { "\(root)/\($0)" }.sorted()
        XCTAssertEqual(reader.entries.map(\.path), expectedPaths)
        for entry in reader.entries {
            XCTAssertTrue(entry.path.hasPrefix("\(root)/"), entry.path)
            let relative = String(entry.path.dropFirst(root.count + 1))
            let expected = try XCTUnwrap(files[relative])
            XCTAssertEqual(entry.uncompressedSize, expected.count)
            XCTAssertEqual(try reader.data(forEntryPath: entry.path), expected, entry.path)
        }
    }

    func testUnicodeFileAndFolderNamesRoundTrip() throws {
        let source = try makeFolder("source")
        let path = "room ü 214/notes é.txt"
        let content = Data("Fenêtre ouverte 🌬️".utf8)
        try write(content, to: path, in: source)

        let reader = try ZipArchiveReader(url: try archive(source))
        XCTAssertEqual(reader.entries.map(\.path), ["\(root)/\(path)"])
        XCTAssertEqual(try reader.data(forEntryPath: "\(root)/\(path)"), content)
    }

    func testHighlyCompressibleMegabyteProducesArchiveUnder100KB() throws {
        let source = try makeFolder("source")
        let line = Data("sampler,1.2000,3.4000,-0.5000,classroom air sample\n".utf8)
        var big = Data()
        while big.count < 1_048_576 { big.append(line) }
        try write(big, to: "big.csv", in: source)

        let url = try archive(source)
        let size = try XCTUnwrap(try fileManager.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertLessThan(size, 100_000)
        XCTAssertEqual(try ZipArchiveReader(url: url).data(forEntryPath: "\(root)/big.csv"), big)
    }

    func testSameInputAndDateGiveIdenticalArchives() throws {
        let (source, _) = try makeSampleTree()
        let first = try Data(contentsOf: try archive(source, name: "first.zip"))
        let second = try Data(contentsOf: try archive(source, name: "second.zip"))
        XCTAssertEqual(first, second)
    }

    func testLocalHeaderCarriesUTF8FlagAndTheDOSTimestamp() throws {
        let source = try makeFolder("source")
        try write(Data("x".utf8), to: "a.txt", in: source)
        let bytes = try Data(contentsOf: try archive(source))

        let flags = UInt16(bytes[6]) | UInt16(bytes[7]) << 8
        XCTAssertEqual(flags & 0x0800, 0x0800)
        let time = UInt16(bytes[10]) | UInt16(bytes[11]) << 8
        let date = UInt16(bytes[12]) | UInt16(bytes[13]) << 8
        XCTAssertEqual(time, UInt16(10 << 11 | 30 << 5 | 0))
        XCTAssertEqual(date, UInt16((2026 - 1980) << 9 | 9 << 5 | 27))
    }

    func testEmptySourceDirectoryProducesValidArchiveWithZeroEntries() throws {
        let reader = try ZipArchiveReader(url: try archive(try makeFolder("empty")))
        XCTAssertEqual(reader.entries, [])
    }

    func testSymbolicLinksAreSkippedNotFollowed() throws {
        let source = try makeFolder("source")
        try write(Data("real".utf8), to: "real.txt", in: source)
        let outside = try makeFolder("outside")
        try write(Data("secret".utf8), to: "secret.txt", in: outside)
        try fileManager.createSymbolicLink(at: source.appendingPathComponent("link.txt"), withDestinationURL: outside.appendingPathComponent("secret.txt"))
        try fileManager.createSymbolicLink(at: source.appendingPathComponent("linkedFolder"), withDestinationURL: outside)

        let reader = try ZipArchiveReader(url: try archive(source))
        XCTAssertEqual(reader.entries.map(\.path), ["\(root)/real.txt"])
    }

    // MARK: Writer errors

    func testMissingSourceDirectoryThrowsCannotReadSource() {
        let missing = workFolder.appendingPathComponent("does-not-exist")
        XCTAssertThrowsError(try archive(missing)) { error in
            guard case .cannotReadSource = error as? ZipArchiveError else {
                return XCTFail("expected cannotReadSource, got \(error)")
            }
        }
    }

    func testSourceThatIsAFileThrowsCannotReadSource() throws {
        let file = workFolder.appendingPathComponent("plain.txt")
        try Data("x".utf8).write(to: file)
        XCTAssertThrowsError(try archive(file)) { error in
            guard case .cannotReadSource = error as? ZipArchiveError else {
                return XCTFail("expected cannotReadSource, got \(error)")
            }
        }
    }

    func testUnsafeRootFolderNamesAreRejected() throws {
        let source = try makeFolder("source")
        for name in ["", "..", "../escape", "/absolute", #"back\slash"#, "a/b"] {
            assertThrows(.invalidPath(name)) {
                try ZipArchiveWriter.createArchive(at: workFolder.appendingPathComponent("x.zip"), fromDirectory: source, rootFolderName: name)
            }
        }
    }

    func testSourceFileNameWithBackslashIsRejected() throws {
        let source = try makeFolder("source")
        try write(Data("x".utf8), to: #"odd\name.txt"#, in: source)
        assertThrows(.invalidPath(#"\#(root)/odd\name.txt"#)) { _ = try archive(source) }
        XCTAssertFalse(fileManager.fileExists(atPath: workFolder.appendingPathComponent("out.zip").path))
    }

    func testFileOver4GBIsRejectedWithoutZIP64() throws {
        let source = try makeFolder("source")
        let url = source.appendingPathComponent("huge.bin")
        XCTAssertTrue(fileManager.createFile(atPath: url.path, contents: nil))
        // A sparse file: APFS reports the size without allocating the space.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(UInt32.max) + 1)
        try handle.close()

        XCTAssertThrowsError(try archive(source)) { error in
            // Audit STORE-4: its own error, so the export can say the project is too large.
            guard case .tooLarge = error as? ZipArchiveError else {
                return XCTFail("expected tooLarge, got \(error)")
            }
        }
        XCTAssertFalse(fileManager.fileExists(atPath: workFolder.appendingPathComponent("out.zip").path))
    }

    func testUnwritableDestinationThrowsCannotWrite() throws {
        let source = try makeFolder("source")
        let destination = workFolder.appendingPathComponent("missing-folder/out.zip")
        XCTAssertThrowsError(try ZipArchiveWriter.createArchive(at: destination, fromDirectory: source, rootFolderName: root)) { error in
            guard case .cannotWrite = error as? ZipArchiveError else {
                return XCTFail("expected cannotWrite, got \(error)")
            }
        }
    }

    // MARK: Reader errors

    func testFlippedByteInStoredEntryThrowsChecksumMismatch() throws {
        let source = try makeFolder("source")
        try write(seededRandomBytes(count: 4096, seed: 7), to: "random.bin", in: source)
        try assertFlippedDataByteIsDetected(source: source, entryPath: "\(root)/random.bin")
    }

    func testFlippedByteInDeflatedEntryThrowsChecksumMismatch() throws {
        let source = try makeFolder("source")
        try write(Data(String(repeating: "air sample ", count: 2000).utf8), to: "text.txt", in: source)
        try assertFlippedDataByteIsDetected(source: source, entryPath: "\(root)/text.txt")
    }

    private func assertFlippedDataByteIsDetected(source: URL, entryPath: String, line: UInt = #line) throws {
        let url = try archive(source)
        var bytes = try Data(contentsOf: url)
        let start = firstEntryDataOffset(bytes)
        bytes[start + 5] ^= 0x01
        try bytes.write(to: url)

        let reader = try ZipArchiveReader(url: url)
        assertThrows(.checksumMismatch(path: entryPath), line: line) { _ = try reader.data(forEntryPath: entryPath) }
    }

    func testArchiveCutToHalfThrowsTruncatedOrNotAZipFile() throws {
        let (source, _) = try makeSampleTree()
        let url = try archive(source)
        let bytes = try Data(contentsOf: url)
        try bytes.prefix(bytes.count / 2).write(to: url)

        XCTAssertThrowsError(try ZipArchiveReader(url: url)) { error in
            let zipError = error as? ZipArchiveError
            XCTAssertTrue(zipError == .truncated || zipError == .notAZipFile, "got \(error)")
        }
    }

    func testNonZipFileThrowsNotAZipFile() throws {
        let url = workFolder.appendingPathComponent("notes.zip")
        try Data(String(repeating: "this is not a zip archive\n", count: 40).utf8).write(to: url)
        assertThrows(.notAZipFile) { _ = try ZipArchiveReader(url: url) }

        try Data().write(to: url)
        assertThrows(.notAZipFile) { _ = try ZipArchiveReader(url: url) }
    }

    func testMissingEntryThrowsEntryNotFound() throws {
        let (source, _) = try makeSampleTree()
        let reader = try ZipArchiveReader(url: try archive(source))
        assertThrows(.entryNotFound("\(root)/nope.txt")) { _ = try reader.data(forEntryPath: "\(root)/nope.txt") }
    }

    /// Builds an archive and then renames its single entry in place, the way a hostile tool
    /// could, to check the reader never hands out data for a path that escapes the folder.
    func testReaderRefusesDataForUnsafeEntryPaths() throws {
        let source = try makeFolder("source")
        try write(Data("payload".utf8), to: "c/evil.txt", in: source)
        let original = Data("\(root)/c/evil.txt".utf8)
        let hostileNames = ["../../../../../c/evil.txt", "/ngineering214/c/evil.txt", #"Engineering214\c/evil.txt"#]

        for (index, hostile) in hostileNames.enumerated() {
            let hostileBytes = Data(hostile.utf8)
            XCTAssertEqual(hostileBytes.count, original.count, hostile)
            let url = try archive(source, name: "hostile\(index).zip")
            var bytes = try Data(contentsOf: url)
            var searchStart = bytes.startIndex
            while let range = bytes.range(of: original, in: searchStart..<bytes.endIndex) {
                bytes.replaceSubrange(range, with: hostileBytes)
                searchStart = range.upperBound
            }
            try bytes.write(to: url)

            let reader = try ZipArchiveReader(url: url)
            XCTAssertEqual(reader.entries.map(\.path), [hostile])
            assertThrows(.invalidPath(hostile)) { _ = try reader.data(forEntryPath: hostile) }
        }
    }

    // MARK: Interoperability

    #if os(macOS)
    @discardableResult
    private func runUnzip(_ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        // An unzip that never ends (a prompt, a damaged archive) fails the test after a minute instead of hanging the run.
        let deadline = Date().addingTimeInterval(60)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            XCTFail("unzip didn't finish within a minute")
        }
        return process.terminationStatus
    }

    func testSystemUnzipAcceptsTheArchive() throws {
        let (source, _) = try makeSampleTree()
        XCTAssertEqual(try runUnzip(["-t", try archive(source).path]), 0)
    }

    func testSystemUnzipReproducesIdenticalFiles() throws {
        let (source, files) = try makeSampleTree()
        let unicodePath = "room ü 214/notes é.txt"
        let unicodeContent = Data("Fenêtre ouverte".utf8)
        try write(unicodeContent, to: unicodePath, in: source)
        let destination = try makeFolder("extracted")
        let archiveURL = try archive(source)
        let methods = Set(ZipTestArchive.methods(in: try Data(contentsOf: archiveURL)).values)
        XCTAssertEqual(methods, [ZipFormat.methodStored, ZipFormat.methodDeflate], "unzip must be tried on both methods")

        XCTAssertEqual(try runUnzip(["-q", archiveURL.path, "-d", destination.path]), 0)

        var expected = files
        expected[unicodePath] = unicodeContent
        for (relative, data) in expected {
            let extracted = destination.appendingPathComponent(root).appendingPathComponent(relative)
            XCTAssertEqual(try Data(contentsOf: extracted), data, relative)
        }
    }
    #endif
}
