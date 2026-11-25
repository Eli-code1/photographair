import Foundation

public struct ZipEntry: Equatable, Sendable {
    /// Forward slashes, no leading slash.
    public var path: String
    public var uncompressedSize: Int
    public var crc32: UInt32

    public init(path: String, uncompressedSize: Int, crc32: UInt32) {
        self.path = path
        self.uncompressedSize = uncompressedSize
        self.crc32 = crc32
    }
}

public enum ZipArchiveError: Error, Equatable {
    case invalidPath(String)
    case cannotReadSource(String)
    case cannotWrite(String)
    /// Audit STORE-4: past what a ZIP file without ZIP64 holds (4 GB, 65,534 files). Trying again can't help.
    case tooLarge(String)
    case notAZipFile
    case truncated
    case checksumMismatch(path: String)
    /// The header in front of the data of an entry says something else than the central
    /// directory. Tools read one or the other, so they would not agree on what the entry is.
    case headerMismatch(path: String)
    case unsupportedCompression(path: String)
    case entryNotFound(String)
}
