import Foundation

/// Packs files into a .usdz. A usdz is a ZIP with three rules of its own: nothing is compressed,
/// the first file is the scene, and the data of every file starts at a multiple of 64 bytes
/// from the start of the archive, so a program can use the data in place without copying it.
///
/// The export's own ZIP writer compresses and does not align, which is right for the export and
/// wrong here. It is left as it is, and this writer shares only the record layouts with it.
enum USDZArchiveWriter {
    struct Entry: Equatable, Sendable {
        /// File name inside the archive, for example "room.usda".
        var path: String
        var contents: Data
    }

    static let alignment = 64
    /// Marks the padding in a local header. The ID is the one Pixar's own tools write.
    static let paddingFieldID: UInt16 = 0x1986
    /// An extra field has an ID and a length of two bytes each, so it cannot be shorter.
    private static let extraFieldHeaderSize = 4

    /// The whole archive as bytes. `entries.first` must be the scene. Rooms are small, so the
    /// archive is built in memory.
    static func archive(entries: [Entry], modificationDate: Date = Date()) throws -> Data {
        guard !entries.isEmpty else {
            throw ZipArchiveError.cannotWrite("A usdz needs at least the scene file.")
        }
        guard entries.count <= ZipFormat.maximumPlainEntryCount else {
            throw ZipArchiveError.cannotWrite("Too many files for a usdz without ZIP64 (\(entries.count)).")
        }
        let timestamp = DOSTimestamp(modificationDate)
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            guard ZipFormat.isSafeEntryPath(entry.path) else {
                throw ZipArchiveError.invalidPath(entry.path)
            }
            let name = Data(entry.path.utf8)
            guard name.count <= Int(UInt16.max) else {
                throw ZipArchiveError.invalidPath(entry.path)
            }
            guard UInt64(entry.contents.count) <= ZipFormat.maximumPlainSize, UInt64(archive.count) <= ZipFormat.maximumPlainSize else {
                throw ZipArchiveError.cannotWrite("The usdz would be larger than 4 GB, which needs ZIP64.")
            }
            let crc = ZipCodec.crc32(entry.contents)
            let size = UInt32(entry.contents.count)
            let localHeaderOffset = UInt32(archive.count)
            let padding = paddingLength(headerOffset: archive.count, nameLength: name.count)

            archive.appendLittleEndian(ZipFormat.localFileHeaderSignature)
            archive.appendLittleEndian(ZipFormat.versionNeededStored)
            archive.appendLittleEndian(ZipFormat.utf8NameFlag)
            archive.appendLittleEndian(ZipFormat.methodStored)
            archive.appendLittleEndian(timestamp.time)
            archive.appendLittleEndian(timestamp.date)
            archive.appendLittleEndian(crc)
            archive.appendLittleEndian(size)
            archive.appendLittleEndian(size)
            archive.appendLittleEndian(UInt16(name.count))
            archive.appendLittleEndian(UInt16(padding))
            archive.append(name)
            if padding > 0 {
                archive.appendLittleEndian(paddingFieldID)
                archive.appendLittleEndian(UInt16(padding - extraFieldHeaderSize))
                archive.append(Data(count: padding - extraFieldHeaderSize))
            }
            archive.append(entry.contents)

            centralDirectory.appendLittleEndian(ZipFormat.centralDirectorySignature)
            centralDirectory.appendLittleEndian(ZipFormat.versionMadeBy)
            centralDirectory.appendLittleEndian(ZipFormat.versionNeededStored)
            centralDirectory.appendLittleEndian(ZipFormat.utf8NameFlag)
            centralDirectory.appendLittleEndian(ZipFormat.methodStored)
            centralDirectory.appendLittleEndian(timestamp.time)
            centralDirectory.appendLittleEndian(timestamp.date)
            centralDirectory.appendLittleEndian(crc)
            centralDirectory.appendLittleEndian(size)
            centralDirectory.appendLittleEndian(size)
            centralDirectory.appendLittleEndian(UInt16(name.count))
            centralDirectory.appendLittleEndian(UInt16(0))            // extra field length
            centralDirectory.appendLittleEndian(UInt16(0))            // comment length
            centralDirectory.appendLittleEndian(UInt16(0))            // disk number start
            centralDirectory.appendLittleEndian(UInt16(0))            // internal attributes
            centralDirectory.appendLittleEndian(ZipFormat.regularFileExternalAttributes)
            centralDirectory.appendLittleEndian(localHeaderOffset)
            centralDirectory.append(name)
        }

        let directoryOffset = archive.count
        guard UInt64(directoryOffset) <= ZipFormat.maximumPlainSize, UInt64(centralDirectory.count) <= ZipFormat.maximumPlainSize else {
            throw ZipArchiveError.cannotWrite("The usdz would be larger than 4 GB, which needs ZIP64.")
        }
        archive.append(centralDirectory)
        archive.appendLittleEndian(ZipFormat.endOfCentralDirectorySignature)
        archive.appendLittleEndian(UInt16(0))                // number of this disk
        archive.appendLittleEndian(UInt16(0))                // disk where the central directory starts
        archive.appendLittleEndian(UInt16(entries.count))
        archive.appendLittleEndian(UInt16(entries.count))
        archive.appendLittleEndian(UInt32(centralDirectory.count))
        archive.appendLittleEndian(UInt32(directoryOffset))
        archive.appendLittleEndian(UInt16(0))                // comment length
        return archive
    }

    /// How many bytes of extra field the local header needs so that the data after it starts at
    /// a multiple of 64. 0 when it already does. Never 1, 2, or 3, because an extra field is at
    /// least 4 bytes long: then a whole block of 64 is added.
    static func paddingLength(headerOffset: Int, nameLength: Int) -> Int {
        let dataOffset = headerOffset + ZipFormat.localFileHeaderSize + nameLength
        let missing = (alignment - dataOffset % alignment) % alignment
        guard missing > 0 else { return 0 }
        return missing < extraFieldHeaderSize ? missing + alignment : missing
    }
}
