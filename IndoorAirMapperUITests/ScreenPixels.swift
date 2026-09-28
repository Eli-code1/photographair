import XCTest
import UIKit

/// The pixels of a screenshot, turned upright to match the app's window, so element frames
/// (which are in the window's coordinates) point at the right pixels in landscape too. In
/// landscape the simulator's screenshot comes in the screen's native portrait orientation.
struct ScreenPixels {
    let data: [UInt8]
    let width: Int
    let height: Int
    /// Pixels per point.
    let scale: CGFloat
    /// The upright picture, for saving.
    let image: UIImage

    @MainActor init?(_ screenshot: XCUIScreenshot, windowSize: CGSize = XCUIApplication().windows.firstMatch.frame.size) {
        guard let upright = Self.upright(screenshot.image, windowSize: windowSize), let cgImage = upright.cgImage, upright.size.width > 0 else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        self.width = width
        self.height = height
        image = upright
        scale = CGFloat(width) / upright.size.width
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = buffer.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        data = buffer
    }

    /// Drawn with its own orientation, then turned a quarter counterclockwise when it is still
    /// portrait while the window is landscape (landscapeLeft, as the tests use it), or the reverse.
    private static func upright(_ image: UIImage, windowSize: CGSize) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let drawn = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        let imageIsWide = drawn.size.width > drawn.size.height
        let windowIsWide = windowSize.width > windowSize.height
        guard windowSize.width > 0, imageIsWide != windowIsWide else { return drawn }
        let turned = CGSize(width: drawn.size.height, height: drawn.size.width)
        return UIGraphicsImageRenderer(size: turned, format: format).image { context in
            let cg = context.cgContext
            cg.translateBy(x: turned.width / 2, y: turned.height / 2)
            cg.rotate(by: windowIsWide ? -.pi / 2 : .pi / 2)
            drawn.draw(at: CGPoint(x: -drawn.size.width / 2, y: -drawn.size.height / 2))
        }
    }

    /// Relative luminance (WCAG 2) of the pixel at a point.
    func luminance(atX x: Int, y: Int) -> Double {
        let i = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        func channel(_ value: UInt8) -> Double {
            let c = Double(value) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(data[i]) + 0.7152 * channel(data[i + 1]) + 0.0722 * channel(data[i + 2])
    }

    /// Every pixel's luminance inside a rectangle given in points.
    func luminances(in rect: CGRect) -> [Double] {
        let clipped = rect.intersection(CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale))
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return [] }
        var values: [Double] = []
        for y in Int(clipped.minY * scale)..<Int(clipped.maxY * scale) {
            for x in Int(clipped.minX * scale)..<Int(clipped.maxX * scale) {
                values.append(luminance(atX: x, y: y))
            }
        }
        return values
    }
}
