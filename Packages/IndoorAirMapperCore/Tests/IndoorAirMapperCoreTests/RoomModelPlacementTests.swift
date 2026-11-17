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
        placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0), geometry: nil)
        placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0), geometry: nil)
        placement.nudge(.down, cameraRight: SIMD3<Float>(1, 0, 0), geometry: nil)
        assertEqual(placement.position, SIMD3<Float>(0, 0.76, 0))
        XCTAssertTrue(placement.isNudged)
        XCTAssertEqual(RoomModelPlacement.nudgeStepMeters, 0.01)
    }

    func testHorizontalNudgesFollowTheScreenAxesFlattenedOntoTheFloor() {
        var placement = RoomModelPlacement(hit: hit(.surface(kind: .floor, id: UUID()), at: .zero))
        // A camera turned 90 degrees and tilted: its right vector points along world -Z, a little down.
        let right = simd_normalize(SIMD3<Float>(0, -0.2, -1))
        placement.nudge(.right, cameraRight: right, geometry: nil)
        assertEqual(placement.position, SIMD3<Float>(0, 0, -0.01))
        placement.nudge(.left, cameraRight: right, geometry: nil)
        placement.nudge(.away, cameraRight: right, geometry: nil)
        // Away from the camera: up x right, horizontal and at right angles to screen right.
        assertEqual(placement.position, SIMD3<Float>(-0.01, 0, 0))
        placement.nudge(.toward, cameraRight: right, geometry: nil)
        assertEqual(placement.position, .zero)
        XCTAssertFalse(placement.isNudged, "Back where the tap put it")
    }

    func testNudgeWithAnUnusableCameraVectorDoesNothingHorizontal() {
        var placement = RoomModelPlacement(hit: hit(.surface(kind: .floor, id: UUID()), at: .zero))
        placement.nudge(.right, cameraRight: SIMD3<Float>(0, 1, 0), geometry: nil)
        placement.nudge(.away, cameraRight: SIMD3<Float>(.nan, 0, 0), geometry: nil)
        assertEqual(placement.position, .zero)
    }

    func testTransformIsPlaneAlignedToTheSurfaceHit() throws {
        var placement = RoomModelPlacement(hit: hit(.ceiling, at: SIMD3<Float>(1, 3, 1), normal: SIMD3<Float>(0, -1, 0)))
        placement.nudge(.down, cameraRight: SIMD3<Float>(1, 0, 0), geometry: nil)
        let transform = try placement.transform()
        XCTAssertEqual(transform, try SpatialTransform.planeAligned(center: SIMD3<Float>(1, 2.99, 1), normal: SIMD3<Float>(0, -1, 0)))
    }

    // MARK: Words

    func testBannerNamesTheTableAndTheDerivedHeight() {
        let placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0.2, 0.75, 0.1)))
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "On the Table, 0.75 m above the floor")
    }

    func testBannerSaysNearAfterANudge() {
        var placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0.2, 0.75, 0.1)))
        for _ in 0..<5 { placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0), geometry: nil) }
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "Near the Table, 0.80 m above the floor")
    }

    func testBannerFollowsTheLocale() {
        let placement = RoomModelPlacement(hit: hit(.ceiling, at: SIMD3<Float>(0, 3, 0)))
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: Locale(identifier: "de_DE")), "On the ceiling, 3,00 m above the floor")
    }

    func testBannerWithoutAFloorToMeasureFrom() {
        let placement = RoomModelPlacement(hit: hit(.surface(kind: .wall, id: UUID()), at: SIMD3<Float>(0, 1, 0)))
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: nil, locale: english), "On the wall. Its height above the floor isn't known.")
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

    /// Task b106: inside a sentence with "the"; the parts of the room in lower case, furniture by its label's name.
    func testNamesInASentence() {
        let id = UUID()
        XCTAssertEqual(RoomModelPlacementText.sentenceName(of: .ceiling), "the ceiling")
        XCTAssertEqual(RoomModelPlacementText.sentenceName(of: .surface(kind: .wall, id: id)), "the wall")
        XCTAssertEqual(RoomModelPlacementText.sentenceName(of: .object(category: "table", id: id, face: .top)), "the Table")
        XCTAssertEqual(RoomModelPlacementText.sentenceName(of: .object(category: "storage", id: id, face: .side)), "the side of the Storage")
        XCTAssertEqual(RoomModelPlacementText.sentenceName(of: .object(category: "table", id: id, face: .bottom)), "the underside of the Table")
    }

    func testInstructionsInPlainWords() {
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .sampler), "Tap the spot where the sampler stands.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .hvac(.supply)), "Tap the center of the supply vent.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .hvac(.returnAir)), "Tap the center of the return vent.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .hvac(.unknown)), "Tap the center of the vent.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .referencePoint), "Tap a fixed landmark, such as the corner of a door.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .moveSampler), "Tap the new spot for the sampler.")
        XCTAssertEqual(RoomModelPlacementText.instruction(for: .moveHVAC), "Tap the new spot for the vent.")
        XCTAssertEqual(RoomModelPlacementText.missMessage, "That spot is outside the room model. Tap a surface instead.")
        // Task 45: the ceiling is a choice now, reached from any view.
        XCTAssertEqual(RoomModelPlacementText.ceilingHint, "For a vent on the ceiling, choose Ceiling and tap from any view.")
        for text in [RoomModelPlacementText.missMessage, RoomModelPlacementText.adjustHint, RoomModelPlacementText.ceilingHint] {
            XCTAssertFalse(text.contains("\u{2014}"), "No em dashes")
        }
    }
    // MARK: Samplers

    private let right = SIMD3<Float>(1, 0, 0)

    private func floorHit(at point: SIMD3<Float> = SIMD3<Float>(2, 0, 1)) -> RoomModelHit {
        hit(.surface(kind: .floor, id: UUID()), at: point)
    }

    func testASamplerDroppedOnTheFloorStandsOnItAndCannotGoLower() {
        var placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        assertEqual(placement.position, SIMD3<Float>(2, 0.067, 1))
        XCTAssertFalse(placement.canNudge(.down, geometry: demoGeometry))
        placement.nudge(.down, cameraRight: right, geometry: demoGeometry)
        assertEqual(placement.position, SIMD3<Float>(2, 0.067, 1))
        XCTAssertTrue(placement.canNudge(.up, geometry: demoGeometry))
    }

    func testTheLargeStepRaisesTenCentimeters() {
        var placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        placement.nudge(.up, stepMeters: RoomModelPlacement.largeNudgeStepMeters, cameraRight: right, geometry: demoGeometry)
        XCTAssertEqual(placement.position.y, 0.167, accuracy: 1e-5)
        XCTAssertEqual(RoomModelPlacement.largeNudgeStepMeters, 0.10)
    }

    /// The demo ceiling is at 3 m. The Apollo's top is 0.055 m above its intake.
    func testTheTopOfTheSamplerStaysUnderTheCeiling() {
        var placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        for _ in 0..<40 { placement.nudge(.up, stepMeters: 0.10, cameraRight: right, geometry: demoGeometry) }
        XCTAssertEqual(placement.position.y, 2.945, accuracy: 1e-4)
        XCTAssertFalse(placement.canNudge(.up, geometry: demoGeometry))
        XCTAssertTrue(placement.canNudge(.down, geometry: demoGeometry))
    }

    func testAPointOnTheCeilingCannotGoHigherAndOneOnTheFloorCannotGoLower() {
        let ceiling = RoomModelPlacement(hit: hit(.ceiling, at: SIMD3<Float>(0, 3, 0), normal: SIMD3<Float>(0, -1, 0)), geometry: demoGeometry)
        XCTAssertFalse(ceiling.canNudge(.up, geometry: demoGeometry))
        XCTAssertTrue(ceiling.canNudge(.down, geometry: demoGeometry))
        let floor = RoomModelPlacement(hit: floorHit(), geometry: demoGeometry)
        XCTAssertFalse(floor.canNudge(.down, geometry: demoGeometry))
        XCTAssertTrue(floor.canNudge(.left, geometry: demoGeometry), "Horizontal nudges have no limit")
    }

    func testChangingTheSamplerTypeKeepsTheLift() {
        var placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        placement.nudge(.up, stepMeters: 0.5, cameraRight: right, geometry: demoGeometry)
        placement.setKind(.sampler(type: nil), geometry: demoGeometry)
        XCTAssertEqual(placement.position.y, 0.5 + SamplerMount.body(forSamplerType: nil).intakeAboveBaseMeters, accuracy: 1e-4)
        // An AerosolSense cannot go on a stand (guidance version 5): it goes back down onto the floor.
        placement.setKind(.sampler(type: "AerosolSense"), geometry: demoGeometry)
        XCTAssertEqual(placement.position.y, 0.368, accuracy: 1e-4)
    }

    func testSamplerBannerShowsTheIntakeHeight() {
        var placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        placement.nudge(.up, stepMeters: 1.173, cameraRight: right, geometry: demoGeometry)
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "Intake 1.24 m above the floor")
    }

    func testSamplerBannerAlsoShowsTheHeightAboveATable() {
        var placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0.2, 0.75, 0.1)), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        placement.nudge(.up, stepMeters: 0.4225, cameraRight: right, geometry: demoGeometry)
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "Intake 1.24 m above the floor, 0.49 m above the Table")
    }

    /// The owner, 2026-11-06: "it still says that the sampler is being placed 0.07 m above the bed". An Apollo
    /// resting on a top has its intake 6.7 cm over it, which read as a gap: resting, it says what it sits on.
    func testSamplerBannerSaysOnTheTableWhenTheSamplerRestsOnIt() {
        let placement = RoomModelPlacement(hit: hit(.object(category: "table", id: tableID, face: .top), at: SIMD3<Float>(0.2, 0.75, 0.1)), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        XCTAssertEqual(RoomModelPlacementText.description(of: placement, geometry: demoGeometry, locale: english), "Intake 0.82 m above the floor, on the Table")
    }

    // MARK: setGhost entry point

    func testGhostAtAPointAboveTheFloorDropsAndRaises() throws {
        let placement = try XCTUnwrap(RoomModelPlacement(ghostAt: SIMD3<Float>(2, 1.2, 1), kind: .sampler(type: "Apollo"), geometry: demoGeometry))
        assertEqual(placement.position, SIMD3<Float>(2, 1.2, 1))
        guard case .surface(.floor, _) = placement.hit.target else { return XCTFail("dropped on \(placement.hit.target)") }
        XCTAssertEqual(placement.offset.y, 1.133, accuracy: 1e-4)
    }

    func testGhostAtAPointAboveTheTableStandsOnTheTable() throws {
        let placement = try XCTUnwrap(RoomModelPlacement(ghostAt: SIMD3<Float>(0, 1.5, 0), kind: .sampler(type: "Apollo"), geometry: demoGeometry))
        guard case .object("table", _, .top) = placement.hit.target else { return XCTFail("dropped on \(placement.hit.target)") }
        assertEqual(placement.position, SIMD3<Float>(0, 1.5, 0))
    }

    func testGhostAtAppliesTheSameLimits() throws {
        let tooLow = try XCTUnwrap(RoomModelPlacement(ghostAt: SIMD3<Float>(0, 0.76, 0), kind: .sampler(type: "Apollo"), geometry: demoGeometry))
        XCTAssertEqual(tooLow.position.y, 0.817, accuracy: 1e-4, "Not below the surface it stands on")
        let tooHigh = try XCTUnwrap(RoomModelPlacement(ghostAt: SIMD3<Float>(2, 2.99, 1), kind: .sampler(type: "Apollo"), geometry: demoGeometry))
        XCTAssertEqual(tooHigh.position.y, 2.945, accuracy: 1e-4, "The top stays under the ceiling")
        XCTAssertNil(RoomModelPlacement(ghostAt: SIMD3<Float>(20, 1, 0), kind: .sampler(type: "Apollo"), geometry: demoGeometry), "Nothing under it")
        XCTAssertNil(RoomModelPlacement(ghostAt: SIMD3<Float>(.nan, 1, 0), kind: .point, geometry: demoGeometry))
    }

    // MARK: Holding a nudge button

    func testHoldingSpeedsUpAfterAboutASecond() {
        XCTAssertEqual(NudgeHold.stepMeters(heldSeconds: 0), 0.01)
        XCTAssertEqual(NudgeHold.stepMeters(heldSeconds: 0.9), 0.01)
        XCTAssertEqual(NudgeHold.stepMeters(heldSeconds: 1.0), 0.05)
        XCTAssertEqual(NudgeHold.stepMeters(heldSeconds: 4), 0.05)
        XCTAssertEqual(NudgeHold.stepMeters(heldSeconds: 4, accelerates: false), 0.01, "Horizontal nudges do not speed up")
        // Floor to 1.5 m in a few seconds, not 150 taps.
        var height: Float = 0
        var held: Double = NudgeHold.initialDelaySeconds
        while height < 1.5 {
            height += NudgeHold.stepMeters(heldSeconds: held)
            held += NudgeHold.repeatIntervalSeconds
        }
        XCTAssertLessThan(held, 5)
    }
    // MARK: Facing

    private func facing(of transform: SpatialTransform) -> SIMD3<Float> {
        let z = transform.simdMatrix.columns.2
        return SIMD3<Float>(z.x, z.y, z.z)
    }

    private func up(of transform: SpatialTransform) -> SIMD3<Float> {
        let y = transform.simdMatrix.columns.1
        return SIMD3<Float>(y.x, y.y, y.z)
    }

    /// The owner's demo: the AerosolSense must stand on the table, never sink into it.
    func testAnAerosolSenseOnTheDemoTableStandsWithItsBaseAtTheTableHeight() throws {
        let table = try XCTUnwrap(demoGeometry.objects.first { $0.category == "table" })
        let tableTop = table.transform.position.y + table.dimensions.y / 2
        let placement = RoomModelPlacement(hit: hit(.object(category: "table", id: table.id, face: .top), at: SIMD3<Float>(0.2, tableTop, 0.1)), kind: .sampler(type: "AerosolSense"), geometry: demoGeometry)
        let base = placement.position.y - SamplerMount.body(forSamplerType: "AerosolSense").intakeAboveBaseMeters
        XCTAssertEqual(base, tableTop, accuracy: 1e-5)
        XCTAssertEqual(placement.position.y, tableTop + 0.368, accuracy: 1e-5)
        let stored = try placement.transform()
        XCTAssertEqual(stored.position.y, placement.position.y, accuracy: 1e-6)
        assertEqual(up(of: stored), SIMD3<Float>(0, 1, 0))
    }

    func testAStandingSamplerStartsFacingTheMiddleOfTheRoom() throws {
        // Demo room middle is (0, 1.5, 0); the sampler stands at (2, 0, 1) on the floor.
        let placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        let expected = simd_normalize(SIMD3<Float>(-2, 0, -1))
        assertEqual(facing(of: try placement.transform()), expected)
        assertEqual(up(of: try placement.transform()), SIMD3<Float>(0, 1, 0))
    }

    func testASamplerOnAWallFacesAwayFromTheWall() throws {
        let wall = hit(.surface(kind: .wall, id: UUID()), at: SIMD3<Float>(4, 1.5, 0), normal: SIMD3<Float>(-1, 0, 0))
        let placement = RoomModelPlacement(hit: wall, kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        assertEqual(facing(of: try placement.transform()), SIMD3<Float>(-1, 0, 0))
        assertEqual(up(of: try placement.transform()), SIMD3<Float>(0, 1, 0))
    }

    func testTurningIsFifteenDegreesAboutTheVerticalAndKeepsItUpright() throws {
        let wall = hit(.surface(kind: .wall, id: UUID()), at: SIMD3<Float>(4, 1.5, 0), normal: SIMD3<Float>(-1, 0, 0))
        var placement = RoomModelPlacement(hit: wall, kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        let before = try placement.transform()
        XCTAssertEqual(RoomModelPlacement.turnStepRadians, .pi / 12, accuracy: 1e-6)
        placement.turn(.left)
        let after = try placement.transform()
        // Left is counterclockwise seen from above.
        let expected = simd_quatf(angle: .pi / 12, axis: SIMD3<Float>(0, 1, 0)).act(SIMD3<Float>(-1, 0, 0))
        assertEqual(facing(of: after), expected)
        assertEqual(up(of: after), SIMD3<Float>(0, 1, 0))
        XCTAssertEqual(after.position, before.position)
        placement.turn(.right)
        assertEqual(facing(of: try placement.transform()), SIMD3<Float>(-1, 0, 0))
    }

    func testKeepsTheFacingOfAMovedSampler() throws {
        var placement = RoomModelPlacement(hit: floorHit(), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        placement.setFacing(SIMD3<Float>(0, 0, 1))
        assertEqual(facing(of: try placement.transform()), SIMD3<Float>(0, 0, 1))
        placement.setFacing(SIMD3<Float>(0, 1, 0))
        // A vertical direction has no facing and is ignored.
        assertEqual(facing(of: try placement.transform()), SIMD3<Float>(0, 0, 1))
    }

    func testFacingInPlainWords() {
        // The demo window is in the east wall (+X); the door in the south wall (-Z).
        var placement = RoomModelPlacement(hit: floorHit(at: .zero), kind: .sampler(type: "Apollo"), geometry: demoGeometry)
        placement.setFacing(SIMD3<Float>(1, 0, 0))
        XCTAssertEqual(RoomModelPlacementText.facing(of: placement, geometry: demoGeometry), "Facing the window wall")
        placement.setFacing(SIMD3<Float>(0, 0, -1))
        XCTAssertEqual(RoomModelPlacementText.facing(of: placement, geometry: demoGeometry), "Facing the door wall")
        placement.setFacing(SIMD3<Float>(-1, 0, 0))
        XCTAssertNil(RoomModelPlacementText.facing(of: placement, geometry: demoGeometry), "A plain wall has no easy name")
        placement.setFacing(simd_normalize(SIMD3<Float>(1, 0, -1)))
        XCTAssertNil(RoomModelPlacementText.facing(of: placement, geometry: demoGeometry), "Not facing any wall squarely")
        XCTAssertNil(RoomModelPlacementText.facing(of: RoomModelPlacement(hit: floorHit()), geometry: demoGeometry), "Only samplers face somewhere")
    }

    func testPointsKeepThePlaneAlignedPose() throws {
        let ceiling = RoomModelPlacement(hit: hit(.ceiling, at: SIMD3<Float>(1, 3, 1), normal: SIMD3<Float>(0, -1, 0)), geometry: demoGeometry)
        XCTAssertEqual(try ceiling.transform(), try SpatialTransform.planeAligned(center: SIMD3<Float>(1, 3, 1), normal: SIMD3<Float>(0, -1, 0)))
    }
}
