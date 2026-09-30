import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 45, point 3: a finger that goes down on the ghost drags it over the chosen surface. The
/// ghost follows the ray of the finger, not the distance the finger moved on the screen.
final class PlacementDragTests: XCTestCase {
    private let room = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry
    private let aspect: Float = 1.4
    private let fov: Float = 50 * .pi / 180

    func testAFingerOnTheGhostOrWithin44PointsGrabsIt() {
        XCTAssertEqual(PlacementDrag.grabRadiusPoints, 44)
        let ghost = SIMD2<Float>(300, 400)
        XCTAssertNotNil(PlacementDrag.grab(touch: SIMD2(300, 400), ghostOnScreen: ghost, surfaceOnScreen: ghost, surface: .floor))
        XCTAssertNotNil(PlacementDrag.grab(touch: SIMD2(330, 430), ghostOnScreen: ghost, surfaceOnScreen: ghost, surface: .floor), "42 points away")
        XCTAssertNil(PlacementDrag.grab(touch: SIMD2(350, 400), ghostOnScreen: ghost, surfaceOnScreen: ghost, surface: .floor), "50 points away: the view orbits")
        XCTAssertNil(PlacementDrag.grab(touch: SIMD2(300, 400), ghostOnScreen: nil, surfaceOnScreen: nil, surface: .floor), "no ghost on screen")
    }

    /// A sampler's ghost runs from the surface up to its intake: a finger anywhere along it grabs it.
    func testATallGhostIsGrabbedAnywhereFromItsBaseToItsTop() {
        let top = SIMD2<Float>(300, 300), base = SIMD2<Float>(300, 480)
        XCTAssertNotNil(PlacementDrag.grab(touch: SIMD2(320, 390), ghostOnScreen: top, surfaceOnScreen: base, surface: .floor))
        XCTAssertNil(PlacementDrag.grab(touch: SIMD2(360, 390), ghostOnScreen: top, surfaceOnScreen: base, surface: .floor))
    }

    /// What was grabbed stays under the finger: grabbed 20 points left of its base and 80 above
    /// it, the base stays that far from the finger.
    func testTheGhostKeepsItsPlaceUnderTheFinger() throws {
        let grab = try XCTUnwrap(PlacementDrag.grab(touch: SIMD2(280, 400), ghostOnScreen: SIMD2(300, 400), surfaceOnScreen: SIMD2(300, 480), surface: .floor))
        XCTAssertEqual(grab.aimPoint(finger: SIMD2(500, 250)), SIMD2(520, 330))
    }

    func testTheDragStaysOnTheSurfaceTheGhostStandsOnWithoutAChoice() {
        XCTAssertEqual(PlacementDrag.surface(chosen: .ceiling, ghostOn: .surface(kind: .floor, id: UUID())), .ceiling)
        XCTAssertEqual(PlacementDrag.surface(chosen: nil, ghostOn: .object(category: "table", id: UUID(), face: .top)), .tableOrShelf)
        XCTAssertNil(PlacementDrag.surface(chosen: nil, ghostOn: .object(category: "table", id: UUID(), face: .side)))
    }

    /// A camera looking into the room at a slant: equal steps of the finger on the screen move the
    /// ghost by growing steps on the floor, the farther it goes. It follows the ray.
    func testTheGhostFollowsTheRayOfTheFingerNotTheScreenDistance() throws {
        let camera = OrbitCamera(target: SIMD3(0, 0, 0), distance: 7, azimuthRadians: 0, elevationRadians: 25 * .pi / 180)
        var positions: [SIMD3<Float>] = []
        for y in [Float(-0.3), -0.1, 0.1] {
            let ray = ReviewCameraFraming.ray(throughNormalized: SIMD2(0.2, y), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov)
            guard case .hit(let hit) = PlacementDrag.target(ray: ray, surface: .floor, geometry: room, isPlanView: false, wallHeight: nil) else { return XCTFail("no hit") }
            // Exactly where the finger's ray meets the floor.
            let t = -ray.origin.y / ray.direction.y
            let expected = ray.origin + ray.direction * t
            XCTAssertEqual(simd_distance(hit.position, SIMD3(expected.x, 0, expected.z)), 0, accuracy: 1e-3)
            positions.append(hit.position)
        }
        let near = simd_distance(positions[0], positions[1])
        let far = simd_distance(positions[1], positions[2])
        XCTAssertGreaterThan(far, near * 1.2, "the same screen step moves the ghost further where the floor is further away")
    }

    func testADragOffTheSurfaceKeepsTheGhostWhereItWas() {
        let camera = OrbitCamera(target: SIMD3(0, 1.5, 0), distance: 12, azimuthRadians: 0, elevationRadians: 89 * .pi / 180)
        let ray = ReviewCameraFraming.ray(throughNormalized: SIMD2(0.98, 0.98), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic)
        XCTAssertEqual(PlacementDrag.target(ray: ray, surface: .tableOrShelf, geometry: room, isPlanView: true, wallHeight: nil), .miss(.noTopThere))
    }

    func testTheHintNamesDragging() {
        XCTAssertEqual(RoomModelPlacementText.adjustHint, "Drag it, tap somewhere else, or use Nudge for small steps.")
    }
}
