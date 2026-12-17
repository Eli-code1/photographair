import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 103 (the owner, build 97: "one of the supply vents is not clearly displayed/visible within the model"; their
/// rule: a kept vent is always clearly visible in Review in 3D). A made-up room of the same shape as theirs: walls turned
/// a few degrees off the world's axes, an outline with a gap, the floor below the scan's start, and a supply register
/// the scan saved flat on the floor at the foot of a wall, its middle a few millimeters behind the wall. Review in 3D
/// draws walls and floor 2 cm thick around their planes and the plate 3 cm thick, so every check below is on the
/// drawn boxes.
final class VentPlateDrawingTests: XCTestCase {
    private let turn = simd_quatf(angle: 8 * .pi / 180, axis: SIMD3(0, 1, 0))
    private let floorY: Float = -1.2
    private let wallHeight: Float = 2.4
    private let date = Date(timeIntervalSince1970: 0)
    private var half: Float { VentPlateDrawingConstants.surfaceThicknessMeters / 2 }

    /// Room coordinates (x, z) before the turn: 4 m by 3 m around the origin, the east wall at x = 2. The north
    /// wall stops 0.4 m short of the west wall, so the outline does not close (as in the owner's scan).
    private func room() throws -> RoomGeometry {
        let feet: [(SIMD2<Float>, SIMD2<Float>)] = [
            (SIMD2(-2, -1.5), SIMD2(2, -1.5)),   // south
            (SIMD2(2, -1.5), SIMD2(2, 1.5)),     // east
            (SIMD2(2, 1.5), SIMD2(-1.6, 1.5)),   // north, short of the corner
            (SIMD2(-2, 1.5), SIMD2(-2, -1.5)),   // west
        ]
        var surfaces = try feet.map { try wall(from: $0.0, to: $0.1) }
        let floorMatrix = simd_float4x4(turn * simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        var floor = floorMatrix
        floor.columns.3 = SIMD4(0, floorY, 0, 1)
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floor), dimensions: CodableVector3(x: 4.6, y: 3.6, z: 0), confidence: .high))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: date)
    }

    private func world(_ flat: SIMD2<Float>, y: Float) -> SIMD3<Float> {
        turn.act(SIMD3(flat.x, 0, flat.y)) + SIMD3(0, y, 0)
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>) throws -> RoomSurface {
        let start = world(a, y: 0), end = world(b, y: 0)
        let along = simd_normalize(end - start)
        let up = SIMD3<Float>(0, 1, 0)
        let normal = simd_cross(along, up)
        let center = (start + end) / 2 + SIMD3(0, floorY + wallHeight / 2, 0)
        let matrix = simd_float4x4(columns: (SIMD4(along, 0), SIMD4(up, 0), SIMD4(normal, 0), SIMD4(center, 1)))
        return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: simd_distance(start, end), y: wallHeight, z: 0), confidence: .high)
    }

    /// Into the room from the east wall.
    private var westward: SIMD3<Float> { turn.act(SIMD3(-1, 0, 0)) }
    private var northward: SIMD3<Float> { turn.act(SIMD3(0, 0, 1)) }
    private var eastWallPoint: SIMD3<Float> { world(SIMD2(2, 0), y: floorY) }

    private func vent(at position: SIMD3<Float>, normal: SIMD3<Float>, along: SIMD3<Float>, width: Double = 0.30, height: Double = 0.10) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform.planeAligned(center: position, normal: normal, widthDirection: along),
            widthMeters: width, heightMeters: height,
            surfaceNormal: CodableVector3(normal),
            detectionMethod: .visionAutomatic, userConfirmed: true,
            createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true)
        )
    }

    /// The owner's register's shape: on the floor, long side along the east wall, middle 6 mm behind it.
    private func wallFootRegister() throws -> HVACAnnotation {
        try vent(at: eastWallPoint - westward * 0.006 + northward * 0.3, normal: SIMD3(0, 1, 0), along: northward)
    }

    private func drawnCorners(_ vent: HVACAnnotation, in geometry: RoomGeometry) -> [SIMD3<Float>] {
        VentPlateDrawing.corners(VentPlateDrawing.transform(for: vent, geometry: geometry).simdMatrix, size: VentPlateDrawing.plateSize(of: vent))
    }

    // MARK: The owner's case

    func testTheRegisterAtTheFootOfAWallStaysWhereTheScanSavedIt() throws {
        let geometry = try room()
        let register = try wallFootRegister()
        // Nothing moves the saved place: within the move into the room's 1 cm, and the outline is open anyway.
        XCTAssertNil(VentIntoRoom.move(register, geometry: geometry).flatMap { $0.isMoved ? $0 : nil })
        XCTAssertEqual(VentSurfaceSnap.pose(for: register, geometry: geometry)?.surface, .floor)
        // The pose the export writes is the saved one, centered in the floor and behind the wall.
        let saved = VentSurfaceSnap.drawnTransform(for: register, geometry: geometry).position
        XCTAssertLessThan(simd_dot(saved - eastWallPoint, westward), 0, "its middle is behind the wall")
    }

    /// Before task 103 the drawn plate had its lower half inside the floor slab and more than half of it behind the
    /// wall, so only a thin blue line showed. Now every corner of it is in the room and above the floor.
    func testTheRegisterIsDrawnWhollyInTheRoomAndAboveTheFloor() throws {
        let geometry = try room()
        let register = try wallFootRegister()
        for corner in drawnCorners(register, in: geometry) {
            XCTAssertGreaterThanOrEqual(simd_dot(corner - eastWallPoint, westward), half, "in front of the drawn wall: \(corner)")
            XCTAssertGreaterThanOrEqual(corner.y - floorY, half, "above the drawn floor: \(corner)")
        }
        // It shows its whole recorded size, flat and facing up, moved no farther than it had to be.
        let drawn = VentPlateDrawing.transform(for: register, geometry: geometry)
        let face = drawn.simdMatrix.columns.2
        XCTAssertGreaterThan(face.y, 0.999, "still flat on the floor")
        XCTAssertLessThan(simd_distance(drawn.position, register.transform.position), 0.10)
        XCTAssertEqual(VentPlateDrawing.plateSize(of: register), SIMD3(0.30, 0.10, VentPlateDrawingConstants.plateDepthMeters))
    }

    func testTheSavedPlaceAndTheExportAreUnchanged() throws {
        let geometry = try room()
        let register = try wallFootRegister()
        let exported = VentSurfaceSnap.drawnTransform(for: register, geometry: geometry).simdMatrix
        for column in 0..<4 {
            XCTAssertLessThan(simd_distance(exported[column], register.transform.simdMatrix[column]), 1e-4, "the export writes the saved pose")
        }
        XCTAssertNil(VentSurfaceSnap.note(for: register, geometry: geometry))
    }

    // MARK: Every kind of kept vent shows

    func testAVentInTheMiddleOfTheFloorIsOnlyLiftedOutOfIt() throws {
        let geometry = try room()
        let middle = try vent(at: world(SIMD2(0.3, 0.2), y: floorY), normal: SIMD3(0, 1, 0), along: northward)
        let drawn = VentPlateDrawing.transform(for: middle, geometry: geometry).position
        let saved = middle.transform.position
        XCTAssertEqual(drawn.x, saved.x, accuracy: 1e-5)
        XCTAssertEqual(drawn.z, saved.z, accuracy: 1e-5)
        XCTAssertEqual(drawn.y - floorY, half + VentPlateDrawingConstants.gapMeters + VentPlateDrawingConstants.plateDepthMeters / 2, accuracy: 1e-4)
    }

    func testAWallVentIsDrawnInFrontOfItsWallAndNeverMovedAlongIt() throws {
        let geometry = try room()
        let grille = try vent(at: eastWallPoint + SIMD3(0, 1.6, 0) - northward * 0.4, normal: westward, along: northward, width: 0.6, height: 0.3)
        let drawn = VentPlateDrawing.transform(for: grille, geometry: geometry)
        for corner in drawnCorners(grille, in: geometry) {
            XCTAssertGreaterThanOrEqual(simd_dot(corner - eastWallPoint, westward), half - 1e-5, "in front of its wall")
        }
        let offset = drawn.position - grille.transform.position
        XCTAssertLessThan(abs(simd_dot(offset, northward)), 1e-4, "not moved along the wall")
        XCTAssertLessThan(abs(offset.y), 1e-4, "not moved up or down")
    }

    func testABaseboardGrilleDippingIntoTheFloorIsDrawnAboveIt() throws {
        let geometry = try room()
        let baseboard = try vent(at: eastWallPoint + SIMD3(0, 0.03, 0), normal: westward, along: northward, width: 0.3, height: 0.12)
        for corner in drawnCorners(baseboard, in: geometry) {
            XCTAssertGreaterThanOrEqual(corner.y - floorY, half - 1e-5, "above the drawn floor: \(corner)")
            XCTAssertGreaterThanOrEqual(simd_dot(corner - eastWallPoint, westward), half - 1e-5, "in front of its wall")
        }
    }

    func testAWallVentRunningIntoACornerIsSlidOutOfTheOtherWall() throws {
        let geometry = try room()
        let southWallPoint = world(SIMD2(0, -1.5), y: floorY)
        // On the east wall, its south end 5 cm into the south wall.
        let corner = try vent(at: eastWallPoint + SIMD3(0, 1.2, 0) - northward * (1.5 - 0.25), normal: westward, along: northward, width: 0.6, height: 0.3)
        for point in drawnCorners(corner, in: geometry) {
            XCTAssertGreaterThanOrEqual(simd_dot(point - southWallPoint, northward), half - 1e-5, "clear of the south wall: \(point)")
        }
    }

    func testAVentOffEverySurfaceAndARoomWithoutAModelAreDrawnWhereSaved() throws {
        let geometry = try room()
        let hanging = try vent(at: world(SIMD2(0, 0), y: floorY + 1.4), normal: SIMD3(0, 1, 0), along: northward)
        XCTAssertEqual(VentPlateDrawing.transform(for: hanging, geometry: geometry), hanging.transform)
        let register = try wallFootRegister()
        XCTAssertEqual(VentPlateDrawing.transform(for: register, geometry: nil), register.transform)
    }

    /// The demo classroom's vents all show too: its ceiling diffusers and its return on the east wall.
    func testEveryDemoVentIsDrawnInFrontOfItsSurface() throws {
        let demo = DemoClassroom.make(now: date)
        let geometry = demo.geometry
        let floor = try XCTUnwrap(geometry.floorY)
        for vent in demo.annotations.hvac {
            let drawn = VentPlateDrawing.corners(VentPlateDrawing.transform(for: vent, geometry: geometry).simdMatrix, size: VentPlateDrawing.plateSize(of: vent))
            for corner in drawn {
                XCTAssertGreaterThan(corner.y, floor + half - 1e-5, "\(vent.type)")
                XCTAssertLessThan(corner.x, 4 - half + 1e-5, "\(vent.type) in front of the east wall")
            }
        }
    }

    // MARK: One look at the room for every vent (review of task 103, should-fix 1)

    /// A scene builds the room's vent model once and draws every vent from it: each plate and its label land exactly
    /// where drawing that vent alone puts them.
    func testOneLookAtTheRoomDrawsEveryVentAsDrawingItAloneDoes() throws {
        let geometry = try room()
        let shared = VentPlateDrawing.Room(geometry: geometry)
        let tilt = simd_quatf(angle: 30 * .pi / 180, axis: northward)
        let vents = [
            try wallFootRegister(),
            try vent(at: world(SIMD2(0.3, 0.2), y: floorY), normal: SIMD3(0, 1, 0), along: northward),
            try vent(at: eastWallPoint + SIMD3(0, 1.6, 0) - northward * 0.4, normal: westward, along: northward, width: 0.6, height: 0.3),
            try vent(at: eastWallPoint + SIMD3(0, 0.03, 0), normal: westward, along: northward, width: 0.3, height: 0.12),
            try vent(at: eastWallPoint + SIMD3(0, 1.2, 0) - northward * (1.5 - 0.25), normal: westward, along: northward, width: 0.6, height: 0.3),
            try vent(at: world(SIMD2(0, 0), y: floorY + 1.4), normal: SIMD3(0, 1, 0), along: northward),
            try vent(at: eastWallPoint + SIMD3(0, 1.4, 0), normal: tilt.act(westward), along: northward, width: 0.4, height: 0.2),
        ]
        for vent in vents {
            let drawn = VentPlateDrawing.drawn(for: vent, in: shared)
            XCTAssertEqual(drawn.transform, VentPlateDrawing.transform(for: vent, geometry: geometry))
            XCTAssertEqual(drawn.labelAnchor, VentPlateDrawing.labelAnchor(for: vent, geometry: geometry))
        }
        let demo = DemoClassroom.make(now: date)
        let demoRoom = VentPlateDrawing.Room(geometry: demo.geometry)
        for vent in demo.annotations.hvac {
            XCTAssertEqual(VentPlateDrawing.drawn(for: vent, in: demoRoom).transform, VentPlateDrawing.transform(for: vent, geometry: demo.geometry))
        }
        // Without a room model every plate is drawn where it was saved, as before.
        let register = try wallFootRegister()
        XCTAssertEqual(VentPlateDrawing.drawn(for: register, in: VentPlateDrawing.Room(geometry: nil)).transform, register.transform)
    }

    // MARK: A slanted face at a wall's foot (task 103 review, should-fix 4)

    /// A face slanting out of the east wall at its foot (task b115), `degrees` up from level, its lower edge on the
    /// floor and its upper edge just in front of the wall, as the scan measures such a grille.
    private func slantedWallFootVent(degrees: Float) throws -> HVACAnnotation {
        let angle = degrees * .pi / 180
        let up = SIMD3<Float>(0, 1, 0)
        let facing = westward * cos(angle) + up * sin(angle)
        let halfHeight: Float = 0.05
        // Up the face leads back toward the wall, so the middle is out in the room by half the face's slope.
        let center = eastWallPoint + westward * (halfHeight * sin(angle) + 0.005) + up * (halfHeight * cos(angle) + 0.0002) + northward * 0.3
        var slanted = try vent(at: center, normal: facing, along: northward, width: 0.30, height: 0.10)
        slanted.plateTiltDegrees = Int(degrees)
        return slanted
    }

    /// Before the fix the floor slid such a plate up its own slope, which is also into the wall, and the wall slid it
    /// back down into the floor: it stopped with its back sunk in the wall. Now it is lifted straight up out of the
    /// floor first, which never moves it toward the wall.
    func testASlantedVentAtAWallsFootIsDrawnAboveTheFloorAndInFrontOfTheWall() throws {
        let geometry = try room()
        for degrees: Float in [30, 45, 60] {
            let slanted = try slantedWallFootVent(degrees: degrees)
            let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: slanted, geometry: geometry), "\(degrees)")
            XCTAssertEqual(pose.surface, .wall, "laid on the wall's foot at \(degrees)")
            XCTAssertEqual(pose.tiltDegrees, Int(degrees))
            for corner in drawnCorners(slanted, in: geometry) {
                XCTAssertGreaterThanOrEqual(corner.y - floorY, half - 1e-5, "above the drawn floor at \(degrees): \(corner)")
                XCTAssertGreaterThanOrEqual(simd_dot(corner - eastWallPoint, westward), half - 1e-5, "in front of the drawn wall at \(degrees): \(corner)")
            }
            // Still drawn with its slant, and not moved along the wall.
            let drawn = VentPlateDrawing.transform(for: slanted, geometry: geometry)
            let face = simd_normalize(SIMD3<Float>(drawn.simdMatrix.columns.2.x, drawn.simdMatrix.columns.2.y, drawn.simdMatrix.columns.2.z))
            XCTAssertGreaterThan(simd_dot(face, pose.plateNormal), 0.9999, "keeps its slant at \(degrees)")
            XCTAssertLessThan(abs(simd_dot(drawn.position - pose.transform.position, northward)), 1e-4)
            XCTAssertLessThan(simd_distance(drawn.position, pose.transform.position), 0.06, "moved no farther than it had to be")
        }
    }

    // MARK: The label stands on its own drawn plate (task 103)

    /// The register at the foot of the wall: its label stands over the drawn plate's middle (in the room, not behind
    /// the wall where it was saved) and on its upper face.
    func testTheFloorRegistersLabelStandsOnItsDrawnPlate() throws {
        let geometry = try room()
        let register = try wallFootRegister()
        let drawn = VentPlateDrawing.transform(for: register, geometry: geometry).position
        let anchor = VentPlateDrawing.labelAnchor(for: register, geometry: geometry)
        XCTAssertEqual(anchor.x, drawn.x, accuracy: 1e-5)
        XCTAssertEqual(anchor.z, drawn.z, accuracy: 1e-5)
        XCTAssertEqual(anchor.y - drawn.y, VentPlateDrawingConstants.plateDepthMeters / 2, accuracy: 1e-4, "its upper face")
        XCTAssertGreaterThanOrEqual(simd_dot(anchor - eastWallPoint, westward), half, "in the room, in front of the wall")
        XCTAssertLessThan(anchor.y - floorY, 0.06, "just above the floor, not up the wall")
    }

    func testAWallVentsLabelStandsOnItsTopEdge() throws {
        let geometry = try room()
        let grille = try vent(at: eastWallPoint + SIMD3(0, 1.6, 0) - northward * 0.4, normal: westward, along: northward, width: 0.6, height: 0.3)
        let drawn = VentPlateDrawing.transform(for: grille, geometry: geometry).position
        let anchor = VentPlateDrawing.labelAnchor(for: grille, geometry: geometry)
        XCTAssertEqual(anchor.y - drawn.y, 0.15, accuracy: 1e-4, "half its height above its middle")
        XCTAssertLessThan(simd_distance(SIMD2(anchor.x, anchor.z), SIMD2(drawn.x, drawn.z)), 1e-5)
    }

    func testATiltedVentsLabelStandsOnItsHighestCorner() throws {
        let geometry = try room()
        let tilt = simd_quatf(angle: 30 * .pi / 180, axis: northward)
        let leaning = try vent(at: eastWallPoint + SIMD3(0, 1.4, 0), normal: tilt.act(westward), along: northward, width: 0.4, height: 0.2)
        let matrix = VentPlateDrawing.transform(for: leaning, geometry: geometry).simdMatrix
        let highest = VentPlateDrawing.corners(matrix, size: VentPlateDrawing.plateSize(of: leaning)).map(\.y).max()
        XCTAssertEqual(VentPlateDrawing.labelAnchor(for: leaning, geometry: geometry).y, try XCTUnwrap(highest), accuracy: 1e-5)
    }

    /// The label's bottom stays just above the anchor at any zoom: its middle is a fixed amount above it in the label
    /// group's own units, and the group is scaled so its 9 cm text line is 15 points high on screen, so the gap is the
    /// same number of points in every view.
    func testTheLabelSitsJustAboveTheAnchorAtAnyZoom() {
        let labelHalfHeight: Float = 0.072   // a 9 cm text line plus its padding, halved
        let bottom = VentPlateDrawing.labelMiddleAboveAnchor - labelHalfHeight
        XCTAssertGreaterThan(bottom, 0, "never over its own plate")
        let gapPoints = bottom / ReviewMarkerScale.designTextHeightMeters * ReviewMarkerScale.targetTextHeightPoints
        XCTAssertLessThan(gapPoints, 8, "a few points on screen")
        XCTAssertLessThan(VentPlateDrawing.labelMiddleAboveAnchor, 0.22, "lower than before task 103")
    }
}
