import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 125, after review: when two facing walls that both fail are excused as cluttered.
///
/// A made-up room of 8 by 7 m, its middle at the origin. The west and east walls face each
/// other across x, the south and north walls across z.
final class ScanAxisExcuseTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let middle = SIMD3<Float>(0, 1.3, 0)
    private let halfWidth: Float = 4
    private let halfDepth: Float = 3.5

    private enum Side: Int, CaseIterable { case west = 1, east, south, north }

    private func inward(_ side: Side) -> SIMD3<Float> {
        switch side {
        case .west: return SIMD3(1, 0, 0)
        case .east: return SIMD3(-1, 0, 0)
        case .south: return SIMD3(0, 0, 1)
        case .north: return SIMD3(0, 0, -1)
        }
    }

    private func foot(_ side: Side) -> SIMD3<Float> {
        -inward(side) * (side == .west || side == .east ? halfWidth : halfDepth)
    }

    private func room() throws -> RoomGeometry {
        var surfaces = try Side.allCases.map { side -> RoomSurface in
            let normal = inward(side)
            let along = simd_cross(up, normal)
            let matrix = simd_float4x4(SIMD4(along, 0), SIMD4(simd_cross(normal, along), 0), SIMD4(normal, 0), SIMD4(foot(side) + SIMD3(0, 1.25, 0), 1))
            let width = 2 * (side == .west || side == .east ? halfDepth : halfWidth)
            return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: 2.5, z: 0))
        }
        let floor = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 0, 1))
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floor), dimensions: CodableVector3(x: 2 * halfWidth, y: 2 * halfDepth, z: 0)))
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: now)
    }

    /// A number between -1 and 1 that looks random and is the same every time.
    private func jitter(_ index: Int, _ salt: Int) -> Float {
        var value = UInt64(truncatingIfNeeded: index &* 2_654_435_761 &+ salt &* 40_503)
        value = (value ^ (value >> 33)) &* 0xFF51AFD7ED558CCD
        value ^= value >> 33
        return Float(value % 20_001) / 10_000 - 1
    }

    /// `count` samples of one wall between `from` and `to` along it (as shares of its half width,
    /// -1 to 1, along `up` crossed with the way it faces), `onWall` of every 100 on it and the
    /// others `front` m in front of it, every one off its plane by up to `noise` m.
    private func wall(
        _ side: Side, count: Int = 150, from: Float = -0.9, to: Float = 0.9, onWall: Int, front: Float = 0.35, noise: Float = 0
    ) -> [ScanAlignmentSample] {
        let normal = inward(side)
        let along = simd_cross(up, normal)
        let half = side == .west || side == .east ? halfDepth : halfWidth
        return (0..<count).map { index in
            let place = from + (to - from) * (Float(index % 30) + 0.5) / 30
            let height = 0.6 + Float(index / 30 % 5) * 0.35
            let isOnWall = (index * 37) % 100 < onWall
            let away = (isOnWall ? 0 : front) + noise * jitter(index, side.rawValue)
            let position = foot(side) + along * place * half + normal * away + SIMD3(0, height, 0)
            return ScanAlignmentSample(position: position, normal: normal, source: .depth, viewpoint: middle)
        }
    }

    private func floor() -> [ScanAlignmentSample] {
        (0..<60).map { index in
            let angle = Float(index) * 2.4
            return ScanAlignmentSample(position: SIMD3(cos(angle) * 1.5, 0, sin(angle) * 1.5), normal: up, source: .depth, viewpoint: middle)
        }
    }

    private func moved(_ samples: [ScanAlignmentSample], turnedDegrees: Float = 0, by shift: SIMD3<Float> = .zero) -> [ScanAlignmentSample] {
        let rotation = simd_quatf(angle: turnedDegrees * .pi / 180, axis: up)
        return samples.map {
            ScanAlignmentSample(
                position: rotation.act($0.position - middle) + middle + shift,
                normal: $0.normal.map { rotation.act($0) }, source: .depth, viewpoint: middle
            )
        }
    }

    /// The west and east walls with things 0.35 m in front of them, 40 percent on them; the
    /// south and north walls clean.
    private func clutteredAcrossX(noise: Float = 0) -> [ScanAlignmentSample] {
        wall(.west, onWall: 40, noise: noise) + wall(.east, onWall: 40, noise: noise)
            + wall(.south, onWall: 95, noise: noise) + wall(.north, onWall: 95, noise: noise) + floor()
    }

    // MARK: - The pair that is excused

    func testFurnitureAlongBothWallsOfOneAxisIsSmallWithRealisticScatter() throws {
        let result = ScanAlignmentCheck.evaluate(samples: clutteredAcrossX(noise: 0.02), geometry: try room())
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertEqual(result.clutteredDirections.count, 2)
    }

    // MARK: - A turn about the middle

    func testATurnOf4To6DegreesWithEachWallOfOneAxisSeenOnOppositeHalvesIsSerious() throws {
        // The reviewer's case: a wardrobe hides the south half of the west wall and the north half
        // of the east wall, and the south and north walls are seen near the middle only, so they
        // stay clean. Turned, the misses of both the west and the east wall lie in front of them,
        // as with furniture. The walls on the other axis show the same turn, so it stays serious.
        let model = try room()
        for degrees: Float in [4, 5, 6] {
            let real = wall(.west, count: 150, from: -0.85, to: 0, onWall: 100) + wall(.east, count: 150, from: -0.85, to: 0, onWall: 100)
                + wall(.south, count: 150, from: -0.2, to: 0.2, onWall: 100) + wall(.north, count: 150, from: -0.2, to: 0.2, onWall: 100)
                + floor()
            let result = ScanAlignmentCheck.evaluate(samples: moved(real, turnedDegrees: degrees), geometry: model)
            let west = result.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, 0) < 10 }
            let east = result.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, 180) < 10 }
            // The shape of furniture along both walls: each fails with a quarter or more on it and
            // nothing behind it.
            XCTAssertLessThan(west?.share ?? 1, 0.5, "\(degrees)")
            XCTAssertGreaterThanOrEqual(west?.share ?? 0, 0.25, "\(degrees)")
            XCTAssertEqual(west?.behindCount, 0, "\(degrees)")
            XCTAssertLessThan(east?.share ?? 1, 0.5, "\(degrees)")
            XCTAssertEqual(east?.behindCount, 0, "\(degrees)")
            XCTAssertEqual(result.findingKind, .serious, "\(degrees)")
            XCTAssertFalse(result.passes, "\(degrees)")
        }
    }

    // MARK: - A small shift

    func testAShiftOf11To15CentimetersOnAClutteredAxisIsSeriousWithRealisticScatter() throws {
        let model = try room()
        for noise: Float in [0.01, 0.02] {
            for distance: Float in [0.11, 0.12, 0.13, 0.15] {
                for shift in [SIMD3<Float>(distance, 0, 0), SIMD3(-distance, 0, 0)] {
                    let result = ScanAlignmentCheck.evaluate(samples: moved(clutteredAcrossX(noise: noise), by: shift), geometry: model)
                    XCTAssertEqual(result.findingKind, .serious, "\(shift) noise \(noise)")
                    XCTAssertTrue(result.clutteredDirections.isEmpty, "\(shift) noise \(noise)")
                }
            }
        }
    }

    // MARK: - The rule from the numbers

    private func reading(_ facing: Double, share: Double, weight: Double = 200, behind: Double = 0, turn: Double? = nil) -> ScanAlignmentCheck.WallReading {
        let passes = share >= 0.5
        return ScanAlignmentCheck.WallReading(
            facingDegrees: facing, share: share, passes: passes, isClean: passes, weight: weight, inFront: [], behind: [],
            frontWeight: weight * (1 - share) - behind, behindWeight: behind, turn: turn
        )
    }

    func testOnePairNextToACleanWallOnTheOtherAxisIsExcused() {
        let excused = ScanAlignmentCheck.excusedInTheCheckOfAScan(
            [reading(0, share: 0.4), reading(180, share: 0.4), reading(90, share: 0.9), reading(270, share: 0.9)], floorDisagrees: false
        )
        XCTAssertEqual(excused, [true, true, false, false])
    }

    func testTwoPairsAreNeverExcused() {
        // A room of six sides: two axes with things in front of both of their walls is more than
        // furniture explains.
        let readings = [0.0, 180, 60, 240].map { reading($0, share: 0.4) } + [reading(120, share: 0.9), reading(300, share: 0.9)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(readings, floorDisagrees: false), Array(repeating: false, count: 6))
    }

    func testAShortWallIsNoGuard() {
        // The other axis has only the side of a chimney breast: 30 of 830 samples.
        let readings = [reading(0, share: 0.4), reading(180, share: 0.4), reading(90, share: 0.9, weight: 30), reading(45, share: 0.9, weight: 400)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(readings, floorDisagrees: false), [false, false, false, false])
    }

    func testAWallAt45DegreesIsNoGuard() {
        // A bay: clean, but not on the other axis.
        let readings = [reading(0, share: 0.4), reading(180, share: 0.4), reading(45, share: 0.9), reading(225, share: 0.9)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(readings, floorDisagrees: false), [false, false, false, false])
    }

    func testAPairWithATurnIsNotExcused() {
        let turned = 3 * Double.pi / 180
        let readings = [reading(0, share: 0.4, turn: turned), reading(180, share: 0.4), reading(90, share: 0.9, turn: turned), reading(270, share: 0.9)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(readings, floorDisagrees: false), [false, false, false, false])
        // The clean walls alone leaning is enough: the walls of a pair often agree over too short
        // a stretch to show their lean.
        let guardsOnly = [reading(0, share: 0.4), reading(180, share: 0.4), reading(90, share: 0.9, turn: turned), reading(270, share: 0.9, turn: turned)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(guardsOnly, floorDisagrees: false), [false, false, false, false])
        // Weighted together: a lean that the other walls don't share stays under the limit.
        let oneAxis = [reading(0, share: 0.4, turn: turned), reading(180, share: 0.4, turn: turned), reading(90, share: 0.9, turn: 0), reading(270, share: 0.9, turn: 0)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(oneAxis, floorDisagrees: false), [true, true, false, false])
        let opposite = [reading(0, share: 0.4, turn: turned), reading(180, share: 0.4), reading(90, share: 0.9, turn: -turned), reading(270, share: 0.9)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(opposite, floorDisagrees: false), [true, true, false, false])
    }

    func testAPairReadFromAFileIsExcusedOnlyWhereTheFileSaysSo() {
        func stored(_ facing: Double, share: Double, mark: Bool?) -> ScanAlignmentCheck.WallReading {
            var read = reading(facing, share: share)
            read.isFromAFile = true
            read.excusedWithTheWallOpposite = mark
            return read
        }
        let unmarked = [stored(0, share: 0.4, mark: nil), stored(180, share: 0.4, mark: nil), stored(90, share: 0.9, mark: nil), stored(270, share: 0.9, mark: nil)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(unmarked, floorDisagrees: false), [false, false, false, false])
        let refused = [stored(0, share: 0.4, mark: false), stored(180, share: 0.4, mark: false), stored(90, share: 0.9, mark: nil), stored(270, share: 0.9, mark: nil)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(refused, floorDisagrees: false), [false, false, false, false])
        let excused = [stored(0, share: 0.4, mark: true), stored(180, share: 0.4, mark: true), stored(90, share: 0.9, mark: nil), stored(270, share: 0.9, mark: nil)]
        XCTAssertEqual(ScanAlignmentCheck.excusedInTheCheckOfAScan(excused, floorDisagrees: false), [true, true, false, false])
    }

    // MARK: - Read back from the file

    private func readBack(_ result: ScanAlignmentResult) throws -> ScanAlignmentDocument {
        let document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result)
        return try JSONDecoder().decode(ScanAlignmentDocument.self, from: JSONEncoder().encode(document))
    }

    private func turnedOnOppositeHalves(_ degrees: Float, books: Int = 0) -> [ScanAlignmentSample] {
        var real = wall(.west, count: 150, from: -0.85, to: 0, onWall: 100) + wall(.east, count: 150, from: -0.85, to: 0, onWall: 100)
            + wall(.south, count: 150, from: -0.2, to: 0.2, onWall: 100) + wall(.north, count: 150, from: -0.2, to: 0.2, onWall: 100)
            + floor()
        // Books on a shelf of the west wall, 8 cm out, near the middle of the room.
        real += wall(.west, count: books, from: -0.15, to: 0, onWall: 0, front: 0.08)
        return moved(real, turnedDegrees: degrees)
    }

    func testTheTurnedScanReadBackFromItsFileStillDoesNotAllowPlacing() throws {
        let model = try room()
        for degrees: Float in [4, 5, 6] {
            let fresh = ScanAlignmentCheck.evaluate(samples: turnedOnOppositeHalves(degrees), geometry: model)
            XCTAssertEqual(fresh.findingKind, .serious, "\(degrees)")
            XCTAssertEqual(fresh.directions.compactMap(\.excusedWithTheWallOpposite), [false, false], "\(degrees): the pair is marked refused")
            let read = try readBack(fresh)
            XCTAssertEqual(ScanFindings.kindToday(of: read.result), .serious, "\(degrees)")
            XCTAssertFalse(ScanFindings.passesToday(read.result), "\(degrees)")
            XCTAssertFalse(read.allowsPlacement, "\(degrees)")
        }
    }

    func testAnExcusedScanReadBackFromItsFileIsStillSmall() throws {
        let fresh = ScanAlignmentCheck.evaluate(samples: clutteredAcrossX(noise: 0.02), geometry: try room())
        XCTAssertEqual(fresh.findingKind, .small)
        let read = try readBack(fresh)
        XCTAssertEqual(read.result, fresh)
        XCTAssertEqual(ScanFindings.kindToday(of: read.result), .small)
        XCTAssertTrue(read.allowsPlacement)
        XCTAssertEqual(read.result.directions.filter { $0.excusedWithTheWallOpposite == true }.count, 2)
        XCTAssertTrue(read.result.directions.allSatisfy { abs($0.turnDegrees ?? 0) < 0.5 }, "no lean")
    }

    func testBooksOnOneWallDoNotHideAFourDegreeTurn() throws {
        // Review 2 of task 125: the west wall's own samples on it include books within 10 cm, so
        // that wall alone reads well under 2 degrees. Weighted with the other walls the turn shows.
        let fresh = ScanAlignmentCheck.evaluate(samples: turnedOnOppositeHalves(4, books: 60), geometry: try room())
        let west = fresh.directions.first { RoomModelPlanes.degreesBetween($0.facingDegrees, 0) < 10 }
        XCTAssertLessThan(abs(west?.turnDegrees ?? 9), 2, "the books flatten the west wall's lean")
        XCTAssertLessThan(west?.share ?? 1, 0.5, "the west wall still fails")
        XCTAssertEqual(fresh.findingKind, .serious)
        XCTAssertFalse(fresh.passes)
    }

    func testTheLineUnderMoreCountsSides() {
        XCTAssertEqual(
            ScanRules.clutteredWallsNote(count: 3),
            "Walls on three sides couldn't be read well (glass, slats, or things in front of them, probably). It doesn't change the result."
        )
    }
}
