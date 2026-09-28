import XCTest
import simd
@testable import IndoorAirMapperCore

/// The ghost marker in the 3D review: where a tap on the room model put it, how the nudge controls
/// move it, and the plain words the banner shows.
final class RoomModelPlacementTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private let tableID = UUID()

    private func hit(_ target: RoomModelHitTarget, at position: SIMD3<Float>, normal: SIMD3<Float> = SIMD3<Float>(0, 1, 0)) -> RoomModelHit {
        RoomModelHit(position: position, normal: normal, target: target, distance: 3)
    }

    private var demoGeometry: RoomGeometry { DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry }

    private func assertEqual(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: 1e-5, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: 1e-5, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: 1e-5, file: file, line: line)
    }

    // MARK: Nudging

    func testNudgeUpAndDownMoveOneCentimeter() {
        var placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0, 0.75, 0)))
        XCTAssertFalse(placement.isNudged)
        placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0))
        placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0))
        placement.nudge(.down, cameraRight: SIMD3<Float>(1, 0, 0))
        assertEqual(placement.position, SIMD3<Float>(0, 0.76, 0))
        XCTAssertTrue(placement.isNudged)
        XCTAssertEqual(RoomModelPlacement.nudgeStepMeters, 0.01)
    }

    func testHorizontalNudgesFollowTheScreenAxesFlattenedOntoTheFloor() {
        var placement = RoomModelPlacement(hit: hit(.surface(kind: .floor, id: UUID()), at: .zero))
        // A camera turned 90 degrees and tilted: its right vector points along world -Z, a little down.
        let right = simd_normalize(SIMD3<Float>(0, -0.2, -1))
        placement.nudge(.right, cameraRight: right)
        assertEqual(placement.position, SIMD3<Float>(0, 0, -0.01))
        placement.nudge(.left, cameraRight: right)
        placement.nudge(.away, cameraRight: right)
        // Away from the camera: up x right, horizontal and at right angles to screen right.
        assertEqual(placement.position, SIMD3<Float>(-0.01, 0, 0))
        placement.nudge(.toward, cameraRight: right)
        assertEqual(placement.position, .zero)
        XCTAssertFalse(placement.isNudged, "Back where the tap put it")
    }

    func testNudgeWithAnUnusableCameraVectorDoesNothingHorizontal() {
        var placement = RoomModelPlacement(hit: hit(.surface(kind: .floor, id: UUID()), at: .zero))
        placement.nudge(.right, cameraRight: SIMD3<Float>(0, 1, 0))
        placement.nudge(.away, cameraRight: SIMD3<Float>(.nan, 0, 0))
        assertEqual(placement.position, .zero)
    }

    func testTransformIsPlaneAlignedToTheSurfaceHit() throws {
        var placement = RoomModelPlacement(hit: hit(.ceiling, at: SIMD3<Float>(1, 3, 1), normal: SIMD3<Float>(0, -1, 0)))
        placement.nudge(.down, cameraRight: SIMD3<Float>(1, 0, 0))
        let transform = try placement.transform()
        XCTAssertEqual(transform, try SpatialTransform.planeAligned(center: SIMD3<Float>(1, 2.99, 1), normal: SIMD3<Float>(0, -1, 0)))
    }

    // MARK: Words

    func testBannerNamesTheTableAndTheDerivedHeight() {
        let placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0.2, 0.75, 0.1)))
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "On Table, 0.75 m above the floor")
    }

    func testBannerSaysNearAfterANudge() {
        var placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0.2, 0.75, 0.1)))
        for _ in 0..<5 { placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0)) }
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "Near Table, 0.80 m above the floor")
    }

    func testBannerFollowsTheLocale() {
        let placement = RoomModelPlacement(hit: hit(.ceiling, at: SIMD3<Float>(0, 3, 0)))
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: Locale(identifier: "de_DE")), "On Ceiling, 3,00 m above the floor")
    }

    func testBannerWithoutAFloorToMeasureFrom() {
        let placement = RoomModelPlacement(hit: hit(.surface(kind: .wall, id: UUID()), at: SIMD3<Float>(0, 1, 0)))
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: nil, locale: english), "On Wall. Height above the floor not available.")
    }

    func testNamesForEverySurfaceAndObjectFace() {
        let id = UUID()
        XCTAssertEqual(RoomModelPlacementText.name(of: .surface(kind: .floor, id: id)), "Floor")
        XCTAssertEqual(RoomModelPlacementText.name(of: .surface(kind: .wall, id: id)), "Wall")
        XCTAssertEqual(RoomModelPlacementText.name(of: .surface(kind: .door, id: id)), "Door")
        XCTAssertEqual(RoomModelPlacementText.name(of: .surface(kind: .window, id: id)), "Window")
        XCTAssertEqual(RoomModelPlacementText.name(of: .surface(kind: .opening, id: id)), "Opening")
        XCTAssertEqual(RoomModelPlacementText.name(of: .ceiling), "Ceiling")
        XCTAssertEqual(RoomModelPlacementText.name(of: .object(category: "storage", id: id, face: .top)), "Storage")
        XCTAssertEqual(RoomModelPlacementText.name(of: .object(category: "storage", id: id, face: .side)), "Side of Storage")
        XCTAssertEqual(RoomModelPlacementText.name(of: .object(category: "table", id: id, face: .bottom)), "Underside of Table")
        XCTAssertEqual(RoomModelPlacementText.name(of: .object(category: "washerDryer", id: id, face: .top)), "Washer dryer")
        XCTAssertEqual(RoomModelPlacementText.name(of: .object(category: "", id: id, face: .top)), "Object")
    }

    func testInstructionsInPlainWords() {
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .sampler), "Tap the spot where the sampler stands.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .hvac(.supply)), "Tap the center of the supply vent.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .hvac(.returnAir)), "Tap the center of the return vent.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .hvac(.unknown)), "Tap the center of the HVAC feature.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .referencePoint), "Tap a fixed landmark, such as a door frame corner.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .moveSampler), "Tap the new spot for the sampler.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .moveHVAC), "Tap the new spot for the vent.")
        XCTAssertEqual(RoomModelPlacementText.missMessage, "That spot is outside the room model. Tap a surface.")
        for text in [RoomModelPlacementText.missMessage, RoomModelPlacementText.adjustHint, RoomModelPlacementText.ceilingHint] {
            XCTAssertFalse(text.contains("\u{2014}"), "No em dashes")
        }
    }
}
