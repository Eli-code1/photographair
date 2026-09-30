import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentOutlineMeasurementTests: XCTestCase {
    /// A floor register of 0.31 by 0.07 m, long side along world X, centered at `center`.
    private let center = SIMD3<Float>(1.2, 0.0, -0.8)
    private var registerCorners: [SIMD3<Float>] {
        [center + SIMD3(-0.155, 0, -0.035), center + SIMD3(0.155, 0, -0.035), center + SIMD3(0.155, 0, 0.035), center + SIMD3(-0.155, 0, 0.035)]
    }

    /// A camera 1.2 m from the register, looking at it 60 degrees away from its normal.
    private func slantedCamera() -> ViewCamera {
        let angle: Float = 60 * .pi / 180
        let eye = center + SIMD3<Float>(0, cos(angle), sin(angle)) * 1.2
        return ViewCamera.looking(from: eye, at: center, verticalFOVRadians: 60 * .pi / 180, viewportSize: SIMD2(1024, 1366))
    }

    /// The corners as the app finds them: projected into the picture, rounded to whole points as
    /// Vision's corners would be, and put back onto the surface the tap hit.
    private func cornersSeenBy(_ camera: ViewCamera) throws -> [SIMD3<Float>] {
        try registerCorners.map { corner in
            let screen = try XCTUnwrap(camera.project(corner))
            let rounded = SIMD2<Float>(screen.x.rounded(), screen.y.rounded())
            let ray = try XCTUnwrap(camera.ray(through: rounded))
            return try XCTUnwrap(RayPlane.intersection(origin: ray.origin, direction: ray.direction, planePoint: center, planeNormal: SIMD3(0, 1, 0)))
        }
    }

    func testRegisterSeenAtASlantOf60DegreesKeepsItsSize() throws {
        let camera = slantedCamera()
        let corners = try cornersSeenBy(camera)
        let outline = try VentOutlineMeasurement.measure(corners: corners, tap: center, cameraPosition: camera.position).get()
        XCTAssertEqual(max(outline.widthMeters, outline.heightMeters), 0.31, accuracy: 0.01)
        XCTAssertEqual(min(outline.widthMeters, outline.heightMeters), 0.07, accuracy: 0.01)
        XCTAssertLessThan(simd_distance(outline.center, center), 0.01)
        XCTAssertEqual(simd_dot(outline.normal, SIMD3(0, 1, 0)), 1, accuracy: 0.01, "the normal faces the camera side of the floor")
        XCTAssertEqual(simd_determinant(outline.transform.simdMatrix), 1, accuracy: 1e-4)
    }

    func testCornersNotInOnePlaneAreRefused() {
        var corners = registerCorners
        corners[2].y += 0.05
        XCTAssertEqual(VentOutlineMeasurement.measure(corners: corners, tap: center, cameraPosition: center + SIMD3(0, 1, 0)), .failure(.notInOnePlane))
    }

    func testATapOutsideTheOutlineIsRefused() {
        let outside = center + SIMD3<Float>(0.4, 0, 0)
        XCTAssertEqual(VentOutlineMeasurement.measure(corners: registerCorners, tap: outside, cameraPosition: center + SIMD3(0, 1, 0)), .failure(.tapOutside))
    }

    func testTooSmallAndTooLargeAreRefused() {
        let tiny = registerCorners.map { center + ($0 - center) * 0.3 }
        XCTAssertEqual(VentOutlineMeasurement.measure(corners: tiny, tap: center, cameraPosition: center + SIMD3(0, 1, 0)), .failure(.tooSmall))
        let huge = registerCorners.map { center + ($0 - center) * 6 }
        XCTAssertEqual(VentOutlineMeasurement.measure(corners: huge, tap: center, cameraPosition: center + SIMD3(0, 1, 0)), .failure(.tooLarge))
    }

    func testNonFiniteIsRefused() {
        var corners = registerCorners
        corners[0].x = .nan
        XCTAssertEqual(VentOutlineMeasurement.measure(corners: corners, tap: center, cameraPosition: center + SIMD3(0, 1, 0)), .failure(.notFinite))
    }

    /// A corner dragged on screen lands on the outline's own plane, and the size follows.
    func testDraggingACornerMovesItOnThePlaneAndTheSizeFollows() throws {
        let camera = slantedCamera()
        let outline = try VentOutlineMeasurement.measure(corners: try cornersSeenBy(camera), tap: center, cameraPosition: camera.position).get()
        let target = registerCorners[1] + SIMD3<Float>(0.05, 0, 0)
        let screen = try XCTUnwrap(camera.project(target))
        let moved = try VentOutlineMeasurement.moving(outline, corner: 1, toScreenPoint: screen, camera: camera, tap: center).get()
        XCTAssertLessThan(simd_distance(moved.corners[1], target), 0.005)
        XCTAssertEqual(max(moved.widthMeters, moved.heightMeters), 0.335, accuracy: 0.01)
    }

    func testProjectionRoundTrips() throws {
        let camera = slantedCamera()
        let screen = try XCTUnwrap(camera.project(center))
        XCTAssertEqual(screen.x, 512, accuracy: 0.5)
        XCTAssertEqual(screen.y, 683, accuracy: 0.5)
        XCTAssertNil(camera.project(camera.position - camera.forward), "a point behind the camera has no place in the picture")
        let ray = try XCTUnwrap(camera.ray(through: screen))
        XCTAssertEqual(simd_dot(ray.direction, simd_normalize(center - camera.position)), 1, accuracy: 1e-4)
    }

    /// "The app saw this here": a candidate's own rectangle is offered first as the outline.
    func testACandidateGivesItsOutlineWithItsSize() throws {
        let candidate = HVACCandidate(
            id: UUID(), center: CodableVector3(center), normal: CodableVector3(x: 0, y: 1, z: 0),
            widthMeters: 0.31, heightMeters: 0.07, observationCount: 40, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.46, firstSeen: 0, lastSeen: 10, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        let corners = VentOutlineMeasurement.corners(of: candidate)
        XCTAssertEqual(corners.count, 4)
        let outline = try VentOutlineMeasurement.measure(corners: corners, tap: center + SIMD3(0.05, 0, 0), cameraPosition: center + SIMD3(0, 1, 0.3)).get()
        XCTAssertEqual(outline.widthMeters, 0.31, accuracy: 0.001)
        XCTAssertEqual(outline.heightMeters, 0.07, accuracy: 0.001)
        XCTAssertEqual(simd_dot(SIMD3<Float>(outline.transform.simdMatrix.columns.0.x, outline.transform.simdMatrix.columns.0.y, outline.transform.simdMatrix.columns.0.z), SIMD3(1, 0, 0)), 1, accuracy: 1e-3)
    }

    func testSizeTextToTheCentimeter() {
        XCTAssertEqual(VentOutlineTexts.size(widthMeters: 0.312, heightMeters: 0.068), "31 × 7 cm")
        XCTAssertEqual(VentOutlineTexts.size(widthMeters: 0.605, heightMeters: 0.605), "61 × 61 cm")
    }

    func testAnUnmeasuredSizeFormStartsUnknown() {
        let form = VentSizeForm.unmeasured(type: .supply, transform: .identity)
        XCTAssertFalse(form.isKnown)
        XCTAssertFalse(form.showsMeasuredNote)
    }

    func testTextsArePlain() {
        XCTAssertEqual(VentOutlineTexts.notFoundMessage, "The app could not find the edges. Pick a size or set it with the sliders.")
        XCTAssertEqual(VentOutlineConstants.searchSeconds, 3, "task 47: 3 s, was 2")
        for text in [VentOutlineTexts.notFoundMessage, VentOutlineTexts.looksRightTitle, VentOutlineTexts.setSizeMyselfTitle, VentOutlineTexts.measureByCornersTitle, VentOutlineTexts.findingHint, VentOutlineTexts.measuredNote] {
            for word in ["tracking", "limited", "frame", "\u{2014}"] { XCTAssertFalse(text.lowercased().contains(word)) }
        }
    }

    // MARK: - Task 40: the groups of slats of one long register are one outline

    private func rectangle(from x0: Float, to x1: Float, depth: Float = 0.06) -> [SIMD3<Float>] {
        [center + SIMD3(x0, 0, -depth / 2), center + SIMD3(x1, 0, -depth / 2), center + SIMD3(x1, 0, depth / 2), center + SIMD3(x0, 0, depth / 2)]
    }

    /// The owner's 0.32 by 0.06 m floor register, seen as two groups of slats with a gap of 2 cm
    /// between them. The tap lands on the gap. The outline is the whole register.
    func testTwoGroupsOfSlatsInALineAreOneOutline() throws {
        let camera = center + SIMD3<Float>(0, 1.2, 0.3)
        let parts = [rectangle(from: -0.16, to: -0.01), rectangle(from: 0.01, to: 0.16)]
        let outlines = VentOutlineMeasurement.measureJoined(cornerSets: parts, tap: center, cameraPosition: camera)
        let outline = try XCTUnwrap(outlines.first)
        XCTAssertEqual(outlines.count, 1)
        XCTAssertEqual(max(outline.widthMeters, outline.heightMeters), 0.32, accuracy: 0.005)
        XCTAssertEqual(min(outline.widthMeters, outline.heightMeters), 0.06, accuracy: 0.005)
        XCTAssertEqual(simd_distance(outline.center, center), 0, accuracy: 0.005)
    }

    /// One rectangle alone is measured as before; one that does not lie in line is not joined.
    func testARectangleAloneOrBesideAnotherIsNotJoined() throws {
        let camera = center + SIMD3<Float>(0, 1.2, 0.3)
        let alone = VentOutlineMeasurement.measureJoined(cornerSets: [registerCorners], tap: center, cameraPosition: camera)
        XCTAssertEqual(try XCTUnwrap(alone.first).widthMeters, 0.31, accuracy: 0.005)
        let beside = registerCorners.map { $0 + SIMD3<Float>(0, 0, 0.2) }
        let both = VentOutlineMeasurement.measureJoined(cornerSets: [registerCorners, beside], tap: center, cameraPosition: camera)
        XCTAssertEqual(both.count, 1)
        XCTAssertEqual(try XCTUnwrap(both.first).widthMeters, 0.31, accuracy: 0.005)
    }
}
