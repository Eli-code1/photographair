import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 91, bug 2: steps going down (or reflections in a glossy floor) were taken for the floor.
///
/// Found on the developer copy (2026-11-24 17:36): 43 samples on steps 0.42 m down were the
/// lowest level with 20 samples, so they were the floor, while 352 samples lay at the floor of
/// the room model. The floor then "disagreed", and after Continue Anyway every later position
/// check that looked at the real floor found it 0.42 m from the floor of the scan and failed.
/// Now the level at the floor of the room model is the floor whenever it has 20 samples.
final class FloorWithStepsDownTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    private func walls(_ model: RoomGeometry) -> [ScanAlignmentSample] {
        model.surfaces.filter { $0.kind == .wall }.flatMap { wall -> [ScanAlignmentSample] in
            var inward = wall.worldNormal
            if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
            return (0..<60).map { index -> ScanAlignmentSample in
                let along = (Float(index % 20) + 0.5) / 20 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 20) * 0.2 - 0.3, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: inward, source: .depth, viewpoint: viewpoint)
            }
        }
    }

    private func level(_ count: Int, at height: Float, _ model: RoomGeometry) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let angle = Float(index) / Float(max(count, 1)) * 2 * .pi
            let spread = Float(index % 5) * 0.01 - 0.02
            return ScanAlignmentSample(
                position: SIMD3(cos(angle) * 1.2, (model.floorY ?? 0) + height + spread, sin(angle) * 1.2),
                normal: up, source: .depth, viewpoint: viewpoint
            )
        }
    }

    private func scanWithStepsDown(atTheFloor floorCount: Int = 300) -> ScanAlignmentResult {
        let model = classroom()
        return ScanAlignmentCheck.evaluate(
            samples: walls(model) + level(floorCount, at: 0.01, model) + level(45, at: -0.42, model),
            geometry: model
        )
    }

    // MARK: - The check of the scan

    func testStepsGoingDownWithTheRealFloorSeenAreNotTheFloor() {
        let result = scanWithStepsDown()
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertNil(result.findingKind)
        XCTAssertTrue(result.floorWasJudged)
        XCTAssertEqual(result.floorFoundMeters ?? 1, 0.01, accuracy: 0.01)
        XCTAssertEqual(result.floorSampleCount, 300)
        XCTAssertEqual(result.underFloorSampleCount, 45, "the steps are counted under the floor")
        XCTAssertLessThanOrEqual(result.floorOffsetMeters ?? 1, ScanAlignmentConstants.floorToleranceMeters)
    }

    func testAGlossyFloorWithItsReflectionsUnderItIsTheFloor() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(
            samples: walls(model) + level(120, at: 0.0, model) + level(60, at: -0.20, model) + level(40, at: -0.36, model),
            geometry: model
        )
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.floorFoundMeters ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(result.underFloorSampleCount, 100)
    }

    func testTheLowestLevelIsStillTheFloorWhenTooLittleLiesAtTheFloorOfTheModel() {
        // Only 19 samples at the floor of the room model: the lower level is the floor, as
        // before, and it does not agree.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(
            samples: walls(model) + level(19, at: 0.0, model) + level(45, at: -0.42, model),
            geometry: model
        )
        XCTAssertEqual(result.floorFoundMeters ?? 0, -0.42, accuracy: 0.02)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
    }

    func testTheCaptureScreenCountsTheLowestLevelAsBefore() {
        // Without a room model the capture screen has no floor height to look for.
        let model = classroom()
        let coverage = ScanCoverage.of(level(300, at: 0.01, model) + level(45, at: -0.42, model))
        XCTAssertEqual(coverage.floorSampleCount, 45)
    }

    // MARK: - The position checks that follow

    private func positionCheck(after scan: ScanAlignmentResult, floor: [(count: Int, height: Float)]) -> ScanAlignmentResult {
        let model = classroom()
        var rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        rule.directionShares = []
        let samples = walls(model) + floor.flatMap { level($0.count, at: $0.height, model) }
        return ScanAlignmentCheck.evaluate(samples: samples, geometry: model, rule: rule)
    }

    func testALaterPositionCheckAtTheRealFloorPasses() {
        let scan = scanWithStepsDown()
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanMeters ?? 1, 0.01, accuracy: 0.01)
        let later = positionCheck(after: scan, floor: [(40, 0.01)])
        XCTAssertTrue(later.passes)
        XCTAssertEqual(later.floorMovedSinceTheScan, false)
        XCTAssertEqual(FrameVerificationRules.step(result: later, elapsedSeconds: 2), .passed)
    }

    func testALaterPositionCheckThatAlsoSeesTheStepsPasses() {
        // The scan saw the steps under its floor, so the position check may see them too.
        let scan = scanWithStepsDown()
        XCTAssertTrue(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanHasALevelUnderIt)
        let later = positionCheck(after: scan, floor: [(40, 0.01), (30, -0.42)])
        XCTAssertTrue(later.passes)
        XCTAssertEqual(later.floorChangeSinceScanMeters ?? 1, 0, accuracy: 0.02)
    }

    func testAFrameThatRoseIsStillFoundInARoomWithoutALowerLevel() {
        // A plain room. Later the real floor reads 0.45 m lower, so the frame rose, and a seat
        // lands at the height of the floor of the scan. The lowest level decides, as before.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: walls(model) + level(300, at: 0.01, model), geometry: model)
        XCTAssertFalse(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanHasALevelUnderIt)
        let later = positionCheck(after: scan, floor: [(40, 0.01), (40, -0.45)])
        XCTAssertFalse(later.passes)
        XCTAssertEqual(later.reason, .floorHeightChanged)
    }

    func testAFileThatTookTheStepsForTheFloorHasItsFloorAtTheFloorOfTheModel() {
        // As build 96 stored the developer copy's scan: found 0.423 m under the floor of the
        // room model from 43 samples, with 352 at the floor of the room model.
        var stored = scanWithStepsDown()
        stored.floorFoundMeters = -0.423
        stored.floorOffsetMeters = 0.423
        stored.floorSampleCount = 43
        stored.underFloorSampleCount = 0
        stored.samplesAtModelFloorCount = 352
        stored.verdict = .suspect
        stored.reason = .floorHeightDoesNotMatch
        XCTAssertTrue(ScanAlignmentCheck.floorWasTakenFromALevelUnderIt(stored))
        let rule = ScanAlignmentRule.forThePositionCheck(after: stored)
        XCTAssertEqual(rule.floorOfTheScanMeters, 0)
        XCTAssertTrue(rule.floorOfTheScanHasALevelUnderIt)
        XCTAssertEqual(positionCheck(after: stored, floor: [(40, 0.01)]).passes, true)
        XCTAssertEqual(ScanFindings.today(of: stored), [], "nothing is found today")
        XCTAssertTrue(ScanFindings.passesToday(stored))
        XCTAssertTrue(ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: stored).allowsPlacement)

        // A glossy floor stored without samples at the floor of the room model stays where it was.
        stored.samplesAtModelFloorCount = 3
        XCTAssertFalse(ScanAlignmentCheck.floorWasTakenFromALevelUnderIt(stored))
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: stored).floorOfTheScanMeters ?? 0, -0.423, accuracy: 0.001)
    }
    // MARK: - Review of task 91, finding 6: the level at the floor needs as many samples as what lies under it

    func testASmallLevelAtTheModelFloorOverAMuchLargerRealFloorIsNotTheFloor() {
        // A room model whose floor is too high by the height of something flat: 25 samples on it, 300 on the real floor.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(25, at: 0.0, model) + level(300, at: -0.45, model), geometry: model)
        XCTAssertEqual(result.floorFoundMeters ?? 0, -0.45, accuracy: 0.03)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
    }

    func testAPositionCheckAfterAPlainScanWithScatteredNoiseUnderItsFloorKeepsTheLowestLevel() {
        // 30 stray points under a floor of 300 is an ordinary scan: no level under the floor, so a frame that dropped by
        // a seat's height can't find the seat at the floor of the scan.
        let model = classroom()
        let noise = (0..<30).map { index -> ScanAlignmentSample in
            ScanAlignmentSample(position: SIMD3(Float(index) * 0.05 - 0.7, (model.floorY ?? 0) - 0.15 - Float(index) * 0.02, 0.4), normal: up, source: .depth, viewpoint: viewpoint)
        }
        let scan = ScanAlignmentCheck.evaluate(samples: walls(model) + level(300, at: 0.01, model) + noise, geometry: model)
        XCTAssertFalse(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanHasALevelUnderIt)
        XCTAssertNotEqual(scan.floorHasALevelUnderIt, true)
    }

    func testAStoredFloorFromALevelUnderItCountsOnlyWhenTheModelFloorHadMoreSamples() {
        var stored = scanWithStepsDown()
        stored.floorFoundMeters = -0.423
        stored.floorOffsetMeters = 0.423
        stored.floorSampleCount = 400
        stored.samplesAtModelFloorCount = 25
        XCTAssertFalse(ScanAlignmentCheck.floorWasTakenFromALevelUnderIt(stored))
    }

    func testTheScanSaysWhenItsFloorHasALevelUnderIt() {
        XCTAssertEqual(scanWithStepsDown().floorHasALevelUnderIt, true)
    }
}
