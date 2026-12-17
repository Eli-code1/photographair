import XCTest
import simd
@testable import IndoorAirMapperCore

/// A sample whose ray meets a wall inside a door, a window, or an opening of the room model
/// says nothing about the wall.
///
/// Room D of the owner's: the wall that read 0.17 to 0.28 in four scans is 2.63 m wide and
/// holds a door of 1.83 by 2.42 m. What the depth sensor saw inside the door lies 0.11 to
/// 0.21 m behind the wall of the model, above the door it lies on it. The wall opposite is
/// nearly all door too (1.87 m of it, 2.50 m high). The room below is made up to that shape,
/// with the numbers of samples of the owner's four scans. Where those samples lay is not recorded.
final class WallOpeningTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0, 1.3, 0)
    private let halfX: Float = 1.5
    private let halfZ: Float = 1.315
    private let height: Float = 3.04

    // MARK: - The room

    private func surface(_ kind: SurfaceKind, turned degrees: Float, at position: SIMD3<Float>, width: Float, height: Float, parent: UUID? = nil) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(position, 1)
        return RoomSurface(
            kind: kind, transform: try SpatialTransform(validating: matrix),
            dimensions: CodableVector3(x: width, y: height, z: 0), confidence: .high, parentID: parent
        )
    }

    /// West wall (x = -1.5, facing +x) with `westOpening` in it, 1.83 by 2.42 m by default,
    /// its middle at z = 0.32. East wall with `eastOpening`, the door of the wall opposite.
    private func huddle(
        westOpening: SurfaceKind? = .door, westWidth: Float = 1.83, westHeight: Float = 2.42, westBottom: Float = 0,
        eastOpening: SurfaceKind? = .door
    ) throws -> RoomGeometry {
        let west = try surface(.wall, turned: 90, at: SIMD3(-halfX, height / 2, 0), width: 2 * halfZ, height: height)
        let east = try surface(.wall, turned: -90, at: SIMD3(halfX, height / 2, 0), width: 2 * halfZ, height: height)
        let south = try surface(.wall, turned: 0, at: SIMD3(0, height / 2, -halfZ), width: 2 * halfX, height: height)
        let north = try surface(.wall, turned: 180, at: SIMD3(0, height / 2, halfZ), width: 2 * halfX, height: height)
        var floorMatrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        floorMatrix.columns.3 = SIMD4(0, 0, 0, 1)
        let floor = RoomSurface(
            kind: .floor, transform: try SpatialTransform(validating: floorMatrix),
            dimensions: CodableVector3(x: 2 * halfX, y: 2 * halfZ, z: 0), confidence: .high
        )
        var surfaces = [west, east, south, north, floor]
        if let westOpening {
            surfaces.append(try surface(
                westOpening, turned: 90, at: SIMD3(-halfX, westBottom + westHeight / 2, 0.32),
                width: westWidth, height: westHeight, parent: west.id
            ))
        }
        if let eastOpening {
            surfaces.append(try surface(eastOpening, turned: -90, at: SIMD3(halfX, 1.25, 0), width: 1.87, height: 2.5, parent: east.id))
        }
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
    }

    /// A number between 0 and 1 that spreads evenly with `index`.
    private func spread(_ index: Int, _ step: Double) -> Float {
        Float((Double(index) * step).truncatingRemainder(dividingBy: 1))
    }

    private func sample(_ position: SIMD3<Float>, facing: SIMD3<Float>) -> ScanAlignmentSample {
        ScanAlignmentSample(position: position, normal: facing, source: .depth, viewpoint: viewpoint)
    }

    /// Samples of the west wall: `outside` of them above and beside the door, on the wall,
    /// the others inside the door, 0.11 to 0.21 m behind the wall.
    private func west(count: Int, outside share: Double) -> [ScanAlignmentSample] {
        let facing = SIMD3<Float>(1, 0, 0)
        let outside = Int((Double(count) * share).rounded())
        return (0..<count).map { index in
            let u = spread(index, 0.618034), v = spread(index, 0.414214)
            if index < outside {
                // Above the door, or in the strip beside it (the door begins at z = -0.595).
                return index % 2 == 0
                    ? sample(SIMD3(-halfX, 2.6 + v * 0.35, -1.2 + u * 2.4), facing: facing)
                    : sample(SIMD3(-halfX, 0.2 + v * 2.1, -1.25 + u * 0.5), facing: facing)
            }
            return sample(SIMD3(-halfX - 0.11 - u * 0.1, 0.2 + v * 2.1, -0.45 + u * 1.55), facing: facing)
        }
    }

    /// Samples of the east wall: `outside` of them above and beside its door, on the wall, the
    /// others in the door, half on it and half on things 0.2 m in front of it.
    private func east(count: Int, outside share: Double) -> [ScanAlignmentSample] {
        let facing = SIMD3<Float>(-1, 0, 0)
        let outside = Int((Double(count) * share).rounded())
        return (0..<count).map { index in
            let u = spread(index, 0.618034), v = spread(index, 0.414214)
            if index < outside {
                return index % 2 == 0
                    ? sample(SIMD3(halfX, 2.65 + v * 0.3, -1.2 + u * 2.4), facing: facing)
                    : sample(SIMD3(halfX, 0.2 + v * 2.1, 1.06 + u * 0.2), facing: facing)
            }
            let depth: Float = index % 2 == 0 ? 0 : 0.2
            return sample(SIMD3(halfX - depth, 0.5 + v * 1.5, -0.6 + u * 1.2), facing: facing)
        }
    }

    /// Samples of the north or the south wall: `share` on it, the others 0.35 m in front of it.
    private func side(north: Bool, count: Int, share: Double) -> [ScanAlignmentSample] {
        let facing = SIMD3<Float>(0, 0, north ? -1 : 1)
        let wallZ = north ? halfZ : -halfZ
        return (0..<count).map { index in
            let u = spread(index, 0.618034), v = spread(index, 0.414214)
            let onWall = spread(index, 0.7548776) < Float(share)
            return sample(SIMD3(-1.35 + u * 2.7, 0.3 + v * 2.4, wallZ) + facing * (onWall ? 0 : 0.35), facing: facing)
        }
    }

    private func floor() -> [ScanAlignmentSample] {
        (0..<40).map { index in
            sample(SIMD3(-1 + spread(index, 0.618034) * 2, 0, -1 + spread(index, 0.414214) * 2), facing: up)
        }
    }

    private struct Scan {
        var name: String
        var weak: Int
        var opposite: Int
        var north: (count: Int, share: Double)
        var south: (count: Int, share: Double)
    }

    /// The numbers of samples of the owner's four scans. The share of the other two walls is theirs. Of
    /// the weak wall, 45 percent lie outside its door (the door is 55 percent of its area), of
    /// the wall opposite 40 percent. Those two numbers are made up.
    private let huddleScans = [
        Scan(name: "15:13:03", weak: 184, opposite: 256, north: (212, 0.95), south: (684, 0.62)),
        Scan(name: "15:13:54", weak: 114, opposite: 52, north: (365, 0.76), south: (164, 0.86)),
        Scan(name: "15:15:22", weak: 242, opposite: 140, north: (265, 0.94), south: (277, 0.77)),
        Scan(name: "15:16:39", weak: 123, opposite: 89, north: (562, 0.69), south: (102, 0.76)),
    ]

    private func samples(of scan: Scan) -> [ScanAlignmentSample] {
        west(count: scan.weak, outside: 0.45) + east(count: scan.opposite, outside: 0.4)
            + side(north: true, count: scan.north.count, share: scan.north.share)
            + side(north: false, count: scan.south.count, share: scan.south.share) + floor()
    }

    private func direction(facing degrees: Double, in result: ScanAlignmentResult) -> ScanAlignmentDirection? {
        result.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, degrees) < 5 }
    }

    // MARK: - The four scans

    func testTheFourScansOfRoomDPassWithTheSamplesOfItsDoorsLeftOut() throws {
        let model = try huddle()
        for scan in huddleScans {
            let result = ScanAlignmentCheck.evaluate(samples: samples(of: scan), geometry: model)
            XCTAssertEqual(result.verdict, .aligned, scan.name)
            XCTAssertTrue(result.passes, scan.name)
            XCTAssertTrue(result.clutteredDirections.isEmpty, "nothing needs an excuse: \(scan.name)")
            let findings = ScanFindings.today(of: result, wallsPass: true)
            XCTAssertTrue(findings.allSatisfy { $0 == .wallHardlySeen }, "\(scan.name) \(findings)")
            let weak = try XCTUnwrap(direction(facing: 0, in: result), scan.name)
            XCTAssertEqual(weak.share ?? 0, 1, accuracy: 0.001, scan.name)
            XCTAssertEqual(weak.inOpeningCount, scan.weak - Int((Double(scan.weak) * 0.45).rounded()), scan.name)
        }
    }

    func testWhatTheFourScansGive() throws {
        // The wall opposite of the second and the fourth scan keeps too few samples outside
        // its door to be judged (21 and 36 of about 600 and 750): one wall hardly seen, small.
        let model = try huddle()
        let kinds = huddleScans.map { ScanAlignmentCheck.evaluate(samples: samples(of: $0), geometry: model).findingKind }
        XCTAssertEqual(kinds, [nil, .small, nil, .small])
    }

    func testTheSameWallWithoutADoorInTheModelIsJudgedAsBefore() throws {
        // Without the door the samples inside it count against the wall: 45 percent on it,
        // excused as cluttered by the clean wall opposite, as the rule of task 38 does.
        let model = try huddle(westOpening: nil, eastOpening: nil)
        let seen = west(count: 242, outside: 0.45) + side(north: true, count: 265, share: 0.94)
            + side(north: false, count: 277, share: 0.77) + east(count: 140, outside: 1) + floor()
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        let weak = try XCTUnwrap(direction(facing: 0, in: result))
        XCTAssertEqual(weak.share ?? 0, 0.45, accuracy: 0.02)
        XCTAssertEqual(weak.inOpeningCount, 0)
        XCTAssertTrue(weak.isCluttered)
        XCTAssertEqual(ScanFindings.today(of: result, wallsPass: true), [.clutteredWall])
    }

    func testAWindowAndAnOpeningLeaveOutTheirSamplesToo() throws {
        for kind in [SurfaceKind.window, .opening] {
            let model = try huddle(westOpening: kind, eastOpening: nil)
            let seen = west(count: 242, outside: 0.45) + side(north: true, count: 265, share: 0.94)
                + side(north: false, count: 277, share: 0.77) + east(count: 140, outside: 1) + floor()
            let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
            XCTAssertEqual(result.verdict, .aligned, "\(kind)")
            XCTAssertNil(result.findingKind, "\(kind)")
            XCTAssertEqual(direction(facing: 0, in: result)?.inOpeningCount, 133, "\(kind)")
        }
    }

    func testTheMarginAroundADoorIsTenCentimeters() throws {
        // The door begins at z = -0.595. A sample on the wall 5 cm beside it is left out, one
        // 15 cm beside it counts.
        let model = try huddle(eastOpening: nil)
        let base = side(north: true, count: 265, share: 0.94) + side(north: false, count: 277, share: 0.77)
            + east(count: 140, outside: 1) + floor()
        let facing = SIMD3<Float>(1, 0, 0)
        let near = (0..<40).map { sample(SIMD3(-halfX, 0.3 + Float($0) * 0.05, -0.645), facing: facing) }
        let far = (0..<40).map { sample(SIMD3(-halfX, 0.3 + Float($0) * 0.05, -0.745), facing: facing) }
        let nearResult = ScanAlignmentCheck.evaluate(samples: base + near, geometry: model)
        let farResult = ScanAlignmentCheck.evaluate(samples: base + far, geometry: model)
        XCTAssertNil(direction(facing: 0, in: nearResult), "all 40 were left out, so the wall has nothing to be judged by")
        XCTAssertEqual(nearResult.wallDirectionsHardlySeenCount, 1)
        XCTAssertEqual(direction(facing: 0, in: farResult)?.sampleCount, 40)
        XCTAssertEqual(direction(facing: 0, in: farResult)?.inOpeningCount, 0)
    }

    func testAWallThatIsNearlyAllDoorIsHardlySeenAndAShiftIsStillFound() throws {
        let model = try huddle(westWidth: 2.5, westHeight: 2.9, eastOpening: nil)
        let seen = west(count: 242, outside: 0.05) + side(north: true, count: 265, share: 0.94)
            + side(north: false, count: 277, share: 0.77) + east(count: 140, outside: 1) + floor()
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertEqual(ScanFindings.today(of: result, wallsPass: true), [.wallHardlySeen])
        for shift in [SIMD3<Float>(0.35, 0, 0), SIMD3(-0.35, 0, 0), SIMD3(0, 0, 0.35), SIMD3(0, 0, -0.35)] {
            let moved = seen.map { sample($0.position + shift, facing: $0.normal ?? up) }
            let shifted = ScanAlignmentCheck.evaluate(samples: moved, geometry: model)
            XCTAssertEqual(shifted.findingKind, .serious, "\(shift)")
        }
    }

    // MARK: - The file

    func testTheFileKeepsWhatWasLeftOutAndTheSides() throws {
        let model = try huddle()
        let result = ScanAlignmentCheck.evaluate(samples: samples(of: huddleScans[2]), geometry: model)
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertTrue(json.contains("\"inOpeningCount\""))
        XCTAssertTrue(json.contains("\"behindCount\""))
        let read = try JSONDecoder().decode(ScanAlignmentResult.self, from: Data(json.utf8))
        XCTAssertEqual(read, result)
        XCTAssertEqual(ScanFindings.kindToday(of: read), result.findingKind)
        let north = try XCTUnwrap(direction(facing: 270, in: result))
        XCTAssertEqual(north.shareInFront ?? 0, 0.06, accuracy: 0.03)
        XCTAssertEqual(north.inFrontMedianMeters ?? 0, 0.35, accuracy: 0.01)
        XCTAssertEqual(north.shareBehind ?? 1, 0, accuracy: 0.001)
    }

    func testAnOlderFileHasNoCountOfWhatWasLeftOut() throws {
        let json = Data(#"{"agreeingCount":80,"facingDegrees":246.4,"sampleCount":277}"#.utf8)
        let direction = try JSONDecoder().decode(ScanAlignmentDirection.self, from: json)
        XCTAssertNil(direction.inOpeningCount)
        XCTAssertFalse(direction.sidesAreKnown)
    }
}
