import CoreGraphics
import CoreVideo
import XCTest
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Task 142: the visit camera's one-tap search (`VisionVentOutlineFinder.rectangles`) runs Vision on a made-up camera
/// picture, a white picture with dark rectangles, and its corners must be where the rectangles are in the whole picture
/// (normalized, origin at the top left, as ARKit raycasts take them). Before the fix the search mapped Vision's corners
/// back from its region a second time, so they came out shrunk toward the middle.
final class VisionVentOutlineFinderTests: XCTestCase {
    /// A white BGRA picture with dark rectangles, each given in pixels with the origin at the top left.
    private func picture(width: Int, height: Int, rectangles: [CGRect]) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &made), kCVReturnSuccess)
        let buffer = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let context = try XCTUnwrap(CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        for rectangle in rectangles {
            // A bitmap context has its origin at the bottom left.
            context.fill(CGRect(x: rectangle.minX, y: CGFloat(height) - rectangle.maxY, width: rectangle.width, height: rectangle.height))
        }
        return buffer
    }

    /// The same picture as ARKit hands it: biplanar YUV, full range (420f). White is Y 255, the dark rectangles Y 25, and
    /// every color sample neutral (128).
    private func cameraPicture(width: Int, height: Int, rectangles: [CGRect]) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attributes, &made), kCVReturnSuccess)
        let buffer = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self)
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            for x in 0..<width {
                let dark = rectangles.contains { $0.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) }
                luma[y * lumaRow + x] = dark ? 25 : 255
            }
        }
        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)).assumingMemoryBound(to: UInt8.self)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for row in 0..<CVPixelBufferGetHeightOfPlane(buffer, 1) {
            for byte in 0..<chromaRow { chroma[row * chromaRow + byte] = 128 }
        }
        return buffer
    }

    /// The found rectangle whose corners are within `tolerance` of `expected` (pixels, origin at the top left).
    private func found(_ expected: CGRect, among found: [HVACImageCandidate], width: Int, height: Int, tolerance: CGFloat = 0.01) -> HVACImageCandidate? {
        let w = CGFloat(width), h = CGFloat(height)
        let left = expected.minX / w, right = expected.maxX / w, top = expected.minY / h, bottom = expected.maxY / h
        return found.first { candidate in
            let xs = [candidate.topLeft.x, candidate.topRight.x, candidate.bottomRight.x, candidate.bottomLeft.x]
            let ys = [candidate.topLeft.y, candidate.topRight.y, candidate.bottomRight.y, candidate.bottomLeft.y]
            return abs(xs.min()! - left) <= tolerance && abs(xs.max()! - right) <= tolerance
                && abs(ys.min()! - top) <= tolerance && abs(ys.max()! - bottom) <= tolerance
        }
    }

    private func describe(_ found: [HVACImageCandidate]) -> String {
        found.map { String(format: "TL %.3f,%.3f BR %.3f,%.3f", $0.topLeft.x, $0.topLeft.y, $0.bottomRight.x, $0.bottomRight.y) }.joined(separator: "; ")
    }

    func testALandscapePictureGivesTheCornersWhereTheRectangleIs() async throws {
        // Off the middle but inside the searched middle 45 percent; another rectangle outside it is not searched.
        let inside = CGRect(x: 1000, y: 500, width: 300, height: 200)
        let outside = CGRect(x: 60, y: 1100, width: 300, height: 220)
        let buffer = try picture(width: 1920, height: 1440, rectangles: [inside, outside])
        let rectangles = await VisionVentOutlineFinder.rectangles(in: VentOutlineFrame(pixelBuffer: buffer))
        XCTAssertNotNil(found(inside, among: rectangles, width: 1920, height: 1440), describe(rectangles))
        XCTAssertNil(found(outside, among: rectangles, width: 1920, height: 1440), describe(rectangles))
    }

    func testAPortraitPictureGivesTheCornersWhereTheRectangleIs() async throws {
        let inside = CGRect(x: 600, y: 1000, width: 250, height: 200)
        let buffer = try picture(width: 1440, height: 1920, rectangles: [inside])
        let rectangles = await VisionVentOutlineFinder.rectangles(in: VentOutlineFrame(pixelBuffer: buffer))
        XCTAssertNotNil(found(inside, among: rectangles, width: 1440, height: 1920), describe(rectangles))
    }

    func testACameraPictureInYUVGivesTheCornersWhereTheRectangleIs() async throws {
        let inside = CGRect(x: 1000, y: 500, width: 300, height: 200)
        let buffer = try cameraPicture(width: 1920, height: 1440, rectangles: [inside])
        let rectangles = await VisionVentOutlineFinder.rectangles(in: VentOutlineFrame(pixelBuffer: buffer))
        XCTAssertNotNil(found(inside, among: rectangles, width: 1920, height: 1440), describe(rectangles))
    }

    func testARectangleNearTheEdgeOfTheSearchedPartKeepsItsCorners() async throws {
        // The searched part runs from 0.275 to 0.725 of each side: this one starts just inside its top left corner.
        let nearTheEdge = CGRect(x: 560, y: 420, width: 200, height: 140)
        let buffer = try picture(width: 1920, height: 1440, rectangles: [nearTheEdge])
        let rectangles = await VisionVentOutlineFinder.rectangles(in: VentOutlineFrame(pixelBuffer: buffer))
        XCTAssertNotNil(found(nearTheEdge, among: rectangles, width: 1920, height: 1440), describe(rectangles))
    }
}
