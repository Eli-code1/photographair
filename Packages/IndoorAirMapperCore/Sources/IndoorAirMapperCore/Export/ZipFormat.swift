import Foundation

/// Record layouts and limits from the PKWARE APPNOTE, limited to what this app writes:
/// no ZIP64, no encryption, no data descriptors.
enum ZipFormat {
    static let localFileHeaderSignature: UInt32 = 0x0403_4B50
    static let centralDirectorySignature: UInt32 = 0x0201_4B50
    static let endOfCentralDirectorySignature: UInt32 = 0x0605_4B50

    static let localFileHeaderSize = 30
    static let centralDirectoryHeaderSize = 46
    static let endOfCentralDirectorySize = 22
    static let maximumCommentLength = Int(UInt16.max)

    static let methodStored: UInt16 = 0
    static let methodDeflate: UInt16 = 8

    static let encryptedFlag: UInt16 = 1 << 0
    /// Bit 11: names are UTF-8. Without it, readers assume IBM code page 437 and mangle accents.
    static let utf8NameFlag: UInt16 = 1 << 11

    /// Upper byte 3 = Unix, so readers honor the permission bits in the external attributes.
    /// Lower byte 20 = format version 2.0.
    static let versionMadeBy: UInt16 = 3 << 8 | 20
    static let versionNeededStored: UInt16 = 10
    static let versionNeededDeflate: UInt16 = 20
    /// Regular file, rw-r--r--, so extracted files are readable by everyone on the machine.
    static let regularFileExternalAttributes: UInt32 = 0o100644 << 16

    /// 0xFFFFFFFF and 0xFFFF are ZIP64 escape markers, so the largest plain values are one less.
    static let maximumPlainSize = UInt64(UInt32.max) - 1
    static let maximumPlainEntryCount = Int(UInt16.max) - 1

    /// Rejects paths that could escape the extraction folder or be read differently by
    /// Windows tools: empty, absolute, backslashes, NUL, and ".", "..", or empty components.
    static func isSafeEntryPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else {
            return false
        }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { component in
            !component.isEmpty && component != "." && component != ".."
        }
    }
}

/// MS-DOS date and time as stored in ZIP headers: 2 second resolution, years 1980...2107.
struct DOSTimestamp: Equatable {
    var time: UInt16
    var date: UInt16

    /// Uses the device time zone because unzip tools interpret DOS timestamps as local time.
    init(_ date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? 1980
        guard year >= 1980 else {
            self.time = 0
            self.date = 1 << 5 | 1
            return
        }
        guard year <= 2107 else {
            self.time = 23 << 11 | 59 << 5 | 29
            self.date = 127 << 9 | 12 << 5 | 31
            return
        }
        let hour = UInt16(parts.hour ?? 0)
        let minute = UInt16(parts.minute ?? 0)
        let second = UInt16(parts.second ?? 0)
        self.time = hour << 11 | minute << 5 | second / 2
        self.date = UInt16(year - 1980) << 9 | UInt16(parts.month ?? 1) << 5 | UInt16(parts.day ?? 1)
    }
}

extension Data {
    mutating func appendLittleEndian(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    /// Nil when the read would run past the end, so callers can report truncation.
    func littleEndianUInt16(at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= count else { return nil }
        let base = startIndex + offset
        return UInt16(self[base]) | UInt16(self[base + 1]) << 8
    }

    func littleEndianUInt32(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        let base = startIndex + offset
        return UInt32(self[base]) | UInt32(self[base + 1]) << 8 | UInt32(self[base + 2]) << 16 | UInt32(self[base + 3]) << 24
    }
}
