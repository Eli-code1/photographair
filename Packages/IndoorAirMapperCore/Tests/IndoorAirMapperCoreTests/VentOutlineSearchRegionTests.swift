import CoreGraphics
import XCTest
@testable import IndoorAirMapperCore

/// Task 142: the part of the camera picture the visit camera's one-tap search cuts out, and its corners put back.
final class VentOutlineSearchRegionTests: XCTestCase {
    func testTheMiddle45PercentOfALandscapePictureIsCutInWholePixels() throws {
        let rect = try XCTUnwrap(VentOutlineSearchRegion.pixelRect(of: VentOutlineSearchRegion.centered(fraction: 0.45), imageWidth: 1920, imageHeight: 1440))
        XCTAssertEqual(rect, CGRect(x: 528, y: 396, width: 864, height: 648))
    }

    func testAPointOfTheCutIsPutBackIntoTheWholePicture() throws {
        let width = 1440, height = 1920
        let rect = try XCTUnwrap(VentOutlineSearchRegion.pixelRect(of: VentOutlineSearchRegion.centered(fraction: 0.45), imageWidth: width, imageHeight: height))
        let covered = VentOutlineSearchRegion.covered(by: rect, imageWidth: width, imageHeight: height)
        // The cut's corners are the region's corners, its middle the picture's middle.
        let low = VentOutlineSearchRegion.wholePicturePoint(CGPoint(x: 0, y: 0), cutCovering: covered)
        let high = VentOutlineSearchRegion.wholePicturePoint(CGPoint(x: 1, y: 1), cutCovering: covered)
        let middle = VentOutlineSearchRegion.wholePicturePoint(CGPoint(x: 0.5, y: 0.5), cutCovering: covered)
        XCTAssertEqual(low.x, rect.minX / CGFloat(width), accuracy: 1e-9)
        XCTAssertEqual(low.y, rect.minY / CGFloat(height), accuracy: 1e-9)
        XCTAssertEqual(high.x, rect.maxX / CGFloat(width), accuracy: 1e-9)
        XCTAssertEqual(high.y, rect.maxY / CGFloat(height), accuracy: 1e-9)
        XCTAssertEqual(middle.x, 0.5, accuracy: 1e-3)
        XCTAssertEqual(middle.y, 0.5, accuracy: 1e-3)
    }

    func testAnOffCenterRegionKeepsItsSideAndARegionOffThePictureIsNone() throws {
        // Bottom left origin: a region low on the picture stays low.
        let rect = try XCTUnwrap(VentOutlineSearchRegion.pixelRect(of: CGRect(x: 0.1, y: 0.05, width: 0.2, height: 0.3), imageWidth: 1000, imageHeight: 800))
        XCTAssertEqual(rect, CGRect(x: 100, y: 40, width: 200, height: 240))
        XCTAssertNil(VentOutlineSearchRegion.pixelRect(of: CGRect(x: 1.2, y: 0, width: 0.2, height: 0.2), imageWidth: 1000, imageHeight: 800))
        XCTAssertNil(VentOutlineSearchRegion.pixelRect(of: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), imageWidth: 0, imageHeight: 800))
    }
}
