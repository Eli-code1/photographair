import XCTest
import simd
@testable import IndoorAirMapperCore

/// Guidance version 4: which way a suggested sampler should face. Rooms are made up; the standard
/// room is 8 m (X) by 6 m (Z) by 3 m, centered on the origin. Yaw is the turn about world up from
/// +Z, so the front points along (sin yaw, 0, cos yaw).
final class PlacementFacingTests: XCTestCase {
    private let g = PlacementGuidance.generalGuidance
    private let degree: Float = .pi / 180

    private func facing(_ geometry: RoomGeometry, hvac: [HVACAnnotation] = [], at intake: SIMD3<Float>, kind: String? = "Apollo") throws -> PlacementFacingAdvice {
        let roomID = PlacementTestRooms.roomID
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: hvac)))
        return PlacementFacing.advise(intake: intake, supportingObjectID: nil, samplerKind: kind, room: room, guidance: g)
    }

    private func chair(at center: SIMD3<Float>, size: SIMD3<Float> = SIMD3(0.5, 0.9, 0.5)) throws -> RoomObject {
        try AirflowTestRooms.object("chair", center: center, size: size)
    }

    private func assertYaw(_ advice: PlacementFacingAdvice, _ expected: Float, file: StaticString = #filePath, line: UInt = #line) throws {
        let yaw = try XCTUnwrap(advice.yawRadians, advice.sentence, file: file, line: line)
        var difference = (yaw - expected).truncatingRemainder(dividingBy: 2 * .pi)
        if difference > .pi { difference -= 2 * .pi }
        if difference < -.pi { difference += 2 * .pi }
        XCTAssertEqual(difference, 0, accuracy: 1e-4, "yaw \(yaw / degree) degrees, expected \(expected / degree): \(advice.sentence)", file: file, line: line)
    }

    func testTheTableHasTheFacingNumbers() {
        // Version 6 (task 49) changed the ranking only; the facing numbers are as in version 4.
        XCTAssertEqual(g.version, 6)
        XCTAssertEqual(g.facingFrontClearanceMeters, 0.5)
        XCTAssertEqual(g.facingTurnStepDegrees, 15)
        XCTAssertEqual(g.facingSupplyReachMeters, 3.0)
        XCTAssertEqual(g.facingSupplyHalfAngleDegrees, 30)
        XCTAssertEqual(g.facingBackClearanceMeters, 0.3)
    }

    func testAnApolloFacesTheSeats() throws {
        let room = try AirflowTestRooms.standardRoom(objects: [try chair(at: SIMD3(3, 0.45, 0))])
        let advice = try facing(room, at: SIMD3(0, 1.2, 0))
        try assertYaw(advice, .pi / 2)
        XCTAssertEqual(advice.sentence, "Front toward the seats.")
        XCTAssertEqual(advice.rulesGivenUp, [])
    }

    func testWithoutSeatsItFacesTheMiddleOfTheFloorAndZeroIsAFacing() throws {
        let advice = try facing(try AirflowTestRooms.standardRoom(), at: SIMD3(0, 1.2, -2))
        try assertYaw(advice, 0)
        XCTAssertEqual(advice.sentence, "Front toward the middle of the room.")
    }

    func testFurnitureCloseInFrontTurnsItByTheSmallestFreeStep() throws {
        // Seats straight ahead (+Z), a closed cabinet 0.3 m in front of the intake.
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 1, 0.5), size: SIMD3(1.0, 2.0, 0.4))
        let room = try AirflowTestRooms.standardRoom(objects: [try chair(at: SIMD3(0, 0.45, 2.5)), cabinet])
        let advice = try facing(room, at: SIMD3(0, 1.2, 0))
        try assertYaw(advice, 60 * degree)
        XCTAssertTrue(advice.sentence.hasPrefix("Front toward the seats, turned"), advice.sentence)
        XCTAssertTrue(advice.sentence.contains("in front of it"), advice.sentence)
    }

    func testAWallCloseBehindTurnsIt() throws {
        // 0.2 m from the wall at z = -3, the middle straight ahead: its back would be against the wall.
        let advice = try facing(try AirflowTestRooms.standardRoom(), at: SIMD3(0, 1.2, -2.8))
        try assertYaw(advice, 60 * degree)
        XCTAssertTrue(advice.sentence.contains("back"), advice.sentence)
    }

    func testAWallCloseInFrontTurnsIt() throws {
        // The seats' middle is straight toward the wall at x = 4, which is 0.4 m in front of the intake.
        let room = try AirflowTestRooms.standardRoom(objects: [try chair(at: SIMD3(3.8, 0.45, 2.5), size: SIMD3(0.3, 0.9, 0.3)), try chair(at: SIMD3(3.8, 0.45, -2.5), size: SIMD3(0.3, 0.9, 0.3))])
        let advice = try facing(room, at: SIMD3(3.6, 1.2, 0))
        // 15 and 30 degrees off still reach the wall within 0.5 m; 45 degrees is the smallest free turn.
        try assertYaw(advice, 135 * degree)
        XCTAssertTrue(advice.sentence.contains("in front of it"), advice.sentence)
    }

    func testASupplyInLineTurnsItAwayAndSaysSo() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.9, 1.5))
        let room = try AirflowTestRooms.standardRoom(objects: [try chair(at: SIMD3(0, 0.45, 2.5))])
        let advice = try facing(room, hvac: [supply], at: SIMD3(0, 1.2, 0))
        try assertYaw(advice, 45 * degree)
        XCTAssertEqual(advice.sentence, "Front toward the seats, turned away from Supply 1.")
    }

    func testWhenNoDirectionTowardThePeopleIsFreeThatRuleIsGivenUp() throws {
        // The seat is between the intake and the wall, 0.4 m behind it: straight toward it the wall
        // is too close, and every other direction toward it runs into a cabinet.
        let seat = try chair(at: SIMD3(0, 0.45, -2.85), size: SIMD3(0.2, 0.9, 0.2))
        // Cabinets on both sides, 0.1 m from the intake, from the wall to 1 m into the room: only
        // straight away from the seat is free.
        let left = try AirflowTestRooms.object("storage", center: SIMD3(0.3, 1, -2.0), size: SIMD3(0.4, 2, 2.0))
        let right = try AirflowTestRooms.object("storage", center: SIMD3(-0.3, 1, -2.0), size: SIMD3(0.4, 2, 2.0))
        let room = try AirflowTestRooms.standardRoom(objects: [seat, left, right])
        let advice = try facing(room, at: SIMD3(0, 1.2, -2.6))
        try assertYaw(advice, 0)
        XCTAssertEqual(advice.rulesGivenUp, [.towardPeople])
        XCTAssertTrue(advice.sentence.hasPrefix("Front toward the free side: every direction toward"), advice.sentence)
    }

    func testAnLShapedRoomFacesTheMiddleInsideTheWalls() throws {
        let room = try lShapedRoom()
        let geometry = try XCTUnwrap(PlacementGeometry(geometry: room, annotations: RoomAnnotations(roomID: PlacementTestRooms.roomID)))
        let middle = try XCTUnwrap(PlacementFacing.middleOfFloor(in: geometry))
        XCTAssertTrue(geometry.isInsideWalls(SIMD3(middle.x, 0.5, middle.y)), "\(middle)")
        let advice = try facing(room, at: SIMD3(5, 1.2, 1))
        let yaw = try XCTUnwrap(advice.yawRadians)
        let toMiddle = simd_normalize(SIMD2(middle.x - 5, middle.y - 1))
        XCTAssertGreaterThan(simd_dot(SIMD2(sin(yaw), cos(yaw)), toMiddle), cos(16 * degree), advice.sentence)
    }

    func testAnAerosolSenseFacesTheFreeFloorAndTheTextSaysDirectionDoesNotMatterForTheAir() throws {
        let advice = try facing(try AirflowTestRooms.standardRoom(), at: SIMD3(0, 1.2, -2), kind: "AerosolSense")
        try assertYaw(advice, 0)
        XCTAssertTrue(advice.sentence.contains("does not change what it samples"), advice.sentence)
    }

    func testOtherSamplersGetNoFacing() throws {
        let advice = try facing(try AirflowTestRooms.standardRoom(), at: SIMD3(0, 1.2, 0), kind: nil)
        XCTAssertNil(advice.yawRadians)
        XCTAssertEqual(advice.sentence, "No facing is suggested for this sampler type.")
    }

    func testSuggestionsCarryTheirFacingAndWhyHereHasIt() {
        let bundle = DemoClassroom.make(now: PlacementTestRooms.date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "Apollo", now: PlacementTestRooms.date)
        XCTAssertFalse(result.suggestions.isEmpty)
        for suggestion in result.suggestions {
            XCTAssertNotNil(suggestion.facingYawRadians)
            XCTAssertFalse(suggestion.facing?.measured.isEmpty ?? true)
            XCTAssertFalse(suggestion.facing?.sentence.isEmpty ?? true)
            for text in (suggestion.facing?.measured ?? []) + [suggestion.facing?.sentence ?? ""] {
                XCTAssertFalse(text.contains("%"), text)
                XCTAssertFalse(text.contains("\u{2014}"), text)
            }
        }
    }

    /// X 0...6 and Z 0...2, plus X 0...2 and Z 2...6: the middle of its outline lies in the notch.
    private func lShapedRoom() throws -> RoomGeometry {
        let h: Float = 2.7
        func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) throws -> RoomSurface {
            let middle = (a + b) / 2
            let edge = b - a
            // Local X along the wall; the yaw turns +X onto the edge direction.
            let yaw = atan2(-edge.y, edge.x)
            return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, h / 2, middle.y), width: simd_length(edge), height: h, yaw: yaw)
        }
        func floor(center: SIMD2<Float>, width: Float, length: Float) throws -> RoomSurface {
            var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
            matrix.columns.3 = SIMD4<Float>(center.x, 0, center.y, 1)
            return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: length, z: 0))
        }
        let outline: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 2), SIMD2(2, 2), SIMD2(2, 6), SIMD2(0, 6)]
        var surfaces = try outline.indices.map { try wall(outline[$0], outline[($0 + 1) % outline.count]) }
        surfaces.append(try floor(center: SIMD2(3, 1), width: 6, length: 2))
        surfaces.append(try floor(center: SIMD2(1, 4), width: 2, length: 4))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: AirflowTestRooms.date)
    }
}

final class PlacementFacingAboutTests: XCTestCase {
    func testAboutThisGuidanceSaysTheFacingRuleWithTheTablesNumbers() {
        var g = PlacementGuidance.generalGuidance
        XCTAssertEqual(g.facingAboutText, "Apollo: the front faces the seats, or the middle of the room, with 0.5 m free in front, more than 30 degrees off a supply within 3.0 m, and its back 0.3 m from a wall. AerosolSense: the side you work at faces the open floor.")
        g.facingFrontClearanceMeters = 0.7
        XCTAssertTrue(g.facingAboutText.contains("0.7 m free"))
    }
}
