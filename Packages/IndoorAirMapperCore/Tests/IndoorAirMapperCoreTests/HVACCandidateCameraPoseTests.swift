import XCTest
import simd
@testable import IndoorAirMapperCore

/// "Show in Room" must show the candidate's face from inside the room (Task 18 fix round 1).
/// Tests use the demo classroom: 8 m (X) by 6 m (Z) by 3 m, floor at 0, centered on the origin.
final class HVACCandidateCameraPoseTests: XCTestCase {
    private let fov: Float = 50 * .pi / 180
    private let aspect: Float = 0.75
    private let degree: Float = .pi / 180
    private let room = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry

    private func candidate(center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.6, height: Float = 0.6) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)), widthMeters: width, heightMeters: height,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    private func pose(_ candidate: HVACCandidate, room: RoomGeometry? = nil) -> OrbitCamera {
        HVACCandidateCameraPose.camera(for: candidate, room: room ?? self.room, viewportAspect: aspect, verticalFOVRadians: fov)
    }

    /// Inside the walls' outline and at least 0.3 m from every wall, below the ceiling and above the floor.
    private func assertInsideRoom(_ camera: OrbitCamera, file: StaticString = #filePath, line: UInt = #line) {
        let position = camera.position
        XCTAssertLessThanOrEqual(abs(position.x), 4 - 0.3 + 1e-3, "x \(position.x)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(position.z), 3 - 0.3 + 1e-3, "z \(position.z)", file: file, line: line)
        XCTAssertGreaterThan(position.y, 0, file: file, line: line)
        XCTAssertLessThan(position.y, 3, file: file, line: line)
    }

    private func assertFaceInView(_ camera: OrbitCamera, _ candidate: HVACCandidate, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertGreaterThan(simd_dot(camera.position - candidate.center.simd, candidate.normal.simd), 0, "sees the face, not the back", file: file, line: line)
        let transform = try SpatialTransform.planeAligned(center: candidate.center.simd, normal: candidate.normal.simd)
        let w = candidate.widthMeters / 2, h = candidate.heightMeters / 2
        for local in [SIMD3<Float>(-w, -h, 0), SIMD3(w, -h, 0), SIMD3(w, h, 0), SIMD3(-w, h, 0)] {
            let world = transform.simdMatrix * SIMD4<Float>(local, 1)
            let projected = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(world.x, world.y, world.z), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov), file: file, line: line)
            XCTAssertLessThanOrEqual(abs(projected.x), 1, file: file, line: line)
            XCTAssertLessThanOrEqual(abs(projected.y), 1, file: file, line: line)
        }
    }

    /// Angle between the view direction and the candidate's normal, in degrees.
    private func offNormalDegrees(_ camera: OrbitCamera, _ candidate: HVACCandidate) -> Float {
        let toCamera = simd_normalize(camera.position - candidate.center.simd)
        return acos(min(1, simd_dot(toCamera, candidate.normal.simd))) / degree
    }

    func testCeilingCandidateIsSeenFromBelowLookingUp() throws {
        let vent = candidate(center: SIMD3(1, 2.98, 0.5), normal: SIMD3(0, -1, 0))
        let camera = pose(vent)
        let lookUp = -camera.elevationRadians / degree
        XCTAssertGreaterThanOrEqual(lookUp, 35)
        XCTAssertLessThanOrEqual(lookUp, 50)
        XCTAssertLessThan(camera.position.y, 2.98)
        XCTAssertGreaterThanOrEqual(camera.distance, HVACCandidateCameraPose.minimumContextDistanceMeters - 1e-3, "far enough to see a wall edge too")
        assertInsideRoom(camera)
        try assertFaceInView(camera, vent)
    }

    func testWallCandidateIsSeenFromInsideTwentyToThirtyFiveDegreesOffItsNormal() throws {
        let grille = candidate(center: SIMD3(3.99, 2.4, -1), normal: SIMD3(-1, 0, 0), width: 0.84, height: 0.25)
        let camera = pose(grille)
        let angle = offNormalDegrees(camera, grille)
        XCTAssertGreaterThanOrEqual(angle, 20)
        XCTAssertLessThanOrEqual(angle, 35)
        assertInsideRoom(camera)
        try assertFaceInView(camera, grille)
    }

    func testFloorCandidateIsSeenLookingDown() throws {
        let floorGrille = candidate(center: SIMD3(-1, 0.01, 1), normal: SIMD3(0, 1, 0))
        let camera = pose(floorGrille)
        XCTAssertGreaterThanOrEqual(camera.elevationRadians / degree, 35, "looking down")
        assertInsideRoom(camera)
        try assertFaceInView(camera, floorGrille)
    }

    func testCeilingCandidateInACornerKeepsTheCameraInside() throws {
        let vent = candidate(center: SIMD3(3.7, 2.98, 2.7), normal: SIMD3(0, -1, 0))
        let camera = pose(vent)
        assertInsideRoom(camera)
        try assertFaceInView(camera, vent)
        XCTAssertLessThanOrEqual(-camera.elevationRadians / degree, 50)
        XCTAssertGreaterThanOrEqual(-camera.elevationRadians / degree, 35)
    }

    /// A large wall candidate would need the camera far behind the opposite wall to fit; it is
    /// brought closer instead, and stays inside the room.
    func testLargeCandidateNearAWallBringsTheCameraCloserInsteadOfLeavingTheRoom() throws {
        let big = candidate(center: SIMD3(0, 1.5, -2.99), normal: SIMD3(0, 0, 1), width: 1.5, height: 1.4)
        let camera = pose(big)
        assertInsideRoom(camera)
        let angle = offNormalDegrees(camera, big)
        XCTAssertGreaterThanOrEqual(angle, 20)
        XCTAssertLessThanOrEqual(angle, 35)
    }

    /// The owner's rooms were turned about 77 degrees against the world axes: the outline follows the walls, not the axes.
    func testRotatedRoomUsesItsWallsNotTheWorldAxes() throws {
        var rotated = room
        let turn = SpatialTransform.identity.rotatedAboutWorldY(radians: 77 * degree).simdMatrix
        for index in rotated.surfaces.indices {
            rotated.surfaces[index].transform = try SpatialTransform(validating: turn * rotated.surfaces[index].transform.simdMatrix)
        }
        let rotatedCenter = turn * SIMD4<Float>(3.99, 2.4, -1, 1)
        let rotatedNormal = turn * SIMD4<Float>(-1, 0, 0, 0)
        let grille = candidate(center: SIMD3(rotatedCenter.x, rotatedCenter.y, rotatedCenter.z), normal: SIMD3(rotatedNormal.x, rotatedNormal.y, rotatedNormal.z))
        let camera = HVACCandidateCameraPose.camera(for: grille, room: rotated, viewportAspect: aspect, verticalFOVRadians: fov)
        let back = turn.inverse * SIMD4<Float>(camera.position, 1)
        XCTAssertLessThanOrEqual(abs(back.x), 3.7 + 1e-3)
        XCTAssertLessThanOrEqual(abs(back.z), 2.7 + 1e-3)
    }

    func testWithoutARoomModelThePoseStillShowsTheFace() throws {
        let vent = candidate(center: SIMD3(0, 2.9, 0), normal: SIMD3(0, -1, 0))
        let camera = HVACCandidateCameraPose.camera(for: vent, room: nil, viewportAspect: aspect, verticalFOVRadians: fov)
        try assertFaceInView(camera, vent)
        XCTAssertEqual(camera.elevationRangeRadians, OrbitCamera.fullElevationRangeRadians, "the person can keep looking up after moving the camera")
    }
}

// MARK: - Room context in view (fix round 3)

extension HVACCandidateCameraPoseTests {
    /// A wall edge (wall against ceiling, or wall against wall) must be in view with the candidate,
    /// so the picture shows where in the room it is; the candidate still fills a tenth of the height.
    private func assertRoomContextInView(_ camera: OrbitCamera, _ candidate: HVACCandidate, file: StaticString = #filePath, line: UInt = #line) {
        let edges = HVACCandidateCameraPose.wallEdges(of: room)
        XCTAssertFalse(edges.isEmpty, file: file, line: line)
        let visible = edges.contains { edge in
            (0...8).contains { step in
                let point = edge.0 + (edge.1 - edge.0) * Float(step) / 8
                guard let projected = ReviewCameraFraming.project(point, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov) else { return false }
                return abs(projected.x) <= 0.95 && abs(projected.y) <= 0.95
            }
        }
        XCTAssertTrue(visible, "a wall edge is in view", file: file, line: line)
        let coverage = HVACCandidateCameraPose.viewHeightFraction(of: candidate, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov)
        XCTAssertGreaterThanOrEqual(coverage, 0.1, "the candidate covers at least a tenth of the view's height", file: file, line: line)
    }

    func testCeilingCandidateOffCenterShowsAWallEdgeToo() throws {
        let vent = candidate(center: SIMD3(1.5, 3, 1.5), normal: SIMD3(0, -1, 0))
        let camera = pose(vent)
        assertInsideRoom(camera)
        try assertFaceInView(camera, vent)
        assertRoomContextInView(camera, vent)
        XCTAssertGreaterThanOrEqual(-camera.elevationRadians / degree, 35 - 1e-3)
        XCTAssertLessThanOrEqual(-camera.elevationRadians / degree, 50 + 1e-3)
    }

    func testCeilingCandidateInTheMiddleOfTheRoomShowsAWallEdgeToo() throws {
        let vent = candidate(center: SIMD3(-2.5, 3, 0), normal: SIMD3(0, -1, 0))
        let camera = pose(vent)
        assertInsideRoom(camera)
        try assertFaceInView(camera, vent)
        assertRoomContextInView(camera, vent)
    }

    func testWallCandidateShowsAWallEdgeToo() throws {
        let grille = candidate(center: SIMD3(3.99, 2.4, -2), normal: SIMD3(-1, 0, 0), width: 0.84, height: 0.25)
        let camera = pose(grille)
        assertInsideRoom(camera)
        try assertFaceInView(camera, grille)
        assertRoomContextInView(camera, grille)
    }
}
