import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 39, point 5b: in a position check the floor is compared with the height at which
/// the check of the SCAN found it, not with the floor of the room model.
///
/// The question of a position check is "is the iPad's sense of the room still the one of the
/// scan". On the owner's glossy floor the depth sensor puts the floor 0.357 m under the floor
/// of the room model. A position check that finds it there again says that nothing moved. One
/// that finds it 0.30 m from there says that the height has moved since the scan.
final class PositionCheckFloorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func stored(_ json: String) throws -> ScanAlignmentResult {
        try JSONDecoder().decode(ScanAlignmentResult.self, from: Data(json.utf8))
    }

    /// The file of the owner's scan of the room "Example".
    private func example() throws -> ScanAlignmentResult {
        try stored(#"""
        {"agreeingCount":892,"anchorSampleCount":0,"depthSampleCount":2477,"directions":[
        {"agreeingCount":226,"facingDegrees":32.53196562052812,"isCluttered":false,"sampleCount":278},
        {"agreeingCount":222,"facingDegrees":302.53196994623914,"isCluttered":false,"sampleCount":295},
        {"agreeingCount":225,"facingDegrees":212.53196744176097,"isCluttered":false,"sampleCount":299},
        {"agreeingCount":219,"facingDegrees":122.53196812500629,"isCluttered":false,"sampleCount":262}],
        "facingNoWallCount":87,"floorFoundMeters":-0.35728025436401367,"floorOffsetMeters":0.35728025436401367,
        "floorSampleCount":97,"floorWasJudged":true,"furnitureSampleCount":126,"ignoredSampleCount":1246,
        "medianDistanceMeters":0.01950642466545105,"reason":"floorHeightDoesNotMatch","ruleVersion":2,
        "sampleCount":1134,"underFloorSampleCount":0,"verdict":"suspect","wallDirectionCount":2}
        """#)
    }

    /// The file of the owner's scan of room B: 7 samples of the floor.
    private func guest() throws -> ScanAlignmentResult {
        try stored(#"""
        {"agreeingCount":2094,"anchorSampleCount":0,"depthSampleCount":3968,"directions":[
        {"agreeingCount":214,"facingDegrees":28.9,"sampleCount":247},{"agreeingCount":581,"facingDegrees":118.9,"sampleCount":646},
        {"agreeingCount":625,"facingDegrees":208.9,"sampleCount":739},{"agreeingCount":674,"facingDegrees":298.9,"sampleCount":695}],
        "facingNoWallCount":93,"floorOffsetMeters":0.20211106538772583,"floorSampleCount":7,"furnitureSampleCount":396,
        "ignoredSampleCount":1634,"medianDistanceMeters":0.019550010561943054,"reason":"floorHeightDoesNotMatch",
        "ruleVersion":2,"sampleCount":2327,"verdict":"suspect","wallDirectionCount":2}
        """#)
    }

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    /// The wall directions of the test room are not the ones of that room, so the shares of
    /// that scan do not apply to them. What is tested here is the floor.
    private func rule(after scan: ScanAlignmentResult) -> ScanAlignmentRule {
        var rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        rule.directionShares = []
        return rule
    }

    private func walls(_ model: RoomGeometry, perWall: Int = 60) -> [ScanAlignmentSample] {
        model.surfaces.filter { $0.kind == .wall }.flatMap { wall -> [ScanAlignmentSample] in
            var inward = wall.worldNormal
            if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
            return (0..<perWall).map { index -> ScanAlignmentSample in
                let along = (Float(index % 20) + 0.5) / 20 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 20) * 0.2 - 0.3, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: inward, source: .depth, viewpoint: viewpoint)
            }
        }
    }

    private func level(_ count: Int, at height: Float, _ model: RoomGeometry) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let angle = Float(index) / Float(max(count, 1)) * 2 * .pi
            return ScanAlignmentSample(
                position: SIMD3(cos(angle) * 1.2, (model.floorY ?? 0) + height, sin(angle) * 1.2),
                normal: up, source: .depth, viewpoint: viewpoint
            )
        }
    }

    private func check(floorAt height: Float?, after scan: ScanAlignmentResult) -> ScanAlignmentResult {
        let model = classroom()
        let floor = height.map { level(40, at: $0, model) } ?? []
        return ScanAlignmentCheck.evaluate(samples: walls(model) + floor, geometry: model, rule: rule(after: scan))
    }

    private func scan(floorAt height: Float, samples: Int = 60) -> ScanAlignmentResult {
        let model = classroom()
        return ScanAlignmentCheck.evaluate(samples: walls(model) + level(samples, at: height, model), geometry: model)
    }

    // MARK: - The three cases of the ruling

    func testTheFloorOfTheExampleRoomFoundAgainWhereTheScanFoundItPasses() throws {
        let scan = try example()
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanMeters ?? 0, -0.357, accuracy: 0.001)
        let result = check(floorAt: -0.357, after: scan)
        XCTAssertTrue(result.passes)
        XCTAssertNotEqual(result.findingKind, .serious)
        XCTAssertEqual(result.floorChangeSinceScanMeters ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 2), .passed)
    }

    func testTheFloorOfTheExampleRoomFound30CentimetersFromThereIsSerious() throws {
        let scan = try example()
        for height: Float in [-0.357 + 0.30, -0.357 - 0.30] {
            let result = check(floorAt: height, after: scan)
            XCTAssertEqual(result.verdict, .suspect, "\(height)")
            XCTAssertEqual(result.reason, .floorHeightChanged, "\(height)")
            XCTAssertEqual(result.findingKind, .serious, "\(height)")
            XCTAssertFalse(result.passes, "\(height)")
            XCTAssertEqual(abs(result.floorChangeSinceScanMeters ?? 0), 0.30, accuracy: 0.001)
            XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 2), .keepSampling)
            XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 10), .failed)
        }
    }

    func testAfterAScanWithoutAJudgedFloorTheFloorSaysNothing() throws {
        let scan = try guest()
        XCTAssertNil(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanMeters)
        for height: Float in [0, -0.3, -0.6, 0.4] {
            let result = check(floorAt: height, after: scan)
            XCTAssertTrue(result.passes, "\(height)")
            XCTAssertNotEqual(result.findingKind, .serious, "\(height)")
            XCTAssertNil(result.floorChangeSinceScanMeters)
        }
        XCTAssertNil(ScanAlignmentRule.forThePositionCheck(after: nil).floorOfTheScanMeters)
    }

    // MARK: - The limit

    func testTheLimits() {
        XCTAssertEqual(ScanAlignmentConstants.positionCheckFloorLimitMeters, 0.05)
        XCTAssertEqual(ScanAlignmentConstants.positionCheckFloorLimitWhereTheFloorReadsBadlyMeters, 0.20)
    }

    func testAfterAScanWhoseFloorAgreedWithTheRoomModelTheLimitIsTheOneOfTheScan() {
        // Nothing changes for a floor that reads well: within 5 cm, as before task 39.
        let scan = scan(floorAt: 0)
        XCTAssertEqual(scan.verdict, .aligned)
        XCTAssertTrue(check(floorAt: 0.03, after: scan).passes)
        XCTAssertTrue(check(floorAt: -0.04, after: scan).passes)
        let sunk = check(floorAt: -0.10, after: scan)
        XCTAssertEqual(sunk.reason, .floorHeightChanged)
        XCTAssertFalse(sunk.passes)
        // The shift of the first field finding, in height only.
        let field = check(floorAt: -0.46, after: scan)
        XCTAssertEqual(field.findingKind, .serious)
        XCTAssertFalse(field.passes)
        let risen = check(floorAt: 0.46, after: scan)
        XCTAssertEqual(risen.findingKind, .serious)
    }

    func testAfterAScanWhoseFloorReadBadlyTheLimitIsWider() throws {
        // The two scans of that room gave 0.202 and 0.357: readings of that floor differ by
        // 0.155 m from scan to scan. So the limit is 0.20 m there.
        let scan = try example()
        XCTAssertTrue(check(floorAt: -0.357 + 0.155, after: scan).passes)
        XCTAssertTrue(check(floorAt: -0.357 - 0.19, after: scan).passes)
        XCTAssertFalse(check(floorAt: -0.357 + 0.21, after: scan).passes)
        XCTAssertFalse(check(floorAt: -0.357 - 0.21, after: scan).passes)
    }

    /// Changed with build 79: walls can't show a shift in height, so a position check that didn't
    /// see the floor doesn't pass by its walls (`FloorlessPositionCheckTests`). What it found is
    /// still the floor not judged; it weighs more here than in the check of a scan.
    func testAPositionCheckThatDoesNotSeeTheFloorDoesNotPassByItsWalls() throws {
        let result = check(floorAt: nil, after: try example())
        XCTAssertFalse(result.passes)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertNil(result.floorChangeSinceScanMeters)
        XCTAssertEqual(ScanFindings.today(of: result, wallsPass: true), [.floorNotJudged])
    }

    func testAShiftToTheSideIsSeriousWhateverTheFloorSays() throws {
        let model = classroom()
        let samples = (walls(model) + level(40, at: -0.357, model)).map {
            ScanAlignmentSample(position: $0.position + SIMD3(1.16, 0, 0), normal: $0.normal, source: .depth, viewpoint: viewpoint)
        }
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model, rule: rule(after: try example()))
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
    }

    // MARK: - Files of an earlier version

    func testAnOlderFileWithAFloorThatAgreedCountsAsAFloorAtTheHeightOfTheRoomModel() throws {
        // No floorFoundMeters, so the side of the distance is not known. Within the tolerance
        // that does not matter.
        let older = try stored(#"""
        {"agreeingCount":900,"depthSampleCount":2000,"directions":[
        {"agreeingCount":450,"facingDegrees":0,"sampleCount":500},{"agreeingCount":450,"facingDegrees":90,"sampleCount":500}],
        "floorOffsetMeters":0.012,"floorSampleCount":140,"medianDistanceMeters":0.02,"ruleVersion":2,
        "sampleCount":1000,"verdict":"aligned","wallDirectionCount":2}
        """#)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: older).floorOfTheScanMeters, 0)
    }

    func testAnOlderFileWithAFloorThatDidNotAgreeSaysNothing() throws {
        // The distance is known and its side is not: the floor cannot be compared.
        let older = try stored(#"""
        {"agreeingCount":900,"depthSampleCount":2000,"directions":[
        {"agreeingCount":450,"facingDegrees":0,"sampleCount":500},{"agreeingCount":450,"facingDegrees":90,"sampleCount":500}],
        "floorOffsetMeters":0.3,"floorSampleCount":140,"medianDistanceMeters":0.02,"reason":"floorHeightDoesNotMatch","ruleVersion":2,
        "sampleCount":1000,"verdict":"suspect","wallDirectionCount":2}
        """#)
        XCTAssertNil(ScanAlignmentRule.forThePositionCheck(after: older).floorOfTheScanMeters)
    }

    // MARK: - The check of a scan is as it was

    func testTheCheckOfAScanStillComparesWithTheRoomModel() {
        let result = scan(floorAt: -0.357, samples: 97)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertNil(result.floorChangeSinceScanMeters)
        XCTAssertNil(ScanAlignmentRule.ofToday.floorOfTheScanMeters)
    }

    func testTheNewReasonHasItsFindingAndItIsSerious() {
        XCTAssertEqual(ScanFindings.finding(for: .floorHeightChanged, wallsPass: true), .floorHeightChanged)
        XCTAssertEqual(ScanFindings.finding(for: .floorHeightChanged, wallsPass: false), .floorHeightChanged)
        XCTAssertEqual(ScanFinding.floorHeightChanged.kind, .serious)
        XCTAssertNil(ScanRules.note(for: .floorHeightChanged))
    }
}
