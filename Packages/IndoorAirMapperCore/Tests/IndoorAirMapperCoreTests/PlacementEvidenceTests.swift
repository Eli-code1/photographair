import XCTest
import simd
@testable import IndoorAirMapperCore

/// Build 78, the review of the placing path: what counts as a real failure of a position check.
/// Every case goes through the real check, so the reason is the one `combined` reports.
final class PlacementEvidenceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    private var room: RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        geometry.surfaces.removeAll { $0.kind == .door || $0.kind == .window }
        return geometry
    }

    private var floorY: Float { room.floorY ?? 0 }
    private var walls: [RoomSurface] { room.surfaces.filter { $0.kind == .wall } }

    /// Someone standing in the middle of the room.
    private func standing(_ extraHeight: Float = 0) -> SIMD3<Float> { SIMD3(0, floorY + 1.3 + extraHeight, 0) }

    private func samples(on wall: RoomSurface, moved: SIMD3<Float> = .zero, viewpoint: SIMD3<Float>) -> [ScanAlignmentSample] {
        let matrix = wall.transform.simdMatrix
        return (0..<20).flatMap { (index: Int) -> [ScanAlignmentSample] in
            let along = (Float(index) + 0.5) / 20 * 1.8 - 0.9
            return [Float(-0.3), 0.3].map { upward in
                let world = matrix * SIMD4<Float>(along * wall.dimensions.x / 2, upward * wall.dimensions.y, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z) + moved, normal: wall.worldNormal, viewpoint: viewpoint)
            }
        }
    }

    private func level(atHeight height: Float, viewpoint: SIMD3<Float>) -> [ScanAlignmentSample] {
        (0..<30).map { index in
            let angle = Float(index) / 30 * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(cos(angle) * 0.8, floorY + height, sin(angle) * 0.8), normal: up, viewpoint: viewpoint)
        }
    }

    /// The check of a scan that saw the room as it is.
    private var scan: ScanAlignmentResult {
        let all = walls.flatMap { samples(on: $0, viewpoint: standing()) } + level(atHeight: 0, viewpoint: standing())
        return ScanAlignmentCheck.evaluate(samples: all, geometry: room)
    }

    private func positionCheck(_ samples: [ScanAlignmentSample]) -> ScanAlignmentResult {
        ScanAlignmentCheck.evaluate(samples: samples, geometry: room, rule: .forThePositionCheck(after: scan))
    }

    private func outcome(_ result: ScanAlignmentResult) -> FrameVerificationOutcome {
        FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result)
    }

    func testTheRoomOfTheseTestsPassesWhenNothingMoved() {
        XCTAssertTrue(scan.passes)
        let all = walls.flatMap { samples(on: $0, viewpoint: standing()) } + level(atHeight: 0, viewpoint: standing())
        XCTAssertTrue(positionCheck(all).passes)
    }

    /// The field failure: the frame 0.46 m too low (the code reads that as a floor at -0.46, see
    /// PositionCheckFloorTests) and to the side. Walls come first in `combined`, so the reason
    /// doesn't say what the floor did.
    func testAFloorThatWentDownCountsWhateverTheReasonIs() throws {
        let wall = try XCTUnwrap(walls.first)
        let result = positionCheck(samples(on: wall, moved: wall.worldNormal * 0.5, viewpoint: standing(-0.46)) + level(atHeight: -0.46, viewpoint: standing(-0.46)))
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(result.wallDirectionCount, 1)
        XCTAssertEqual(outcome(result), .failed)
    }

    /// Facing walls are one direction on the floor plan. A desk can't produce this.
    func testTwoFacingWallsThatBothDisagreeAreARealFailure() throws {
        let first = try XCTUnwrap(walls.first)
        let opposite = try XCTUnwrap(walls.first { simd_dot($0.worldNormal, first.worldNormal) < -0.9 })
        let shift = first.worldNormal * 0.6
        let result = positionCheck(samples(on: first, moved: shift, viewpoint: standing()) + samples(on: opposite, moved: shift, viewpoint: standing()))
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(result.wallDirectionCount, 1)
        XCTAssertEqual(outcome(result), .failed)
    }

    func testAFrameTurnedWhileLookingAtSeveralWallsIsARealFailure() {
        for degrees: Float in [30, 45, 60] {
            let rotation = simd_quatf(angle: degrees * .pi / 180, axis: up)
            let all = walls.flatMap { samples(on: $0, viewpoint: standing()) }.map {
                ScanAlignmentSample(position: rotation.act($0.position), normal: $0.normal.map { rotation.act($0) }, viewpoint: $0.viewpoint)
            }
            let result = positionCheck(all)
            XCTAssertFalse(result.passes, "\(degrees)")
            XCTAssertEqual(outcome(result), .failed, "\(degrees) degrees, reason \(result.reason?.rawValue ?? "none") directions \(result.directions.count)")
        }
    }

    func testAFloorASmallRiseAboveWhereItWasIsNoDesk() throws {
        let wall = try XCTUnwrap(walls.first)
        let close = standing(-0.7)
        let result = positionCheck(samples(on: wall, viewpoint: close) + level(atHeight: 0.06, viewpoint: close))
        XCTAssertEqual(result.reason, .floorHeightChanged)
        XCTAssertEqual(outcome(result), .failed, "6 cm is no piece of furniture")
    }

    /// The frame rose by as much as a low table: the camera rose with it, so the floor lies as far
    /// under the camera as a floor does for someone standing.
    func testARiseSeenFromStandingHeightIsARealFailure() throws {
        let wall = try XCTUnwrap(walls.first)
        let result = positionCheck(samples(on: wall, viewpoint: standing(0.46)) + level(atHeight: 0.46, viewpoint: standing(0.46)))
        XCTAssertEqual(result.reason, .floorHeightChanged)
        XCTAssertEqual(outcome(result), .failed)
    }

    /// Someone at a desk: a monitor up close and the desk top within reach, nothing else.
    func testADeskIsNoRealFailure() throws {
        let wall = try XCTUnwrap(walls.first)
        let result = positionCheck(samples(on: wall, moved: wall.worldNormal * 1.2, viewpoint: standing()) + level(atHeight: 0.72, viewpoint: standing()))
        XCTAssertEqual(outcome(result), .sawTooLittleButItDisagrees, "reason \(result.reason?.rawValue ?? "none")")
    }

    func testAMonitorAloneSeenUpCloseDisagreesWithoutBeingARealFailure() throws {
        let wall = try XCTUnwrap(walls.first)
        let result = positionCheck(samples(on: wall, moved: wall.worldNormal * 1.2, viewpoint: standing()))
        XCTAssertEqual(outcome(result), .sawTooLittleButItDisagrees)
    }

    func testTooFewSamplesAreJustTooLittle() throws {
        let wall = try XCTUnwrap(walls.first)
        let result = positionCheck(Array(samples(on: wall, viewpoint: standing()).prefix(3)))
        XCTAssertEqual(result.reason, .tooFewWallSamples)
        XCTAssertEqual(outcome(result), .sawTooLittle)
    }

    func testWallsThatAgreeOnOneSideAreJustTooLittle() throws {
        let wall = try XCTUnwrap(walls.first)
        let result = positionCheck(samples(on: wall, viewpoint: standing()) + level(atHeight: 0, viewpoint: standing()))
        XCTAssertEqual(result.reason, .tooFewWallDirections)
        XCTAssertEqual(outcome(result), .sawTooLittle)
    }

    func testANoDepthAttemptStaysCouldNotRun() {
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 0, result: positionCheck([])), .couldNotRun)
    }

    /// The numbers the rule reads, also in the file of a check (docs/EXPORT-FORMAT.md).
    func testTheCheckCountsUprightFacingsAndTheFloorUnderTheCamera() throws {
        let wall = try XCTUnwrap(walls.first)
        let opposite = try XCTUnwrap(walls.first { simd_dot($0.worldNormal, wall.worldNormal) < -0.9 })
        let result = positionCheck(samples(on: wall, viewpoint: standing()) + samples(on: opposite, viewpoint: standing()) + level(atHeight: 0.72, viewpoint: standing()))
        XCTAssertEqual(result.uprightFacingsSeen, 2)
        XCTAssertEqual(result.floorMovedSinceTheScan, true)
        XCTAssertEqual(try XCTUnwrap(result.floorLevelBelowCameraMeters), 0.58, accuracy: 0.01)
        let coded = try JSONDecoder().decode(ScanAlignmentResult.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(coded.uprightFacingsSeen, 2)
        XCTAssertEqual(coded.floorMovedSinceTheScan, true)
    }
}
