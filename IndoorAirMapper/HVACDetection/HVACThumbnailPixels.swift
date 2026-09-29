import CoreGraphics
import Foundation
import ImageIO
import IndoorAirMapperCore

/// Task 40: decodes a candidate's thumbnail into pixels for `HVACThumbnailFacts`. The pixels live
/// only for this call; nothing is kept or logged.
enum HVACThumbnailPixels {
    static func facts(jpeg: Data, corners: [CGPoint]) -> HVACThumbnailFacts? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // Row 0 of the memory is the top of the image.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return HVACThumbnailFacts.compute(rgba: pixels, width: width, height: height, corners: corners.map(HVACThumbnailPoint.init))
    }
}
