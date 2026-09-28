import Compression
import Foundation
import zlib

/// CRC-32 and raw deflate for ZIP entries, using only system libraries.
enum ZipCodec {
    /// zlib takes a 32 bit length, so large buffers are fed in chunks.
    private static let crcChunkSize = 1 << 30

    static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { raw -> UInt32 in
            var crc = zlib.crc32(0, nil, 0)
            guard let base = raw.bindMemory(to: Bytef.self).baseAddress else {
                return UInt32(truncatingIfNeeded: crc)
            }
            var offset = 0
            while offset < raw.count {
                let length = min(crcChunkSize, raw.count - offset)
                crc = zlib.crc32(crc, base + offset, uInt(length))
                offset += length
            }
            return UInt32(truncatingIfNeeded: crc)
        }
    }

    /// Returns raw deflate data only when it is strictly smaller than the input, otherwise nil
    /// and the caller stores the bytes. COMPRESSION_ZLIB emits RFC 1951 raw deflate with no
    /// zlib header, which is exactly what ZIP method 8 expects.
    static func deflate(_ data: Data) -> Data? {
        let capacity = data.count - 1
        guard capacity > 0 else { return nil }
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            data.withUnsafeBytes { source -> Int in
                guard
                    let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                    let sourceBase = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_encode_buffer(destinationBase, capacity, sourceBase, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        // 0 means the output did not fit. A result equal to the capacity could be a cut off
        // stream, so it is treated the same way and the entry is stored instead.
        guard written > 0, written < capacity else { return nil }
        output.count = written
        return output
    }

    /// Deflate cannot pack more than this many bytes into one: a match of 258 bytes takes at
    /// least 2 bits.
    static let maximumDeflateRatio = 1032

    /// The most bytes a deflate stream of `compressedSize` bytes can decode to.
    static func maximumInflatedSize(ofCompressedSize compressedSize: Int) -> Int {
        let (size, overflow) = compressedSize.multipliedReportingOverflow(by: maximumDeflateRatio)
        return overflow ? Int.max : size
    }

    /// Returns nil unless the stream decodes to exactly `expectedSize` bytes. A size that the
    /// stream cannot reach is refused before any memory is set aside for it, so a damaged or
    /// hostile header cannot ask for gigabytes.
    static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        guard expectedSize <= maximumInflatedSize(ofCompressedSize: data.count) else { return nil }
        // One spare byte: the decoder silently stops when the buffer is full, so a stream that
        // is longer than the header claims would otherwise look like an exact fit.
        let capacity = expectedSize + 1
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            data.withUnsafeBytes { source -> Int in
                guard
                    let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                    let sourceBase = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_decode_buffer(destinationBase, capacity, sourceBase, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        output.count = written
        return output
    }
}
