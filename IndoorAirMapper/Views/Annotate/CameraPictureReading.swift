import ARKit
import RealityKit
import UIKit

/// Reads a picture as a coarse grid of brightness, 0 (black) to 1 (white), row by row from the
/// top left. The mean of the grid is the brightness of the picture.
///
/// Three pictures can be read, and they are not the same when the app draws the camera picture
/// itself (`OwnCameraPicture`): what RealityKit draws in the view (its snapshot), what the user
/// sees in the region of the view (a snapshot of the window, which also has what lies under
/// the view), and the camera image of the frame as the view shows it.
@MainActor
enum CameraPictureReading {
    static let columns = 16
    static let rows = 12

    static func mean(_ grid: [Double]?) -> Double? {
        guard let grid, !grid.isEmpty else { return nil }
        return grid.reduce(0, +) / Double(grid.count)
    }

    /// What RealityKit draws in the view.
    static func snapshotGrid(of arView: ARView) async -> [Double]? {
        let image: UIImage? = await withCheckedContinuation { continuation in
            arView.snapshot(saveToHDR: false) { continuation.resume(returning: $0) }
        }
        return image?.cgImage.flatMap(grid(of:))
    }

    /// What the user sees in the region of `view`, from a snapshot of its window.
    static func screenGrid(of view: UIView) -> [Double]? {
        guard let window = view.window, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        let region = view.convert(view.bounds, to: window)
        let size = CGSize(width: columns, height: rows)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let scaleX = size.width / region.width
        let scaleY = size.height / region.height
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let drawn = CGRect(
                x: -region.minX * scaleX, y: -region.minY * scaleY,
                width: window.bounds.width * scaleX, height: window.bounds.height * scaleY
            )
            window.drawHierarchy(in: drawn, afterScreenUpdates: false)
        }
        return image.cgImage.flatMap(grid(of:))
    }

    #if DEBUG
    /// The camera image of `frame` turned and cut the way a view of `viewSize` shows it, read
    /// from the brightness plane of the image. The frame is used only inside this function.
    /// Only the device self test reads it.
    static func cameraGrid(of frame: ARFrame, orientation: UIInterfaceOrientation, viewSize: CGSize) -> [Double]? {
        let buffer = frame.capturedImage
        guard viewSize.width > 0, viewSize.height > 0, CVPixelBufferGetPlaneCount(buffer) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let luma = base.assumingMemoryBound(to: UInt8.self)
        // The display transform turns image points into view points, both from 0 to 1.
        let viewToImage = frame.displayTransform(for: orientation, viewportSize: viewSize).inverted()
        var grid: [Double] = []
        grid.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let viewPoint = CGPoint(x: (Double(column) + 0.5) / Double(columns), y: (Double(row) + 0.5) / Double(rows))
                let imagePoint = viewPoint.applying(viewToImage)
                let x = min(max(Int(imagePoint.x * Double(width)), 0), width - 1)
                let y = min(max(Int(imagePoint.y * Double(height)), 0), height - 1)
                grid.append(Double(luma[y * bytesPerRow + x]) / 255)
            }
        }
        return grid
    }
    #endif

    private static func grid(of image: CGImage) -> [Double]? {
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        guard drawn else { return nil }
        var grid: [Double] = []
        grid.reserveCapacity(columns * rows)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let sum = Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])
            grid.append(Double(sum) / 765)
        }
        return grid
    }
}
