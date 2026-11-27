import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 125: what stands on or in the furniture of the room model is no evidence against a wall
/// in the check of a fresh scan. The stored counts keep it, and so does every position check.
///
/// In the owner's bedroom of 2026-11-27 the two walls that failed had their misses 0.36 and
/// 0.43 m in front of them in the median. Along the one wall the room model had a bed 2.1 m
/// long and two small cabinets 0.4 and 0.5 m deep, along the other a desk 0.66 m deep and a
/// sofa: the misses lay inside those boxes. Before, a sample counted as furniture only when it
/// lay on a side of a box. Pillows on a bed, a headboard, what stands on a desk and the inside
/// of a shelf lie within the box or just above it, so they counted against the wall behind.
///
/// A made-up room of 5 by 4 m: a bed along the west wall, a desk along the east wall.
final class ScanThingsOnFurnitureTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(2.5, 1.3, 2)
    private let width: Float = 5
    private let depth: Float = 4

    private func surface(_ kind: SurfaceKind, normal: SIMD3<Float>, at center: SIMD3<Float>, width: Float, height: Float) throws -> RoomSurface {
        let along = simd_cross(up, normal)
        let matrix = simd_float4x4(SIMD4(along, 0), SIMD4(simd_cross(normal, along), 0), SIMD4(normal, 0), SIMD4(center, 1))
        return RoomSurface(kind: kind, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    private func box(_ category: String, center: SIMD3<Float>, size: SIMD3<Float>) throws -> RoomObject {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(center, 1)
        return RoomObject(category: category, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: size.x, y: size.y, z: size.z))
    }

    /// The bed: 2 m long from the west wall, 1.6 m wide, its top 0.6 m over the floor.
    private func bed() throws -> RoomObject {
        try box("bed", center: SIMD3(1, 0.3, 2), size: SIMD3(2, 0.6, 1.6))
    }

    /// The desk: 0.6 m deep from the east wall, 1.4 m wide, its top 0.75 m over the floor.
    private func desk() throws -> RoomObject {
        try box("table", center: SIMD3(4.7, 0.375, 2), size: SIMD3(0.6, 0.75, 1.4))
    }

    private func room(objects: [RoomObject]) throws -> RoomGeometry {
        let floor = try {
            let matrix = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(width / 2, 0, depth / 2, 1))
            return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: depth, z: 0))
        }()
        let walls = [
            try surface(.wall, normal: SIMD3(1, 0, 0), at: SIMD3(0, 1.25, depth / 2), width: depth, height: 2.5),
            try surface(.wall, normal: SIMD3(-1, 0, 0), at: SIMD3(width, 1.25, depth / 2), width: depth, height: 2.5),
            try surface(.wall, normal: SIMD3(0, 0, 1), at: SIMD3(width / 2, 1.25, 0), width: width, height: 2.5),
            try surface(.wall, normal: SIMD3(0, 0, -1), at: SIMD3(width / 2, 1.25, depth), width: width, height: 2.5),
        ]
        return RoomGeometry(source: .fixture, surfaces: walls + [floor], objects: objects, capturedAt: now)
    }

    private func sample(_ position: SIMD3<Float>, facing normal: SIMD3<Float>) -> ScanAlignmentSample {
        ScanAlignmentSample(position: position, normal: normal, source: .depth, viewpoint: viewpoint)
    }

    /// `count` samples on a wall at heights 1.0 to 2.2 m, spread along it.
    private func onWall(_ count: Int, at point: (Float) -> SIMD3<Float>, facing normal: SIMD3<Float>) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let along = (Float(index % 20) + 0.5) / 20
            let height = 1.0 + Float(index / 20 % 5) * 0.3
            var position = point(along)
            position.y = height
            return sample(position, facing: normal)
        }
    }

    /// Every wall seen with nothing in front of it, the pillows on the bed (facing the foot of
    /// the bed, 0.25 m from the wall, 0.65 to 0.85 m high) and what stands on the desk (facing
    /// the room, 0.4 m from the wall, 0.8 to 1.0 m high), and the floor.
    private enum Side { case west, east, north, south }

    private func samples(
        pillows: Int = 70, pillowsAt pillowDistances: [Float] = [0.25], onTheDesk: Int = 70,
        seen: Set<Side> = [.west, .east, .north, .south]
    ) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        if seen.contains(.west) { samples += onWall(60, at: { SIMD3(0, 0, $0 * self.depth) }, facing: SIMD3(1, 0, 0)) }
        if seen.contains(.east) { samples += onWall(60, at: { SIMD3(self.width, 0, $0 * self.depth) }, facing: SIMD3(-1, 0, 0)) }
        if seen.contains(.south) { samples += onWall(100, at: { SIMD3($0 * self.width, 0, 0) }, facing: SIMD3(0, 0, 1)) }
        if seen.contains(.north) { samples += onWall(100, at: { SIMD3($0 * self.width, 0, self.depth) }, facing: SIMD3(0, 0, -1)) }
        samples += (0..<(seen.contains(.west) ? pillows : 0)).map { index in
            let away = pillowDistances[index % pillowDistances.count]
            return sample(SIMD3(away, 0.65 + Float(index % 3) * 0.1, 1.4 + Float(index % 13) * 0.1), facing: SIMD3(1, 0, 0))
        }
        samples += (0..<(seen.contains(.east) ? onTheDesk : 0)).map { index in
            sample(SIMD3(4.6, 0.8 + Float(index % 3) * 0.1, 1.5 + Float(index % 11) * 0.1), facing: SIMD3(-1, 0, 0))
        }
        samples += (0..<60).map { index in
            let angle = Float(index) * 2.4
            return sample(SIMD3(2.5 + cos(angle) * 0.8, 0, 2 + sin(angle) * 0.8), facing: up)
        }
        return samples
    }

    private func moved(_ samples: [ScanAlignmentSample], turnedDegrees: Float = 0, by shift: SIMD3<Float> = .zero) -> [ScanAlignmentSample] {
        let rotation = simd_quatf(angle: turnedDegrees * .pi / 180, axis: up)
        return samples.map {
            ScanAlignmentSample(
                position: rotation.act($0.position - viewpoint) + viewpoint + shift,
                normal: $0.normal.map { rotation.act($0) }, source: .depth, viewpoint: viewpoint
            )
        }
    }

    // MARK: - What lies on the furniture

    func testPillowsOnTheBedAndThingsOnTheDeskAreNotHeldAgainstTheWalls() throws {
        // The stored numbers are those of build-2: the west and east walls have 60 of 130 on
        // them. Judged without the pillows and what stands on the desk they have all of theirs,
        // so they are marked as cluttered (a small finding) and nothing asks for a new scan.
        let model = try room(objects: [bed(), desk()])
        let result = ScanAlignmentCheck.evaluate(samples: samples(), geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertEqual(result.clutteredDirections.map { Int($0.facingDegrees.rounded()) }.sorted(), [0, 180])
        XCTAssertEqual(result.furnitureSampleCount, 0, "the stored counts keep them")
        XCTAssertEqual(result.sampleCount, 460)
        XCTAssertEqual(result.agreeingCount, 320)
        let west = result.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, 0) < 5 }
        XCTAssertEqual(west?.sampleCount, 130)
        XCTAssertEqual(west?.agreeingCount, 60)
        // Read back from the file, as the completion screen and the room screen read it.
        XCTAssertEqual(ScanFindings.kindToday(of: try JSONDecoder().decode(ScanAlignmentResult.self, from: JSONEncoder().encode(result))), .small)
    }

    func testTheBedAlongTheOnlyWestWallIsJudgedThroughItsBox() throws {
        // The east wall is not seen, so no pair of facing walls can excuse the west wall, and
        // the axis of north and south is the only one with a clean wall (rule B). Only the box
        // of the bed keeps the scan from being serious.
        let model = try room(objects: [bed(), desk()])
        let seen = samples(seen: [.west, .north, .south])
        let withBoxes = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(withBoxes.findingKind, .small)
        XCTAssertTrue(withBoxes.passes)
        XCTAssertEqual(withBoxes.clutteredDirections.map { Int($0.facingDegrees.rounded()) }, [0])
        let withoutBoxes = ScanAlignmentCheck.evaluate(samples: seen, geometry: try room(objects: []))
        XCTAssertEqual(withoutBoxes.findingKind, .serious)
        XCTAssertFalse(withoutBoxes.passes)
    }

    func testWhatLiesWithinTwiceTheToleranceOfTheWallIsNeverLeftOut() throws {
        // Pillows 0.15 m from the wall could be the wall itself in a room model that is a little
        // off. They count against the wall as before, box or not.
        let model = try room(objects: [bed(), desk()])
        let result = ScanAlignmentCheck.evaluate(samples: samples(pillowsAt: [0.15], seen: [.west, .north, .south]), geometry: model)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
    }

    func testThingsWellAboveTheFurnitureStillCountAgainstTheWall() throws {
        // A picture on the wall 0.4 m over the bed, 0.25 m in front of the wall, is no pillow.
        let model = try room(objects: [bed(), desk()])
        var seen = samples(pillows: 0, seen: [.west, .north, .south])
        seen += (0..<70).map { index in sample(SIMD3(0.25, 1.0 + Float(index % 3) * 0.1, 1.4 + Float(index % 13) * 0.1), facing: SIMD3(1, 0, 0)) }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        let west = result.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, 0) < 5 }
        XCTAssertEqual(west?.sampleCount, 130)
        XCTAssertEqual(west?.inFrontCount, 70)
        XCTAssertEqual(result.findingKind, .serious)
    }

    func testTheWallBehindTheFurnitureStillCountsForItself() throws {
        // A sample on the wall inside the margin of the bed's box lies on its wall: it agrees.
        let model = try room(objects: [bed(), desk()])
        var seen = samples()
        seen += (0..<20).map { index in sample(SIMD3(0, 0.7, 1.5 + Float(index) * 0.05), facing: SIMD3(1, 0, 0)) }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.agreeingCount, 340)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testPositionChecksAndTheCheckAfterACorrectionKeepWhatLiesOnFurniture() {
        XCTAssertTrue(ScanAlignmentRule.ofToday.leavesOutWhatLiesOnFurniture)
        XCTAssertFalse(ScanAlignmentRule.fixedForAPositionCheck.leavesOutWhatLiesOnFurniture)
        XCTAssertFalse(ScanAlignmentRule.forThePositionCheck(after: nil).leavesOutWhatLiesOnFurniture)
        XCTAssertFalse(ScanAlignmentRule.afterACorrection.leavesOutWhatLiesOnFurniture)
        XCTAssertFalse(ScanAlignmentRule.afterACorrection(after: nil).leavesOutWhatLiesOnFurniture)
    }

    func testAComeBackShifted25CentimetersTowardTheBedFailsAsOnBuild2() throws {
        // The reviewer's case. Only the west wall (with the bed and its pillows, 0.25 and 0.45 m
        // out) and the north wall are in view; the scan stored 60 of 130 on the west wall. A
        // come back shifted 25 cm either way across the bed's wall must fail as on build-2.
        let model = try room(objects: [bed(), desk()])
        let seen = samples(pillowsAt: [0.25, 0.45], seen: [.west, .north])
        let scan = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        let west = scan.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, 0) < 5 }
        XCTAssertEqual(west?.sampleCount, 130)
        XCTAssertEqual(west?.agreeingCount, 60)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        for shift in [SIMD3<Float>(0.25, 0, 0), SIMD3(-0.25, 0, 0)] {
            let later = ScanAlignmentCheck.evaluate(samples: moved(seen, by: shift), geometry: model, rule: rule)
            XCTAssertFalse(later.passes, "\(shift)")
        }
    }

    // MARK: - What stays serious

    func testTheFurnishedRoomWithItsFrameShiftedIsSerious() throws {
        let model = try room(objects: [bed(), desk()])
        let seen = samples()
        for distance: Float in [0.13, 0.2, 0.35, 0.6] {
            for shift in [SIMD3<Float>(distance, 0, 0), SIMD3(-distance, 0, 0), SIMD3(0, 0, distance), SIMD3(0, 0, -distance)] {
                let result = ScanAlignmentCheck.evaluate(samples: moved(seen, by: shift), geometry: model)
                XCTAssertEqual(result.findingKind, .serious, "\(shift)")
                XCTAssertFalse(result.passes, "\(shift)")
            }
        }
    }

    func testTheFurnishedRoomWithItsFrameTurnedIsSerious() throws {
        let model = try room(objects: [bed(), desk()])
        for degrees: Float in [5, -5, 10, -10, 20, -20] {
            let result = ScanAlignmentCheck.evaluate(samples: moved(samples(), turnedDegrees: degrees), geometry: model)
            XCTAssertEqual(result.verdict, .suspect, "\(degrees)")
            XCTAssertFalse(result.passes, "\(degrees)")
        }
    }

    func testAPositionCheckOfTheFurnishedRoomWithItsFrameShiftedFails() throws {
        let model = try room(objects: [bed(), desk()])
        let scan = ScanAlignmentCheck.evaluate(samples: samples(), geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        for shift in [SIMD3<Float>(0.35, 0, 0), SIMD3(-0.35, 0, 0), SIMD3(0, 0, 0.35), SIMD3(0, 0, -0.35), SIMD3(1.16, 0, 0)] {
            let result = ScanAlignmentCheck.evaluate(samples: moved(samples(), by: shift), geometry: model, rule: rule)
            XCTAssertFalse(result.passes, "\(shift)")
        }
    }

    // MARK: - Walls of one direction at two depths

    func testEverySampleOfAnLShapedRoomIsComparedWithItsOwnWall() throws {
        // Ruled out as a cause in task 125: a room with two walls that face the same way at
        // different depths (an alcove, an L). A sample is compared with the nearest wall
        // rectangle that faces its way, and the rectangle has its width, so the samples of the
        // far wall are not measured against the plane of the near one.
        let points: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(5, 0), SIMD2(5, 4), SIMD2(2, 4), SIMD2(2, 2), SIMD2(0, 2)]
        var surfaces: [RoomSurface] = []
        var seen: [ScanAlignmentSample] = []
        for index in points.indices {
            let start = points[index]
            let end = points[(index + 1) % points.count]
            let run = end - start
            let length = simd_length(run)
            // Counterclockwise seen from above with z up the page: the room lies to the left.
            let inward = simd_normalize(SIMD3(-run.y, 0, run.x))
            let middle = SIMD3((start.x + end.x) / 2, 1.25, (start.y + end.y) / 2)
            surfaces.append(try surface(.wall, normal: inward, at: middle, width: length, height: 2.5))
            for step in 0..<30 {
                let along = (Float(step % 10) + 0.5) / 10
                let point = start + run * along
                seen.append(sample(SIMD3(point.x, 0.8 + Float(step / 10) * 0.5, point.y), facing: inward))
            }
        }
        for (center, size) in [(SIMD2<Float>(2.5, 1), SIMD2<Float>(5, 2)), (SIMD2(3.5, 3), SIMD2(3, 2))] {
            let matrix = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(center.x, 0, center.y, 1))
            surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: size.x, y: size.y, z: 0)))
        }
        seen += (0..<60).map { index in sample(SIMD3(2.5 + cos(Float(index)) * 0.8, 0, 1 + sin(Float(index)) * 0.5), facing: up) }
        let model = RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: now)
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertNil(result.findingKind)
        XCTAssertEqual(result.agreeingCount, 180)
        XCTAssertEqual(result.directions.count, 4)
        // Each wall of a direction of two walls is fitted for its lean by itself: none leans.
        XCTAssertTrue(result.directions.allSatisfy { abs($0.turnDegrees ?? 9) < 0.1 }, "\(result.directions.map(\.turnDegrees))")
    }
}
