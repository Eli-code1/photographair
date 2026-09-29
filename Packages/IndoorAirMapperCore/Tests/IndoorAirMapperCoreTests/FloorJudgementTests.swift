import XCTest
import simd
@testable import IndoorAirMapperCore

/// The floor is judged only when it was seen.
///
/// From the owner's scan of the room "Guest": every wall direction had 0.85 to 0.97 of its
/// samples on the walls, and the scan was called suspect because the floor seemed to lie 0.20 m
/// from the floor of the room model. That was judged from 7 samples.
final class FloorJudgementTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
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

    /// Level samples `height` above the floor of the model.
    private func level(_ count: Int, at height: Float, _ model: RoomGeometry) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let angle = Float(index) / Float(max(count, 1)) * 2 * .pi
            let jitter = Float(index % 5) * 0.004
            return ScanAlignmentSample(
                position: SIMD3(cos(angle) * 1.2, (model.floorY ?? 0) + height + jitter, sin(angle) * 1.2),
                normal: up, source: .depth, viewpoint: viewpoint
            )
        }
    }

    // MARK: - The owner's numbers

    func testSevenSamplesAreNoFloorToJudgeBy() {
        // 7 samples 0.20 m above the floor of the model, and nothing else that faces up.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(7, at: 0.2, model), geometry: model)

        XCTAssertEqual(result.verdict, .aligned, "the verdict comes from the walls")
        XCTAssertNil(result.reason)
        XCTAssertFalse(result.floorWasJudged)
        XCTAssertNil(result.floorOffsetMeters)
        XCTAssertEqual(result.floorSampleCount, 7)
    }

    func testSevenLowPointsUnderAFloorThatWasSeenDoNotStandForTheFloor() {
        // The other reading of his 7 samples: points under the floor, as a glossy floor or
        // the edge of the range of the sensor gives them, and the floor itself seen well.
        let model = classroom()
        let seen = walls(model) + level(9, at: -0.2, model) + level(300, at: 0, model) + level(80, at: 0.74, model)
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)

        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertTrue(result.floorWasJudged)
        XCTAssertEqual(result.floorOffsetMeters ?? 1, 0.01, accuracy: 0.011)
        XCTAssertEqual(result.floorSampleCount, 300)
    }

    // MARK: - When the floor is judged

    func testTwentySamplesAreEnough() {
        let model = classroom()
        XCTAssertEqual(ScanAlignmentConstants.minimumFloorSampleCount, 20)
        XCTAssertEqual(FrameCorrectionConstants.minimumFloorSamples, ScanAlignmentConstants.minimumFloorSampleCount)
        let nineteen = ScanAlignmentCheck.evaluate(samples: walls(model) + level(19, at: 0, model), geometry: model)
        XCTAssertFalse(nineteen.floorWasJudged)
        XCTAssertEqual(nineteen.verdict, .aligned)
        let twenty = ScanAlignmentCheck.evaluate(samples: walls(model) + level(20, at: 0, model), geometry: model)
        XCTAssertTrue(twenty.floorWasJudged)
        XCTAssertEqual(twenty.verdict, .aligned)
    }

    func testAFloorThatLiesUnderTheFloorOfTheModelIsSuspect() {
        // Nothing real lies under the floor. 40 samples 0.20 m under it say that the frame or
        // the model is off in height.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(40, at: -0.2, model), geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
        XCTAssertTrue(result.floorWasJudged)
        XCTAssertEqual(result.floorOffsetMeters ?? 0, 0.2, accuracy: 0.02)
    }

    func testATableWithoutTheFloorIsNoFloor() {
        // 60 samples on a table top and none on the floor. What lies above the floor of the
        // model can be furniture. It says nothing about the floor.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(60, at: 0.74, model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertFalse(result.floorWasJudged)
        XCTAssertNil(result.floorOffsetMeters)
    }

    func testTheTableDoesNotCountWhileTheFloorIsSeen() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(40, at: 0, model) + level(400, at: 0.74, model), geometry: model)
        XCTAssertTrue(result.floorWasJudged)
        XCTAssertEqual(result.floorSampleCount, 40)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testManyPointsUnderTheFloorThatFormNoLevelAreNoFloor() {
        // 30 points scattered over a meter under the floor are no surface.
        let model = classroom()
        let scattered = (0..<30).map { index in
            ScanAlignmentSample(position: SIMD3(Float(index) * 0.05, (model.floorY ?? 0) - 0.15 - Float(index) * 0.03, 0), normal: up, source: .depth, viewpoint: viewpoint)
        }
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + scattered + level(200, at: 0, model), geometry: model)
        XCTAssertFalse(result.floorWasJudged, "too much lies under what would be the floor")
        XCTAssertEqual(result.verdict, .aligned)
    }

    // MARK: - The position check needs the floor

    func testThePositionCheckDoesNotPassWithoutTheFloor() {
        // After an interruption the frame can be off in height: in the field it was 0.46 m.
        // Walls cannot show that. So the position check asks for the floor.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: walls(model) + level(40, at: 0, model), geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        XCTAssertTrue(rule.needsTheFloor)
        XCTAssertFalse(ScanAlignmentRule.ofToday.needsTheFloor)
        XCTAssertTrue(ScanAlignmentRule.forThePositionCheck(after: nil).needsTheFloor)

        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(7, at: 0, model), geometry: model, rule: rule)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewFloorSamples)
        XCTAssertFalse(result.floorWasJudged)
    }

    /// Changed with task 39. The floor of a position check is compared with where the check
    /// of the scan found it. So the test has a scan now, and the reason says that the floor
    /// has moved since. Without a scan to compare with, the floor says nothing
    /// (`PositionCheckFloorTests`).
    func testThePositionCheckFailsWhenTheFrameSankBy46Centimeters() {
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: walls(model) + level(60, at: 0, model), geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let sunk = (walls(model) + level(60, at: 0, model)).map {
            ScanAlignmentSample(position: $0.position + SIMD3(0, -0.46, 0), normal: $0.normal, source: .depth, viewpoint: viewpoint)
        }
        let result = ScanAlignmentCheck.evaluate(samples: sunk, geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightChanged)
        XCTAssertFalse(result.passes)
    }

    func testThePositionCheckFailsWhenTheFrameRoseBy46Centimeters() {
        // The floor then seems to lie above the floor of the model, where furniture could be.
        // In a position check the user is asked to point at the floor, so the lowest level
        // is taken for it, as before.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: walls(model) + level(60, at: 0, model), geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let risen = (walls(model) + level(60, at: 0, model)).map {
            ScanAlignmentSample(position: $0.position + SIMD3(0, 0.46, 0), normal: $0.normal, source: .depth, viewpoint: viewpoint)
        }
        let result = ScanAlignmentCheck.evaluate(samples: risen, geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightChanged)
        XCTAssertFalse(result.passes)
    }

    // MARK: - One count for the capture screen and the check

    func testTheCaptureScreenAndTheCheckCountTheSameFloorSamples() {
        let model = classroom()
        let sets: [[ScanAlignmentSample]] = [
            level(7, at: 0.2, model),
            level(9, at: -0.2, model) + level(300, at: 0, model) + level(80, at: 0.74, model),
            level(19, at: 0, model),
            level(40, at: 0, model) + level(400, at: 0.74, model),
            [],
        ]
        for floor in sets {
            let samples = walls(model) + floor
            let check = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)
            let capture = ScanCoverage.of(samples)
            XCTAssertEqual(capture.floorSampleCount, check.floorSampleCount)
        }
    }

    func testTheCaptureScreenAsksForTheFloorUntilTwentySamplesOfItWereSeen() {
        let model = classroom()
        XCTAssertFalse(ScanCoverage.of(walls(model) + level(7, at: 0.2, model)).hasEnoughFloor)
        XCTAssertFalse(ScanCoverage.of(walls(model) + level(19, at: 0, model)).hasEnoughFloor)
        XCTAssertTrue(ScanCoverage.of(walls(model) + level(20, at: 0, model)).hasEnoughFloor)
        let problems = ScanCaptureAdvice.problems(
            tracking: .normal, secondsTrackingNotNormal: 0,
            coverage: ScanCoverage.of(walls(model) + level(7, at: 0.2, model)), elapsedSeconds: 60
        )
        XCTAssertEqual(problems, [.floorMissing])
    }

    // MARK: - The file

    func testOlderFilesSayThatTheFloorWasJudgedWhenTheyHaveAnOffset() throws {
        let judged = Data(#"{"sampleCount":60,"agreeingCount":50,"verdict":"suspect","floorSampleCount":7,"floorOffsetMeters":0.202}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(ScanAlignmentResult.self, from: judged).floorWasJudged)
        let not = Data(#"{"sampleCount":60,"agreeingCount":50,"verdict":"aligned"}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(ScanAlignmentResult.self, from: not).floorWasJudged)
    }

    func testTheFieldIsWrittenToTheFile() throws {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(7, at: 0.2, model), geometry: model)
        let text = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertTrue(text.contains("\"floorWasJudged\":false"), text)
    }

    func testTheScanOfTheGuestRoomAsItsFileHasIt() throws {
        // His file: suspect for the floor, judged from 7 samples. The verdict of a file is
        // never made better. What the rule of today says about its numbers: the walls agree,
        // and 7 samples are no floor to judge by.
        let json = Data(#"""
        {"agreeingCount":2094,"anchorSampleCount":0,"depthSampleCount":3968,"directions":[
        {"agreeingCount":214,"facingDegrees":28.9,"sampleCount":247},{"agreeingCount":581,"facingDegrees":118.9,"sampleCount":646},
        {"agreeingCount":625,"facingDegrees":208.9,"sampleCount":739},{"agreeingCount":674,"facingDegrees":298.9,"sampleCount":695}],
        "facingNoWallCount":93,"floorOffsetMeters":0.20211106538772583,"floorSampleCount":7,"furnitureSampleCount":396,
        "ignoredSampleCount":1634,"medianDistanceMeters":0.019550010561943054,"reason":"floorHeightDoesNotMatch",
        "ruleVersion":2,"sampleCount":2327,"verdict":"suspect","wallDirectionCount":2}
        """#.utf8)
        let stored = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: stored), .suspect)
        XCTAssertTrue(ScanAlignmentCheck.directionsPass(stored.directions, by: .ofToday))
        XCTAssertFalse(ScanAlignmentCheck.floorCountsToday(stored))
    }
}
