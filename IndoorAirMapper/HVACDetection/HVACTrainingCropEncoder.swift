import CoreGraphics
import Foundation
import ImageIO
import IndoorAirMapperCore
import UniformTypeIdentifiers

/// Turns a grayscale training crop into an image file (spec §44 names .heic files). HEIC encoding
/// is not available everywhere (for example in some simulators), so PNG is the fallback.
enum HVACTrainingCropEncoder {
    static func encode(_ samples: LuminanceSamples) -> (data: Data, fileExtension: String)? {
        guard samples.width > 0, samples.height > 0, samples.values.count == samples.width * samples.height,
              let provider = CGDataProvider(data: Data(samples.values) as CFData),
              let image = CGImage(
                width: samples.width,
                height: samples.height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: samples.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else { return nil }
        if let data = encode(image, as: .heic) { return (data, "heic") }
        if let data = encode(image, as: .png) { return (data, "png") }
        return nil
    }

    private static func encode(_ image: CGImage, as type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
