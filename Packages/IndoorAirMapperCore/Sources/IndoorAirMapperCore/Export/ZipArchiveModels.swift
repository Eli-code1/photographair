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
    case notAZipFile
    case truncated
    case checksumMismatch(path: String)
    case unsupportedCompression(path: String)
    case entryNotFound(String)
}
