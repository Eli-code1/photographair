import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Archives for the tests of the ZIP reader: written by the app's own writer, then changed byte
/// by byte the way damage or a hostile tool would.
struct ZipTestArchive {
    static let root = "Engineering214"

    let folder: URL
    var bytes: Data

    /// `files` maps a path inside the archive, without the root folder, to its contents.
    init(files: [String: Data]) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ZipTestArchive-\(UUID().uuidString)")
        let source = folder.appendingPathComponent("source")
        for (path, data) in files {
            let url = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let archive = folder.appendingPathComponent("written.zip")
        try ZipArchiveWriter.createArchive(at: archive, fromDirectory: source, rootFolderName: Self.root, modificationDate: Date(timeIntervalSince1970: 1_790_000_000))
        bytes = try Data(contentsOf: archive)
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The archive as it is now, read by the reader under test.
    func reader() throws -> ZipArchiveReader {
        let url = folder.appendingPathComponent("changed-\(UUID().uuidString).zip")
        try bytes.write(to: url)
        return try ZipArchiveReader(url: url)
    }

    /// Where the end record starts. The writer adds no comment, so it is the last 22 bytes.
    var endRecordOffset: Int { bytes.count - ZipFormat.endOfCentralDirectorySize }

    /// Where the first record of the central directory starts.
    var directoryOffset: Int {
        Int(bytes.littleEndianUInt32(at: endRecordOffset + 16) ?? 0)
    }

    mutating func write(_ value: UInt16, at offset: Int) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8(value >> 8)
    }

    mutating func write(_ value: UInt32, at offset: Int) {
        for index in 0..<4 {
            bytes[offset + index] = UInt8((value >> (8 * UInt32(index))) & 0xFF)
        }
    }

    /// The compression method of every entry, read from the central directory.
    static func methods(in archive: Data) -> [String: UInt16] {
        var methods: [String: UInt16] = [:]
        let end = archive.count - ZipFormat.endOfCentralDirectorySize
        guard let count = archive.littleEndianUInt16(at: end + 10), let start = archive.littleEndianUInt32(at: end + 16) else { return [:] }
        var cursor = Int(start)
        for _ in 0..<Int(count) {
            guard let method = archive.littleEndianUInt16(at: cursor + 10),
                  let nameLength = archive.littleEndianUInt16(at: cursor + 28),
                  let extraLength = archive.littleEndianUInt16(at: cursor + 30),
                  let commentLength = archive.littleEndianUInt16(at: cursor + 32) else { return methods }
            let nameStart = cursor + ZipFormat.centralDirectoryHeaderSize
            let name = archive.subdata(in: archive.startIndex + nameStart ..< archive.startIndex + nameStart + Int(nameLength))
            methods[String(decoding: name, as: UTF8.self)] = method
            cursor = nameStart + Int(nameLength) + Int(extraLength) + Int(commentLength)
        }
        return methods
    }
}
