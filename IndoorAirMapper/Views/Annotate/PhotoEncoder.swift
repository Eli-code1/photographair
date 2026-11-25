import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UIKit

struct EncodedPhoto: Sendable {
    let data: Data
    let fileExtension: String
}

/// Turns the camera image of one ARFrame into a HEIC file (JPEG when HEIC encoding is not
/// available), off the main actor (spec §46, §150, §151).
enum PhotoEncoder {
    enum Quality {
        static let heic: Float = 0.8
        static let jpeg: Float = 0.85
    }

    static let noFrameMessage = "The camera is not running, so no picture was taken. Wait until the camera view appears and try again."
    static let encodingFailedMessage = "The picture could not be encoded, so nothing was saved. The room is still saved. Try again."

    /// The pixel buffer from `ARFrame.capturedImage`, taken out of the frame so the frame itself
    /// is released at once. ARKit never writes to a delivered buffer again and this value is
    /// only read by the encoder, which is why it may cross to the encoding task.
    struct Source: @unchecked Sendable {
        let pixelBuffer: CVPixelBuffer
        let orientation: CGImagePropertyOrientation

        init(pixelBuffer: CVPixelBuffer, interfaceOrientation: UIInterfaceOrientation) {
            self.pixelBuffer = pixelBuffer
            orientation = PhotoEncoder.orientation(for: interfaceOrientation)
        }
    }

    /// The captured image is in the sensor's landscape orientation (home side right). The
    /// orientation is baked into the pixels, so the photo is upright in Files and in any viewer.
    static func orientation(for interfaceOrientation: UIInterfaceOrientation) -> CGImagePropertyOrientation {
        switch interfaceOrientation {
        case .portrait: return .right
        case .portraitUpsideDown: return .left
        case .landscapeLeft: return .down
        case .landscapeRight, .unknown: return .up
        @unknown default: return .up
        }
    }

    /// The buffer is converted inside this one call and the source is dropped when it returns,
    /// so no camera buffer outlives the encoding.
    static func encode(_ source: Source) async -> EncodedPhoto? {
        await Task.detached(priority: .userInitiated) {
            encodeNow(source)
        }.value
    }

    private static func encodeNow(_ source: Source) -> EncodedPhoto? {
        let image = CIImage(cvPixelBuffer: source.pixelBuffer).oriented(source.orientation)
        let context = CIContext()
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let heicOptions = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): Quality.heic]
        if let heic = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace, options: heicOptions) {
            return EncodedPhoto(data: heic, fileExtension: "heic")
        }
        let jpegOptions = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): Quality.jpeg]
        if let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: jpegOptions) {
            return EncodedPhoto(data: jpeg, fileExtension: "jpg")
        }
        return nil
    }
}
