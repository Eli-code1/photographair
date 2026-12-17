import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 65 (review C, finding 1): a box of the trained detector is an upright box around the vent,
/// not the vent's corners. It becomes a candidate by one raycast at its center, laid on the plane
/// of that hit with the size it has in the picture at that depth, or by the corners of a rectangle
/// of the rectangle search inside it. Made-up rooms and cameras only: the owner's data never
/// enters the repository. The camera is the iPad's (fx 1593, cx 955, cy 720, 1920 by 1440).
final class HVACDetectorBoxPlacementTests: XCTestCase {
    // MARK: - Made-up cameras and rooms

    private func camera(at eye: SIMD3<Float>, lookingAt target: SIMD3<Float>, rollDegrees: Float) -> CapturedCamera {
        let forward = simd_normalize(target - eye)
        var right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
        var up = simd_cross(right, forward)
        let roll = rollDegrees * .pi / 180
        (right, up) = (cos(roll) * right + sin(roll) * up, -sin(roll) * right + cos(roll) * up)
        let toWorld = simd_float4x4(columns: (
            SIMD4(right, 0), SIMD4(up, 0), SIMD4(-forward, 0), SIMD4(eye, 1)
        ))
        let intrinsics = simd_float3x3(columns: (SIMD3(1593, 0, 0), SIMD3(0, 1593, 0), SIMD3(955, 720, 1)))
        return CapturedCamera(cameraToWorld: toWorld, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
    }

    /// The four corners of a rectangle in a plane, top left first as the image would see them.
    private func rectangle(center: SIMD3<Float>, along widthAxis: SIMD3<Float>, and heightAxis: SIMD3<Float>, width: Float, height: Float) -> [SIMD3<Float>] {
        let w = simd_normalize(widthAxis) * width / 2
        let h = simd_normalize(heightAxis) * height / 2
        return [center - w + h, center + w + h, center + w - h, center - w - h]
    }

    /// The upright box the detector would give around the projected corners, as an image candidate.
    private func detectorBox(around corners: [SIMD3<Float>], seenBy camera: CapturedCamera) throws -> HVACImageCandidate {
        let points = try corners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        let minX = CGFloat(points.map(\.x).min()!), maxX = CGFloat(points.map(\.x).max()!)
        let minY = CGFloat(points.map(\.y).min()!), maxY = CGFloat(points.map(\.y).max()!)
        var box = HVACImageCandidate(
            topLeft: CGPoint(x: minX, y: minY), topRight: CGPoint(x: maxX, y: minY),
            bottomRight: CGPoint(x: maxX, y: maxY), bottomLeft: CGPoint(x: minX, y: maxY), visionConfidence: 0.9
        )
        box.source = .detector
        box.shape = .floor
        return box
    }

    private struct Plane {
        var point: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    /// The nearest plane the ray meets, as a raycast in the made-up room.
    private func hit(_ point: CGPoint, camera: CapturedCamera, planes: [Plane]) throws -> (position: SIMD3<Float>, normal: SIMD3<Float>) {
        let ray = try XCTUnwrap(camera.ray(throughNormalizedImagePoint: SIMD2(Float(point.x), Float(point.y))))
        var best: (Float, Plane)?
        for plane in planes {
            let along = simd_dot(ray.direction, plane.normal)
            guard abs(along) > 1e-6 else { continue }
            let t = simd_dot(plane.point - ray.origin, plane.normal) / along
            if t > 0, t < (best?.0 ?? .infinity) { best = (t, plane) }
        }
        let (t, plane) = try XCTUnwrap(best)
        return (ray.origin + t * ray.direction, plane.normal)
    }

    /// What the app did before task 65: each corner of the box raycast on its own, then the plane fit.
    private func cornerRaycast(_ box: HVACImageCandidate, camera: CapturedCamera, planes: [Plane]) throws -> (observation: HVACWorldObservation, hits: [SIMD3<Float>]) {
        let hits = try ImageCornerConversion.corners(of: box).map { try hit($0, camera: camera, planes: planes).position }
        let observation = try XCTUnwrap(WorldRectangleEstimator.estimate(corners: hits, cameraPosition: camera.position, visionConfidence: 0.9, grilleScore: nil, timestamp: 0))
        return (observation, hits)
    }

    private func place(_ box: HVACImageCandidate, camera: CapturedCamera, planes: [Plane]) throws -> (observation: HVACWorldObservation, corners: [SIMD3<Float>]) {
        let center = try XCTUnwrap(ImageCornerConversion.center(of: box))
        let centerHit = try hit(center, camera: camera, planes: planes)
        let corners = try XCTUnwrap(HVACDetectorBoxPlacement.corners(ofBox: box, centerHit: centerHit.position, surfaceNormal: centerHit.normal, camera: camera))
        let observation = try XCTUnwrap(HVACDetectorBoxPlacement.observation(
            ofBox: box, centerHit: centerHit.position, surfaceNormal: centerHit.normal, camera: camera, timestamp: 0
        ))
        return (observation, corners)
    }

    private let floor = Plane(point: .zero, normal: SIMD3(0, 1, 0))

    // MARK: - A slanted floor register

    /// The review's register by the sliding door is 0.17 by 0.29 m and was saved as 0.97 by 1.18 m.
    /// Here: the same register on the floor, turned 45 degrees in the room, seen from 1 m high and
    /// 2.2 m away with the iPad turned 20 degrees.
    func testASlantedFloorRegisterStaysOnTheFloorNearItsTrueSize() throws {
        let center = SIMD3<Float>(0, 0, -2.2)
        let turn: Float = 45 * .pi / 180
        let corners = rectangle(center: center, along: SIMD3(cos(turn), 0, sin(turn)), and: SIMD3(-sin(turn), 0, cos(turn)), width: 0.17, height: 0.29)
        let camera = camera(at: SIMD3(0.35, 1.0, 0), lookingAt: center, rollDegrees: 20)
        let box = try detectorBox(around: corners, seenBy: camera)
        // A room with a wall 0.3 m behind the register: a far corner of the box reaches it.
        let planes = [floor, Plane(point: SIMD3(0, 0, -2.5), normal: SIMD3(0, 0, 1))]

        let placed = try place(box, camera: camera, planes: planes)
        let trueArea: Float = 0.17 * 0.29
        let area = placed.observation.widthMeters * placed.observation.heightMeters
        XCTAssertGreaterThan(placed.observation.normal.y, 0.999, "the floor's normal")
        for corner in placed.corners { XCTAssertEqual(corner.y, 0, accuracy: 1e-4, "every corner on the floor") }
        XCTAssertLessThan(simd_distance(placed.observation.center, center), 0.05)
        XCTAssertLessThan(area, 2.5 * trueArea, "near its size: \(placed.observation.widthMeters) by \(placed.observation.heightMeters)")
        XCTAssertGreaterThan(area, 0.4 * trueArea)
        XCTAssertLessThan(max(placed.observation.widthMeters, placed.observation.heightMeters), 0.45)

        // Before: the four corners raycast on their own reach the wall, and the box is far too large.
        let before = try cornerRaycast(box, camera: camera, planes: planes)
        XCTAssertTrue(before.hits.contains { $0.z < -2.49 }, "a corner of the old way landed on the wall")
        // Bug hunt 5: the sides are now measured on the floor, not foreshortened, so the upright box around the
        // register turned 20 degrees in the picture is 1.6 times its area, less than the old way's still.
        XCTAssertGreaterThan(before.observation.widthMeters * before.observation.heightMeters, area)
    }

    // MARK: - A high wall grille

    /// Room F's high return: its detector boxes landed on the ceiling, because the box's top corners
    /// hit the ceiling. Here: a 0.36 by 0.28 m grille whose top is 6 cm under the ceiling, seen from
    /// below at a slant with the iPad turned 25 degrees.
    func testAHighWallGrilleStaysOnItsWallNearItsTrueSize() throws {
        let center = SIMD3<Float>(0, 2.25, -2)
        let corners = rectangle(center: center, along: SIMD3(1, 0, 0), and: SIMD3(0, 1, 0), width: 0.36, height: 0.28)
        let camera = camera(at: SIMD3(0.8, 1.0, -0.3), lookingAt: center, rollDegrees: 25)
        let box = try detectorBox(around: corners, seenBy: camera)
        let ceiling = Plane(point: SIMD3(0, 2.45, 0), normal: SIMD3(0, -1, 0))
        let wall = Plane(point: SIMD3(0, 0, -2), normal: SIMD3(0, 0, 1))
        let planes = [floor, ceiling, wall]

        let placed = try place(box, camera: camera, planes: planes)
        XCTAssertGreaterThan(placed.observation.normal.z, 0.999, "the wall's normal")
        for corner in placed.corners {
            XCTAssertEqual(corner.z, -2, accuracy: 1e-4, "every corner on the wall")
            // Bug hunt 5: measured on the wall, the upright box around the grille turned 25 degrees in the picture
            // reaches a few centimeters past the ceiling's line, on the wall's plane (no corner on the ceiling).
            XCTAssertLessThan(corner.y, 2.45 + 0.05)
        }
        XCTAssertLessThan(simd_distance(placed.observation.center, center), 0.05)
        let longer = max(placed.observation.widthMeters, placed.observation.heightMeters)
        let shorter = min(placed.observation.widthMeters, placed.observation.heightMeters)
        XCTAssertLessThan(longer, 0.36 * 1.6, "near its size: \(placed.observation.widthMeters) by \(placed.observation.heightMeters)")
        XCTAssertGreaterThan(shorter, 0.28 * 0.6)

        // Before: a corner of the box raycast on its own lands on the ceiling.
        let before = try cornerRaycast(box, camera: camera, planes: planes)
        XCTAssertTrue(before.hits.contains { abs($0.y - 2.45) < 1e-3 && $0.z > -1.99 }, "a corner of the old way landed on the ceiling")
    }

    /// Without a normal from the raycast the box is laid facing the camera; a hit behind the camera,
    /// or a camera without focal lengths, gives nothing.
    func testABoxWithoutANormalFacesTheCameraAndABadHitGivesNothing() throws {
        let camera = camera(at: SIMD3(0, 1.4, 0), lookingAt: SIMD3(0, 1.4, -2), rollDegrees: 0)
        let corners = rectangle(center: SIMD3(0, 1.4, -2), along: SIMD3(1, 0, 0), and: SIMD3(0, 1, 0), width: 0.4, height: 0.2)
        let box = try detectorBox(around: corners, seenBy: camera)
        let placed = try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: box, centerHit: SIMD3(0, 1.4, -2), surfaceNormal: nil, camera: camera, timestamp: 0))
        XCTAssertGreaterThan(placed.normal.z, 0.999)
        XCTAssertEqual(placed.widthMeters, 0.4, accuracy: 0.01)
        XCTAssertEqual(placed.heightMeters, 0.2, accuracy: 0.01)
        XCTAssertEqual(placed.boxSource, .detectorPlane)
        XCTAssertEqual(placed.source, .detector)
        XCTAssertEqual(placed.shape, .floor)
        XCTAssertEqual(placed.visionConfidence, 0.9)
        XCTAssertNil(HVACDetectorBoxPlacement.observation(ofBox: box, centerHit: SIMD3(0, 1.4, 2), surfaceNormal: nil, camera: camera, timestamp: 0))
        let blind = CapturedCamera(cameraToWorld: camera.cameraToWorld, intrinsics: simd_float3x3(0), imageResolution: SIMD2(1920, 1440))
        XCTAssertNil(HVACDetectorBoxPlacement.observation(ofBox: box, centerHit: SIMD3(0, 1.4, -2), surfaceNormal: nil, camera: blind, timestamp: 0))
    }

    // MARK: - A rectangle inside the box wins

    private func box(_ minX: CGFloat, _ minY: CGFloat, _ maxX: CGFloat, _ maxY: CGFloat, confidence: Float = 0.7) -> HVACImageCandidate {
        HVACImageCandidate(
            topLeft: CGPoint(x: minX, y: minY), topRight: CGPoint(x: maxX, y: minY),
            bottomRight: CGPoint(x: maxX, y: maxY), bottomLeft: CGPoint(x: minX, y: maxY), visionConfidence: confidence
        )
    }

    func testARectangleOfAtLeastSixtyPercentOfTheBoxInsideItGivesTheCorners() throws {
        var detector = box(0.40, 0.40, 0.60, 0.60, confidence: 0.95)
        detector.source = .detector
        detector.shape = .wall
        // A tilted rectangle inside the box, 0.62 of its area.
        let tilted = HVACImageCandidate(
            topLeft: CGPoint(x: 0.43, y: 0.41), topRight: CGPoint(x: 0.59, y: 0.44),
            bottomRight: CGPoint(x: 0.57, y: 0.59), bottomLeft: CGPoint(x: 0.41, y: 0.56), visionConfidence: 0.8
        )
        let small = box(0.45, 0.45, 0.55, 0.55)
        let outside = box(0.38, 0.42, 0.58, 0.58)
        XCTAssertGreaterThanOrEqual(ImageCornerConversion.area(of: tilted) / ImageCornerConversion.area(of: detector), 0.6)

        let tight = ImageCornerConversion.tightened(detector, by: [small, outside, tilted])
        XCTAssertEqual(tight.boxSource, .rectangle)
        XCTAssertEqual(ImageCornerConversion.corners(of: tight), ImageCornerConversion.corners(of: tilted))
        XCTAssertEqual(tight.source, .detector)
        XCTAssertEqual(tight.shape, .wall)
        XCTAssertEqual(tight.visionConfidence, 0.95, "the detector's confidence")

        // Under 60 percent, or reaching out of the box: the box is laid on its plane.
        let loose = ImageCornerConversion.tightened(detector, by: [small, outside])
        XCTAssertEqual(loose.boxSource, .detectorPlane)
        XCTAssertEqual(ImageCornerConversion.corners(of: loose), ImageCornerConversion.corners(of: detector))
        XCTAssertEqual(ImageCornerConversion.tightened(detector, by: []).boxSource, .detectorPlane)
        // Only rectangles of the rectangle search count, not other boxes of the detector.
        var otherBox = tilted
        otherBox.source = .detector
        XCTAssertEqual(ImageCornerConversion.tightened(detector, by: [otherBox]).boxSource, .detectorPlane)
        // Of two that fit, the larger.
        let larger = box(0.405, 0.405, 0.595, 0.595)
        XCTAssertEqual(ImageCornerConversion.corners(of: ImageCornerConversion.tightened(detector, by: [tilted, larger])), ImageCornerConversion.corners(of: larger))
    }

    // MARK: - The candidate keeps where its box came from

    private func observation(boxSource: HVACBoxSource?, timestamp: TimeInterval) -> HVACWorldObservation {
        var made = HVACWorldObservation(
            center: SIMD3(0.5, 0.0, -1.6), normal: SIMD3(0, 1, 0), widthMeters: 0.3, heightMeters: 0.18,
            planeFitErrorMeters: 0.002, visionConfidence: 0.9, timestamp: timestamp, widthDirection: SIMD3(1, 0, 0)
        )
        made.boxSource = boxSource
        made.source = boxSource == nil ? .rectangle : .detector
        return made
    }

    func testTheCandidateRecordsTheBoxSourceInTheFileAndTheAnswers() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(boxSource: nil, timestamp: 0))
        tracker.ingest(observation(boxSource: .detectorPlane, timestamp: 1))
        tracker.ingest(observation(boxSource: .rectangle, timestamp: 2))
        tracker.ingest(observation(boxSource: .detectorPlane, timestamp: 3))
        let seen = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(seen.boxSource, .detectorPlane, "the box source of most of the detector's sightings")

        var tie = HVACCandidateTracker()
        tie.ingest(observation(boxSource: .detectorPlane, timestamp: 0))
        tie.ingest(observation(boxSource: .rectangle, timestamp: 1))
        XCTAssertEqual(tie.candidates.first?.boxSource, .rectangle, "a tie goes to the tight corners")

        var rectanglesOnly = HVACCandidateTracker()
        rectanglesOnly.ingest(observation(boxSource: nil, timestamp: 0))
        XCTAssertNil(rectanglesOnly.candidates.first?.boxSource, "the rectangle search's own candidate has none")

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(seen)) as? [String: Any])
        XCTAssertEqual(object["boxSource"] as? String, "detectorPlane")
        let decoded = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONCoding.encoder().encode(seen))
        XCTAssertEqual(decoded.boxSource, .detectorPlane)
        let plain = try XCTUnwrap(rectanglesOnly.candidates.first)
        let plainObject = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(plain)) as? [String: Any])
        XCTAssertNil(plainObject["boxSource"])

        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        XCTAssertEqual(HVACAnswerEntryBuilder.facts(of: seen, surface: .floor, context: context).boxSource, .detectorPlane)
        XCTAssertNil(HVACAnswerEntryBuilder.facts(of: plain, surface: .floor, context: context).boxSource)
        let older = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: Data(#"{"surfaceContext":"floor"}"#.utf8))
        XCTAssertNil(older.boxSource)
        let readme = ExportReadme.text(projectName: "Test", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("boxSource"))
        XCTAssertTrue(readme.contains("detectorPlane"))
    }
}
