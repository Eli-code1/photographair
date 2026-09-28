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
    /// Bit 3: checksum and sizes follow the data, and their fields in the local header are zero.
    static let dataDescriptorFlag: UInt16 = 1 << 3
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

    /// The format counts years from 1980 in 7 bits.
    static let firstYear = 1980
    static let lastYear = firstYear + 127
    /// 1980-01-01 00:00:00, for dates before the format begins.
    static let earliest = DOSTimestamp(year: firstYear, month: 1, day: 1, hour: 0, minute: 0, second: 0)
    /// 2107-12-31 23:59:58, for dates after the format ends. Seconds are stored in steps of 2.
    static let latest = DOSTimestamp(year: lastYear, month: 12, day: 31, hour: 23, minute: 59, second: 58)

    /// Time: hour in bits 11 to 15, minute in bits 5 to 10, half the second in bits 0 to 4.
    /// Date: year since 1980 in bits 9 to 15, month in bits 5 to 8, day in bits 0 to 4.
    private init(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) {
        time = UInt16(hour) << 11 | UInt16(minute) << 5 | UInt16(second) / 2
        date = UInt16(year - Self.firstYear) << 9 | UInt16(month) << 5 | UInt16(day)
    }

    /// Uses the device time zone because unzip tools interpret DOS timestamps as local time.
    init(_ date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? Self.firstYear
        guard year >= Self.firstYear else {
            self = .earliest
            return
        }
        guard year <= Self.lastYear else {
            self = .latest
            return
        }
        self.init(
            year: year, month: parts.month ?? 1, day: parts.day ?? 1,
            hour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0
        )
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
