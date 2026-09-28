import XCTest
import simd
@testable import IndoorAirMapperCore

/// The wall test judges every direction of walls by itself. A frame that is shifted along one
/// pair of walls keeps the samples of that pair on their walls, so in a rectangular room half
/// of all wall samples still agree. Counted together they would hide the shift.
final class ScanAlignmentDirectionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    private func geometry() -> RoomGeometry {
        DemoClassroom.make(now: now).geometry
    }

    private func samples(on walls: [RoomSurface], perWall: Int = 6) -> [ScanAlignmentSample] {
        walls.flatMap { wall -> [ScanAlignmentSample] in
            let matrix = wall.transform.simdMatrix
            return (0..<perWall).map { index -> ScanAlignmentSample in
                let along = (Float(index) + 0.5) / Float(perWall) * 1.2 - 0.6
                let world = matrix * SIMD4<Float>(along * wall.dimensions.x / 2, 0, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: wall.worldNormal)
            }
        }
    }

    private func floorSamples(_ geometry: RoomGeometry) -> [ScanAlignmentSample] {
        let floorY = geometry.floorY ?? 0
        return (0..<12).map { index in
            let angle = Float(index) / 12 * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(cos(angle), floorY, sin(angle)), normal: up)
        }
    }

    private func walls(_ geometry: RoomGeometry) -> [RoomSurface] {
        geometry.surfaces.filter { $0.kind == .wall }
    }

    /// Walls whose normal is parallel to the given wall's normal.
    private func walls(_ geometry: RoomGeometry, parallelTo wall: RoomSurface) -> [RoomSurface] {
        walls(geometry).filter { abs(simd_dot($0.worldNormal, wall.worldNormal)) > 0.9 }
    }

    private func shifted(_ samples: [ScanAlignmentSample], by shift: SIMD3<Float>) -> [ScanAlignmentSample] {
        samples.map { ScanAlignmentSample(position: $0.position + shift, normal: $0.normal) }
    }

    func testAShiftAlongEitherPairOfWallsIsSuspect() throws {
        let model = geometry()
        let first = try XCTUnwrap(walls(model).first)
        let all = samples(on: walls(model)) + floorSamples(model)
        let alongFirst = SIMD3<Float>(first.worldNormal.x, 0, first.worldNormal.z)
        let acrossFirst = SIMD3<Float>(-first.worldNormal.z, 0, first.worldNormal.x)

        for direction in [alongFirst, acrossFirst, -alongFirst, -acrossFirst] {
            let moved: [ScanAlignmentSample] = shifted(all, by: direction * 0.5)
            let result = ScanAlignmentCheck.evaluate(samples: moved, geometry: model)
            XCTAssertEqual(result.verdict, .suspect, "shift \(direction)")
            XCTAssertEqual(result.reason, .wallsDoNotMatch)
            // Counted together, half of the samples still agree.
            XCTAssertGreaterThanOrEqual(Double(result.agreeingCount), Double(result.sampleCount) * 0.4)
        }
    }

    func testWallsOfOneDirectionOnlyCannotConfirmThePosition() throws {
        let model = geometry()
        let first = try XCTUnwrap(walls(model).first)
        let onePair = samples(on: walls(model, parallelTo: first), perWall: 10)

        let result = ScanAlignmentCheck.evaluate(samples: onePair + floorSamples(model), geometry: model)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewWallDirections)
        XCTAssertEqual(result.wallDirectionCount, 1)
    }

    func testAShiftAlongTheOnlyPairThatWasSeenIsNotCalledAligned() throws {
        // This is the case the rule above exists for: nothing that was seen can show the shift.
        let model = geometry()
        let first = try XCTUnwrap(walls(model).first)
        let onePair = samples(on: walls(model, parallelTo: first), perWall: 10)
        let along = SIMD3<Float>(-first.worldNormal.z, 0, first.worldNormal.x) * 0.5

        let all: [ScanAlignmentSample] = shifted(onePair + floorSamples(model), by: along)
        let result = ScanAlignmentCheck.evaluate(samples: all, geometry: model)

        XCTAssertNotEqual(result.verdict, .aligned)
    }

    func testTwoDirectionsAreCounted() {
        let model = geometry()
        let result = ScanAlignmentCheck.evaluate(samples: samples(on: walls(model)) + floorSamples(model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.wallDirectionCount, 2)
    }

    func testADirectionWithFewSamplesIsNotJudged() throws {
        // Three samples on furniture in front of a wall must not make a good scan suspect.
        let model = geometry()
        let first = try XCTUnwrap(walls(model).first)
        let inFront = (0..<(ScanAlignmentConstants.minimumSamplesPerDirection - 1)).map { _ in
            ScanAlignmentSample(position: first.transform.position + first.worldNormal * 0.6, normal: first.worldNormal)
        }
        let others = walls(model).filter { abs(simd_dot($0.worldNormal, first.worldNormal)) < 0.5 }

        let all: [ScanAlignmentSample] = samples(on: others, perWall: 10) + inFront + floorSamples(model)
        let result = ScanAlignmentCheck.evaluate(samples: all, geometry: model)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewWallDirections)
    }

    func testThingsInFrontOfAWallDoNotMakeAGoodScanSuspectWhileMostSamplesLieOnTheWalls() throws {
        // Things that are not in the room model: 4 of 10 samples of every wall.
        let model = geometry()
        let onWalls = samples(on: walls(model), perWall: 6)
        var inFront: [ScanAlignmentSample] = []
        for wall in walls(model) {
            let position: SIMD3<Float> = wall.transform.position + wall.worldNormal * 0.5
            inFront += Array(repeating: ScanAlignmentSample(position: position, normal: wall.worldNormal), count: 4)
        }
        let all: [ScanAlignmentSample] = onWalls + inFront + floorSamples(model)
        let result = ScanAlignmentCheck.evaluate(samples: all, geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testWhenMostSamplesOfADirectionLieInFrontOfItsWallsTheScanIsSuspect() throws {
        let model = geometry()
        let onWalls = samples(on: walls(model), perWall: 4)
        var inFront: [ScanAlignmentSample] = []
        for wall in walls(model) {
            let position: SIMD3<Float> = wall.transform.position + wall.worldNormal * 0.5
            inFront += Array(repeating: ScanAlignmentSample(position: position, normal: wall.worldNormal), count: 8)
        }
        let all: [ScanAlignmentSample] = onWalls + inFront + floorSamples(model)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: all, geometry: model).verdict, .suspect)
    }

    func testOlderResultsDecodeWithoutTheDirectionCount() throws {
        let json = Data(#"{"sampleCount":60,"agreeingCount":30,"verdict":"aligned"}"#.utf8)
        let result = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)
        XCTAssertEqual(result.wallDirectionCount, 0)
    }

    func testConstants() {
        XCTAssertEqual(ScanAlignmentConstants.minimumSamplesPerDirection, 4)
        XCTAssertEqual(ScanAlignmentConstants.minimumAgreeingPerDirection, 2)
        XCTAssertEqual(ScanAlignmentConstants.minimumWallDirections, 2)
        XCTAssertEqual(ScanAlignmentConstants.parallelNormalLimitDegrees, 30)
    }
}
