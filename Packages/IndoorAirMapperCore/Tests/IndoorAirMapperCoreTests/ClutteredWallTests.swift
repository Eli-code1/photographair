import XCTest
import simd
@testable import IndoorAirMapperCore

/// One wall direction that fails is clutter when the wall opposite agrees.
///
/// From the owner's scan of the room "Bath": the four wall directions had 0.90, 0.79, 0.29,
/// and 0.98 of their samples on the walls. The scan was called suspect for the one with 0.29.
/// The wall opposite to it had 0.90. A frame that is shifted along one axis moves BOTH walls
/// across that axis off the room model, and a frame that is turned moves all of them. One wall
/// alone is a wall with things in front of it.
final class ClutteredWallTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    private func walls(_ model: RoomGeometry) -> [RoomSurface] {
        model.surfaces.filter { $0.kind == .wall }
    }

    private func inward(_ wall: RoomSurface) -> SIMD3<Float> {
        var normal = wall.worldNormal
        if simd_dot(normal, viewpoint - wall.transform.position) < 0 { normal = -normal }
        return normal
    }

    private func isEast(_ wall: RoomSurface) -> Bool { wall.transform.position.x > 1 }
    private func isWest(_ wall: RoomSurface) -> Bool { wall.transform.position.x < -1 }
    private func isNorth(_ wall: RoomSurface) -> Bool { wall.transform.position.z > 1 }

    /// `count` samples of every wall, `share(wall)` of 100 of them on the wall, the others
    /// on things 0.35 m in front of it.
    private func room(_ model: RoomGeometry, count: (RoomSurface) -> Int = { _ in 100 }, onWall share: (RoomSurface) -> Int) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        for wall in walls(model) {
            let facing = inward(wall)
            let onWall = share(wall)
            for index in 0..<count(wall) {
                let along = (Float(index % 25) + 0.5) / 25 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 25 % 4) * 0.2 - 0.3, 0, 1)
                let isOnWall = (index * 37) % 100 < onWall
                let position = SIMD3<Float>(world.x, world.y, world.z) + facing * (isOnWall ? 0 : 0.35)
                samples.append(ScanAlignmentSample(position: position, normal: facing, source: .depth, viewpoint: viewpoint))
            }
        }
        for index in 0..<40 {
            let angle = Float(index) / 40 * 2 * .pi
            samples.append(ScanAlignmentSample(position: SIMD3(cos(angle), model.floorY ?? 0, sin(angle)), normal: up, source: .depth, viewpoint: viewpoint))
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

    private func share(_ direction: ScanAlignmentDirection) -> Double {
        direction.share ?? 0
    }

    // MARK: - The owner's numbers

    /// The shares of the scan of "Bath", on the walls of the test room: east 0.90, north 0.79,
    /// west 0.29, south 0.98, with the numbers of samples the scan had.
    private func bath(_ model: RoomGeometry) -> [ScanAlignmentSample] {
        room(model, count: { wall in
            if self.isEast(wall) { return 184 }
            if self.isNorth(wall) { return 282 }
            return self.isWest(wall) ? 277 : 241
        }, onWall: { wall in
            if self.isEast(wall) { return 90 }
            if self.isNorth(wall) { return 79 }
            return self.isWest(wall) ? 29 : 98
        })
    }

    func testTheScanOfTheBathIsAligned() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: bath(model), geometry: model)

        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.directions.count, 4)
        let cluttered = result.directions.filter(\.isCluttered)
        XCTAssertEqual(cluttered.count, 1)
        XCTAssertEqual(share(cluttered[0]), 0.29, accuracy: 0.01)
        XCTAssertEqual(result.clutteredDirections.count, 1)
        // The wall opposite to it is 180 degrees from it.
        let opposite = result.directions.first { abs(self.share($0) - 0.90) < 0.01 }
        let apart = abs((opposite?.facingDegrees ?? 0) - cluttered[0].facingDegrees)
        XCTAssertEqual(apart, 180, accuracy: 1)
    }

    func testTheNumbersOfTheFileOfTheBathAreAlignedByTheRuleOfToday() throws {
        // The file as it is on his iPad, without the ID of the room.
        let json = Data(#"""
        {"agreeingCount":706,"anchorSampleCount":0,"depthSampleCount":1809,"directions":[
        {"agreeingCount":166,"facingDegrees":66.44110228340591,"sampleCount":184},
        {"agreeingCount":224,"facingDegrees":156.44111161807325,"sampleCount":282},
        {"agreeingCount":80,"facingDegrees":246.44111093482792,"sampleCount":277},
        {"agreeingCount":236,"facingDegrees":336.4411134393061,"sampleCount":241}],
        "facingNoWallCount":45,"floorOffsetMeters":0.007873773574829102,"floorSampleCount":218,
        "furnitureSampleCount":108,"ignoredSampleCount":607,"medianDistanceMeters":0.019818216562271118,
        "reason":"wallsDoNotMatch","ruleVersion":2,"sampleCount":984,"verdict":"suspect","wallDirectionCount":2}
        """#.utf8)
        let stored = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)
        let judged = ScanAlignmentCheck.directionsJudged(stored.directions, by: .ofToday)
        XCTAssertEqual(judged.filter(\.isCluttered).map { Int($0.facingDegrees.rounded()) }, [246])
        XCTAssertTrue(ScanAlignmentCheck.directionsPass(stored.directions, by: .ofToday))
        // What the scan was called stays what it was called. A verdict is never made better.
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: stored), .suspect)
    }

    // MARK: - What is still suspect

    func testAShiftAlongXInACleanRoomIsStillSuspect() {
        // Both walls across x fail.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: moved(room(model) { _ in 95 }, by: SIMD3(0.35, 0, 0)), geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(result.directions.filter(\.isCluttered).count, 0)
    }

    func testATurnOfTenDegreesIsStillSuspect() {
        let model = classroom()
        for degrees: Float in [10, -10, 20] {
            let result = ScanAlignmentCheck.evaluate(samples: moved(room(model) { _ in 95 }, turnedDegrees: degrees), geometry: model)
            XCTAssertEqual(result.verdict, .suspect, "\(degrees)")
        }
    }

    func testAWallWithLessThanAQuarterOnItIsExcusedWhenItsSamplesDoNotLieAsAShiftPutsThem() {
        // Changed with task 43. Before: 0 and 15 percent were suspect, 25 aligned. The quarter
        // stood for this: in a frame that is shifted along one axis, the samples of one of the
        // two walls move into the room, and the things in front of the wall opposite can land
        // on that wall and make it pass. Then the surface of the wall opposite lies behind it.
        // Here nothing lies behind the east wall, so a shift is not what the samples show.
        let model = classroom()
        for share in [0, 15, 25] {
            let result = ScanAlignmentCheck.evaluate(samples: room(model) { self.isWest($0) ? share : 90 }, geometry: model)
            XCTAssertEqual(result.verdict, .aligned, "\(share)")
            XCTAssertEqual(result.clutteredDirections.count, 1, "\(share)")
        }
        XCTAssertEqual(ScanAlignmentConstants.minimumShareOfAClutteredDirection, 0.25)
    }

    func testAFileWithoutTheSidesStillNeedsAQuarter() throws {
        // A file written before the sides were kept is judged as it was.
        let model = classroom()
        for (share, passes) in [(0, false), (15, false), (25, true)] {
            var result = ScanAlignmentCheck.evaluate(samples: room(model) { self.isWest($0) ? share : 90 }, geometry: model)
            result.directions = result.directions.map {
                ScanAlignmentDirection(facingDegrees: $0.facingDegrees, sampleCount: $0.sampleCount, agreeingCount: $0.agreeingCount)
            }
            XCTAssertEqual(ScanAlignmentCheck.directionsPass(result.directions, by: .ofToday), passes, "\(share)")
        }
    }

    func testAWallIsOnlyExcusedByAWallThatIsClean() {
        // The scan was cluttered all over (35 percent), so every direction is asked for 28.
        // Later the west wall has 26 and the east wall 35. The east wall passes what is asked
        // of it, but it is no clean wall that could speak for the west wall.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { _ in 35 }, geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let later = ScanAlignmentCheck.evaluate(samples: room(model) { self.isWest($0) ? 26 : 35 }, geometry: model, rule: rule)
        XCTAssertEqual(later.verdict, .suspect)
    }

    func testTwoWallsThatFaceEachOtherAndBothFailAreSuspectWhenTheyLieAsAShiftPutsThem() {
        // Changed with task 43. Before: two walls that face each other and both fail were
        // suspect whatever lay where. Now they are excused unless the samples of one lie in
        // front of it and those of the other behind it, at about the same distance.
        let model = classroom()
        let inFront = ScanAlignmentCheck.evaluate(samples: room(model) { self.isWest($0) || self.isEast($0) ? 30 : 90 }, geometry: model)
        XCTAssertEqual(inFront.verdict, .aligned)
        XCTAssertEqual(inFront.clutteredDirections.count, 2)
        let shifted = ScanAlignmentCheck.evaluate(samples: moved(room(model) { _ in 90 }, by: SIMD3(0.2, 0, 0)), geometry: model)
        XCTAssertEqual(shifted.verdict, .suspect)
        XCTAssertTrue(shifted.clutteredDirections.isEmpty)
    }

    func testAWallWhoseOppositeWasNotSeenIsNotExcused() {
        // Three walls. The one that fails has nothing opposite to it that could speak for it.
        let model = classroom()
        let seen = room(model, count: { self.isEast($0) ? 0 : 100 }) { self.isWest($0) ? 30 : 90 }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
    }

    func testAWallWhoseOppositeHasTooFewSamplesIsNotExcused() {
        // Under 5 percent of the wall samples: the wall opposite is not judged.
        let model = classroom()
        let seen = room(model, count: { self.isEast($0) ? 10 : 100 }) { self.isWest($0) ? 30 : 90 }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
    }

    func testTheShareOfAllTogetherHoldsAsBefore() {
        // Two walls that do not face each other are cluttered, each excused by its opposite.
        // But together less than half of all wall samples lie on walls.
        let model = classroom()
        let seen = room(model, count: { self.isWest($0) || self.isNorth($0) ? 300 : 60 }) { self.isWest($0) || self.isNorth($0) ? 30 : 95 }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
    }

    // MARK: - The position check

    func testThePositionCheckExcusesAClutteredWallTheSameWay() {
        // The scan had 0.90 on the west wall. Later a cabinet stands in front of it.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { _ in 90 }, geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let later = ScanAlignmentCheck.evaluate(samples: room(model) { self.isWest($0) ? 29 : 90 }, geometry: model, rule: rule)
        XCTAssertEqual(later.verdict, .aligned)
        XCTAssertEqual(later.directions.filter(\.isCluttered).count, 1)
    }

    func testTheClutteredRoomWithTheFrameShiftedByTheDepthOfTheShelvesStillFails() {
        // The test of review 5, here with the rule of this round. The shelves of the east wall
        // land on the wall (65 percent), and the west wall has nothing on it.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { _ in 35 }, geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        for shift in [SIMD3<Float>(0.35, 0, 0), SIMD3(-0.35, 0, 0), SIMD3(0, 0, 0.35), SIMD3(0, 0, -0.35)] {
            let result = ScanAlignmentCheck.evaluate(samples: moved(room(model) { _ in 35 }, by: shift), geometry: model, rule: rule)
            XCTAssertEqual(result.verdict, .suspect, "\(shift)")
        }
    }

    // MARK: - The file

    func testOlderFilesHaveNoClutteredDirections() throws {
        let json = Data(#"{"sampleCount":60,"agreeingCount":30,"verdict":"aligned","directions":[{"agreeingCount":80,"facingDegrees":246.4,"sampleCount":277}]}"#.utf8)
        let result = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)
        XCTAssertEqual(result.directions.map(\.isCluttered), [false])
    }

    func testTheClutteredDirectionIsWrittenToTheFile() throws {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: bath(model), geometry: model)
        let read = try JSONDecoder().decode(ScanAlignmentResult.self, from: try JSONEncoder().encode(result))
        XCTAssertEqual(read.directions.filter(\.isCluttered).count, 1)
        XCTAssertEqual(read, result)
    }
}
