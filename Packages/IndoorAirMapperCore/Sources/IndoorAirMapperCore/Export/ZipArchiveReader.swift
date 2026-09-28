import Foundation

/// Reads archives made by `ZipArchiveWriter` (and other plain, non ZIP64 archives) so exports
/// can be validated before they are shared. Everything is checked against the file bounds,
/// because the input may be damaged or hand crafted.
public struct ZipArchiveReader: Sendable {
    public let entries: [ZipEntry]
    private let archive: Data
    private let records: [String: CentralRecord]

    private struct CentralRecord: Sendable {
        /// The name as it is spelled in the central directory.
        var name: Data
        var flags: UInt16
        var method: UInt16
        var crc32: UInt32
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    public init(url: URL) throws {
        let archive: Data
        do {
            archive = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ZipArchiveError.cannotReadSource(url.path)
        }
        let end = try Self.findEndOfCentralDirectory(in: archive)
        let parsed = try Self.parseCentralDirectory(in: archive, end: end)
        self.archive = archive
        self.entries = parsed.entries
        self.records = parsed.records
    }

    /// Verifies the CRC. Refuses paths that could escape an extraction folder even when such an
    /// entry is present, so no caller can accidentally write it to disk.
    public func data(forEntryPath path: String) throws -> Data {
        guard ZipFormat.isSafeEntryPath(path) else {
            throw ZipArchiveError.invalidPath(path)
        }
        guard let record = records[path] else {
            throw ZipArchiveError.entryNotFound(path)
        }
        guard record.flags & ZipFormat.encryptedFlag == 0 else {
            throw ZipArchiveError.unsupportedCompression(path: path)
        }

        let header = record.localHeaderOffset
        guard let signature = archive.littleEndianUInt32(at: header),
              let nameLength = archive.littleEndianUInt16(at: header + 26),
              let extraLength = archive.littleEndianUInt16(at: header + 28) else {
            throw ZipArchiveError.truncated
        }
        guard signature == ZipFormat.localFileHeaderSignature else {
            throw ZipArchiveError.notAZipFile
        }
        try checkLocalHeader(at: header, nameLength: Int(nameLength), against: record, path: path)
        let start = header + ZipFormat.localFileHeaderSize + Int(nameLength) + Int(extraLength)
        let (endOfData, overflow) = start.addingReportingOverflow(record.compressedSize)
        guard !overflow, endOfData <= archive.count else {
            throw ZipArchiveError.truncated
        }
        let payload = archive.subdata(in: archive.startIndex + start ..< archive.startIndex + endOfData)

        let contents: Data
        switch record.method {
        case ZipFormat.methodStored:
            guard payload.count == record.uncompressedSize else {
                throw ZipArchiveError.checksumMismatch(path: path)
            }
            contents = payload
        case ZipFormat.methodDeflate:
            // A corrupted deflate stream usually fails to decode at all. That is the same
            // problem as a bad CRC from the caller's point of view: the bytes are damaged.
            guard let inflated = ZipCodec.inflate(payload, expectedSize: record.uncompressedSize) else {
                throw ZipArchiveError.checksumMismatch(path: path)
            }
            contents = inflated
        default:
            throw ZipArchiveError.unsupportedCompression(path: path)
        }
        guard ZipCodec.crc32(contents) == record.crc32 else {
            throw ZipArchiveError.checksumMismatch(path: path)
        }
        return contents
    }

    /// A reader that takes an archive as a stream trusts the local header, one that seeks
    /// trusts the central directory. Only an entry on which both agree is handed out.
    private func checkLocalHeader(at header: Int, nameLength: Int, against record: CentralRecord, path: String) throws {
        let nameStart = header + ZipFormat.localFileHeaderSize
        guard let flags = archive.littleEndianUInt16(at: header + 6),
              let method = archive.littleEndianUInt16(at: header + 8),
              let crc = archive.littleEndianUInt32(at: header + 14),
              let compressedSize = archive.littleEndianUInt32(at: header + 18),
              let uncompressedSize = archive.littleEndianUInt32(at: header + 22),
              nameStart + nameLength <= archive.count else {
            throw ZipArchiveError.truncated
        }
        // Byte for byte, and against the name in the central record, not against `path`: two
        // strings that are equal can be spelled with different bytes (an accent as its own
        // character or as part of the letter).
        let name = archive.subdata(in: archive.startIndex + nameStart ..< archive.startIndex + nameStart + nameLength)
        guard name == record.name, method == record.method else {
            throw ZipArchiveError.headerMismatch(path: path)
        }
        // With a data descriptor the three fields of the local header are zero by the format.
        guard flags & ZipFormat.dataDescriptorFlag == 0 else { return }
        guard crc == record.crc32, Int(compressedSize) == record.compressedSize, Int(uncompressedSize) == record.uncompressedSize else {
            throw ZipArchiveError.headerMismatch(path: path)
        }
    }

    // MARK: Parsing

    private struct EndOfCentralDirectory {
        var offset: Int
        var entryCount: Int
        var directorySize: Int
        var directoryOffset: Int
    }

    /// The end record sits in the last 22 bytes plus an optional comment of up to 64 KB, so the
    /// search walks back from the end and accepts a signature only if the comment length it
    /// declares reaches exactly to the end of the file.
    private static func findEndOfCentralDirectory(in archive: Data) throws -> EndOfCentralDirectory {
        let size = ZipFormat.endOfCentralDirectorySize
        guard archive.count >= size else {
            throw ZipArchiveError.notAZipFile
        }
        let lowest = max(0, archive.count - size - ZipFormat.maximumCommentLength)
        var candidate = archive.count - size
        while candidate >= lowest {
            if archive.littleEndianUInt32(at: candidate) == ZipFormat.endOfCentralDirectorySignature,
               let commentLength = archive.littleEndianUInt16(at: candidate + 20),
               candidate + size + Int(commentLength) == archive.count {
                return try parseEnd(in: archive, at: candidate)
            }
            candidate -= 1
        }
        // A file that starts like a ZIP but has no end record lost its tail.
        if archive.littleEndianUInt32(at: 0) == ZipFormat.localFileHeaderSignature {
            throw ZipArchiveError.truncated
        }
        throw ZipArchiveError.notAZipFile
    }

    private static func parseEnd(in archive: Data, at offset: Int) throws -> EndOfCentralDirectory {
        guard let disk = archive.littleEndianUInt16(at: offset + 4),
              let directoryDisk = archive.littleEndianUInt16(at: offset + 6),
              let entryCount = archive.littleEndianUInt16(at: offset + 10),
              let directorySize = archive.littleEndianUInt32(at: offset + 12),
              let directoryOffset = archive.littleEndianUInt32(at: offset + 16) else {
            throw ZipArchiveError.truncated
        }
        // Split archives and ZIP64 are never produced by this app. In a ZIP64 archive the largest
        // value of a field says that the real value is in the ZIP64 record.
        guard disk == 0, directoryDisk == 0, entryCount != UInt16.max, directorySize != UInt32.max, directoryOffset != UInt32.max else {
            throw ZipArchiveError.notAZipFile
        }
        let end = EndOfCentralDirectory(
            offset: offset,
            entryCount: Int(entryCount),
            directorySize: Int(directorySize),
            directoryOffset: Int(directoryOffset)
        )
        guard end.directoryOffset + end.directorySize <= offset else {
            throw ZipArchiveError.truncated
        }
        return end
    }

    private static func parseCentralDirectory(in archive: Data, end: EndOfCentralDirectory) throws -> (entries: [ZipEntry], records: [String: CentralRecord]) {
        let directoryEnd = end.directoryOffset + end.directorySize
        var cursor = end.directoryOffset
        var entries: [ZipEntry] = []
        var records: [String: CentralRecord] = [:]

        for _ in 0 ..< end.entryCount {
            guard cursor + ZipFormat.centralDirectoryHeaderSize <= directoryEnd,
                  let signature = archive.littleEndianUInt32(at: cursor),
                  let flags = archive.littleEndianUInt16(at: cursor + 8),
                  let method = archive.littleEndianUInt16(at: cursor + 10),
                  let crc = archive.littleEndianUInt32(at: cursor + 16),
                  let compressedSize = archive.littleEndianUInt32(at: cursor + 20),
                  let uncompressedSize = archive.littleEndianUInt32(at: cursor + 24),
                  let nameLength = archive.littleEndianUInt16(at: cursor + 28),
                  let extraLength = archive.littleEndianUInt16(at: cursor + 30),
                  let commentLength = archive.littleEndianUInt16(at: cursor + 32),
                  let localHeaderOffset = archive.littleEndianUInt32(at: cursor + 42) else {
                throw ZipArchiveError.truncated
            }
            guard signature == ZipFormat.centralDirectorySignature else {
                throw ZipArchiveError.notAZipFile
            }
            guard compressedSize != UInt32.max, uncompressedSize != UInt32.max, localHeaderOffset != UInt32.max else {
                throw ZipArchiveError.notAZipFile
            }
            let nameStart = cursor + ZipFormat.centralDirectoryHeaderSize
            let next = nameStart + Int(nameLength) + Int(extraLength) + Int(commentLength)
            guard next <= directoryEnd else {
                throw ZipArchiveError.truncated
            }
            let nameBytes = archive.subdata(in: archive.startIndex + nameStart ..< archive.startIndex + nameStart + Int(nameLength))
            // Invalid UTF-8 becomes U+FFFD rather than failing, so the entry still shows up in
            // validation reports. Such a name can never match a safe path lookup by accident.
            let path = String(decoding: nameBytes, as: UTF8.self)

            entries.append(ZipEntry(path: path, uncompressedSize: Int(uncompressedSize), crc32: crc))
            // If a name repeats, lookups return the first copy.
            if records[path] == nil {
                records[path] = CentralRecord(
                    name: nameBytes,
                    flags: flags,
                    method: method,
                    crc32: crc,
                    compressedSize: Int(compressedSize),
                    uncompressedSize: Int(uncompressedSize),
                    localHeaderOffset: Int(localHeaderOffset)
                )
            }
            cursor = next
        }
        return (entries, records)
    }
}
