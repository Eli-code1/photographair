#if DEBUG
import XCTest
@testable import IndoorAirMapper

/// Faults the line review found in the camera-only test's code (test build only): each test failed before its fix.
final class CameraOnlyEditRulesTests: XCTestCase {
    private func room(_ w: Double = 4, _ h: Double = 3) -> RGBPlan {
        RGBPlan(corners: [SIMD2(0, 0), SIMD2(w, 0), SIMD2(w, h), SIMD2(0, h)], axes: [1, 0, 1, 0], height: 2.4, floor: 0)
    }

    /// A point seen before the first kept picture has no picture (-1, as the saved file's field says), not picture 0.
    func testPointSeenBeforeTheFirstPictureHasNoPicture() {
        XCTAssertEqual(RGBCaptureFile.pointTags([0, 2, 4], [-1, 0, 1, 4, 5]), [-1, 0, 0, 2, 2])
        XCTAssertEqual(RGBCaptureFile.pointTags([3], [1, 3]), [-1, 0])
        XCTAssertEqual(RGBCaptureFile.pointTags([], [1]), [-1])
    }

    /// Setting a locked wall's length that can't be applied leaves the plan as it was, lock included.
    func testRefusedLengthKeepsTheWallsLock() {
        var p = room()
        p.locked = [0, 2]
        let before = p
        XCTAssertFalse(p.setLength(0, 3.2))
        XCTAssertEqual(p, before)
    }

    /// A door on a step's side wall isn't squeezed to nothing when the step is dragged flush: it moves to a wall
    /// running the same way that has room for it.
    func testDoorOnAStepSideWallKeepsAWidthWhenTheStepGoesFlush() throws {
        var p = room()
        let mid = try XCTUnwrap(p.splitWall(0, at: SIMD2(2, 0)))
        XCTAssertTrue(p.moveWall(mid, by: -0.6))
        let side = mid - 1
        XCTAssertEqual(p.length(side), 0.6, accuracy: 1e-9)
        let k = p.addGap(kind: "door", wall: side, near: p.point(side, 0.3))
        XCTAssertTrue(p.moveWall(mid, by: 0.6))
        XCTAssertGreaterThan(p.length(p.gaps[k].wall), 1e-6)
        XCTAssertGreaterThanOrEqual(p.gaps[k].width, RGBPlan.minPiece)
    }

    /// A camera point lands on the same label pixel the edge tracer turned upright: the turn back works on whole
    /// pixels, as the tracer's does.
    func testLabelPixelTurnsBackOntoTheUprightPixel() {
        let w = 8, h = 6
        for turns in 0..<4 {
            for uy in 0..<h { for ux in 0..<w {
                // RGBEdgeTracer.picture's way from an upright pixel to the saved picture's pixel.
                var x = ux, y = uy, cw = w, ch = h
                for _ in 0..<turns { (x, y) = (ch - 1 - y, x); (cw, ch) = (ch, cw) }
                let got = RGBObjects.uprightPixel(x: Double(x) + 0.3, y: Double(y) + 0.7, savedW: cw, savedH: ch, turns: turns)
                XCTAssertTrue(got == (ux, uy), "turns \(turns): (\(ux), \(uy)) came back as \(got)")
            } }
        }
    }
}
#endif
