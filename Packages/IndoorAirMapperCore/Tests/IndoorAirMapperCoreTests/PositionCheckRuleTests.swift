import XCTest
import simd
@testable import IndoorAirMapperCore

/// The position check asks one thing: is the frame still the one of the scan. So it compares
/// with what the scan's own check found, not with a fixed share.
///
/// Found by review: a good scan of a room with many things that are not in the room model is
/// called suspect, the user looks at the model, finds it fine, and continues. From then on every
/// position check saw the same room, failed the same fixed rule, and after three of them placing
/// in AR was over for the room.
final class PositionCheckRuleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    /// Of every wall, `onWall` of 100 samples lie on it. The others lie on shelves and
    /// curtains 0.35 m in front of it.
    private func cluttered(_ model: RoomGeometry, onWall: Int) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        for wall in model.surfaces.filter({ $0.kind == .wall }) {
            var inward = wall.worldNormal
            if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
            for index in 0..<100 {
                let along = (Float(index % 25) + 0.5) / 25 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 25) * 0.2 - 0.3, 0, 1)
                // Spread over the wall: every hundredth slot by turns, so no part of it is all clutter.
                let isOnWall = (index * 37) % 100 < onWall
                let position = SIMD3<Float>(world.x, world.y, world.z) + inward * (isOnWall ? 0 : 0.35)
                samples.append(ScanAlignmentSample(position: position, normal: inward, source: .depth, viewpoint: viewpoint))
            }
        }
        for index in 0..<30 {
            let angle = Float(index) / 30 * 2 * .pi
            samples.append(ScanAlignmentSample(position: SIMD3(cos(angle), model.floorY ?? 0, sin(angle)), normal: up, source: .depth, viewpoint: viewpoint))
        }
        return samples
    }

    private func scanResult(of model: RoomGeometry, onWall: Int) -> ScanAlignmentResult {
        ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: onWall), geometry: model)
    }

    // MARK: - The ruled case

    func testTheScanOfTheClutteredRoomWasSuspectByTheFixedRule() {
        let scan = scanResult(of: classroom(), onWall: 35)
        XCTAssertEqual(scan.verdict, .suspect)
        XCTAssertEqual(Double(scan.agreeingCount) / Double(scan.sampleCount), 0.35, accuracy: 0.001)
    }

    func testAPositionCheckAt33PercentPassesWhenTheScanHad35() {
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 35))
        let result = ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 33), geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testAPositionCheckAt20PercentFailsWhenTheScanHad35() {
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 35))
        let result = ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 20), geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
    }

    func testAFrameThatIsOffFailsInTheClutteredRoomToo() {
        // The shift from the field. Nothing lies on its wall any more.
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 35))
        let shifted = cluttered(model, onWall: 35).map {
            ScanAlignmentSample(position: $0.position + SIMD3(0.23, 0, 0.23), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: shifted, geometry: model, rule: rule).verdict, .suspect)
    }

    // MARK: - The rule

    func testTheRuleComesFromTheNumbersOfTheScan() {
        let scan = ScanAlignmentResult(
            sampleCount: 200, agreeingCount: 70, ignoredSampleCount: 0, medianDistanceMeters: 0.31, verdict: .suspect,
            floorSampleCount: 30, floorOffsetMeters: 0.01, reason: .wallsDoNotMatch, wallDirectionCount: 2, depthSampleCount: 300,
            ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        XCTAssertEqual(rule.minimumShare, 0.8 * 0.35, accuracy: 0.0001)
        XCTAssertEqual(rule.largestMedianMeters, 0.31 + 0.05, accuracy: 0.0001)
        XCTAssertEqual(rule.toleranceMeters, ScanAlignmentConstants.toleranceMeters)
        XCTAssertEqual(ScanAlignmentConstants.positionCheckShareOfTheScan, 0.8)
        XCTAssertEqual(ScanAlignmentConstants.positionCheckMedianSlackMeters, 0.05)
    }

    func testThePositionCheckNeverAsksMoreThanTheFixedRule() {
        // A scan of a clean room: 90 percent, median 2 cm. 0.8 times its share would be 72
        // percent, and its median plus 5 cm would be 7 cm. Both are more than the fixed rule
        // asks. A position check looks from one place, the scan walked the room.
        let scan = ScanAlignmentResult(
            sampleCount: 200, agreeingCount: 180, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned,
            floorSampleCount: 30, floorOffsetMeters: 0.01, reason: nil, wallDirectionCount: 2, depthSampleCount: 300,
            ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        XCTAssertEqual(rule.minimumShare, 0.5, accuracy: 0.0001)
        XCTAssertEqual(rule.largestMedianMeters, 0.15, accuracy: 0.0001)
        // Changed with task 39: the rule also says where the scan found the floor. The file of
        // this scan has the distance only, within the tolerance, so that is the floor of the
        // room model.
        var expected = ScanAlignmentRule.fixedForAPositionCheck
        expected.floorOfTheScanMeters = 0
        XCTAssertEqual(rule, expected)
    }

    func testAPositionCheckAt55PercentPassesWhenTheScanHad90() {
        let model = classroom()
        let scan = scanResult(of: model, onWall: 90)
        XCTAssertEqual(scan.verdict, .aligned)
        XCTAssertEqual(Double(scan.agreeingCount) / Double(scan.sampleCount), 0.9, accuracy: 0.001)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let result = ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 55), geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testAPositionCheckAt45PercentFailsWhenTheScanHad90() {
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 90))
        let result = ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 45), geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .suspect)
    }

    func testWithoutNumbersOfTheScanTheFixedRuleApplies() {
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: nil), .fixedForAPositionCheck)
        // A scan whose check could not run.
        let unchecked = ScanAlignmentResult(sampleCount: 0, agreeingCount: 0, ignoredSampleCount: 0, medianDistanceMeters: nil, verdict: .insufficientData)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: unchecked), .fixedForAPositionCheck)
        // A scan with too few wall samples to have a share.
        let few = ScanAlignmentResult(
            sampleCount: 6, agreeingCount: 6, ignoredSampleCount: 0, medianDistanceMeters: 0.01, verdict: .insufficientData,
            depthSampleCount: 40, ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: few), .fixedForAPositionCheck)
        // A scan that was checked with samples from raycasts: its share is another measure.
        let older = ScanAlignmentResult(sampleCount: 167, agreeingCount: 121, ignoredSampleCount: 0, medianDistanceMeters: 0.042, verdict: .aligned)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: older), .fixedForAPositionCheck)
        // A scan in which nothing lay on its walls has no share to compare with.
        let none = ScanAlignmentResult(
            sampleCount: 60, agreeingCount: 0, ignoredSampleCount: 0, medianDistanceMeters: 1.2, verdict: .suspect,
            depthSampleCount: 90, ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: none), .fixedForAPositionCheck)
    }

    func testTheFixedRule() {
        XCTAssertEqual(ScanAlignmentRule.ofToday.minimumShare, ScanAlignmentConstants.minimumAgreeingFractionPerDirection)
        XCTAssertEqual(ScanAlignmentRule.ofToday.largestMedianMeters, ScanAlignmentConstants.largestMedianDistanceMeters)
        XCTAssertEqual(ScanAlignmentRule.ofToday.toleranceMeters, ScanAlignmentConstants.toleranceMeters)
    }

    func testTheRuleOfTheScanIsTheFixedRule() {
        let model = classroom()
        XCTAssertEqual(
            ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 35), geometry: model),
            ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 35), geometry: model, rule: .ofToday)
        )
    }

    func testTheFloorAndTheTwoDirectionsAreAskedForWhateverTheRule() {
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 35))
        let withoutFloor = cluttered(model, onWall: 35).filter { $0.isOnUpFacingSurface != true }
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: withoutFloor, geometry: model, rule: rule).reason, .tooFewFloorSamples)
        let low = cluttered(model, onWall: 35).map {
            ScanAlignmentSample(position: $0.position + SIMD3(0, -0.2, 0), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        // Changed with task 39: the floor of a position check is compared with where the scan
        // found it, so the reason says that it has moved since.
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: low, geometry: model, rule: rule).reason, .floorHeightChanged)
    }
}

/// The position check, wall direction by wall direction, and its lower limit.
///
/// Found by review. One: the share of the whole scan was asked of every direction, so a room
/// with one wall of bookcases was still locked out after "Continue Anyway". Two: there was no
/// lower limit, and walls that face each other were counted together, so a frame that had
/// shifted by the depth of the shelves passed: the shelves of one wall landed on the wall,
/// and that made up for the wall opposite, where nothing agreed any more.
extension PositionCheckRuleTests {
    /// Every wall with its own share of samples that lie on it. The others lie 0.35 m in front.
    private func room(_ model: RoomGeometry, onWall share: (RoomSurface) -> Int) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        for wall in model.surfaces.filter({ $0.kind == .wall }) {
            var inward = wall.worldNormal
            if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
            let onWall = share(wall)
            for index in 0..<100 {
                let along = (Float(index % 25) + 0.5) / 25 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 25) * 0.2 - 0.3, 0, 1)
                let isOnWall = (index * 37) % 100 < onWall
                let position = SIMD3<Float>(world.x, world.y, world.z) + inward * (isOnWall ? 0 : 0.35)
                samples.append(ScanAlignmentSample(position: position, normal: inward, source: .depth, viewpoint: viewpoint))
            }
        }
        for index in 0..<30 {
            let angle = Float(index) / 30 * 2 * .pi
            samples.append(ScanAlignmentSample(position: SIMD3(cos(angle), model.floorY ?? 0, sin(angle)), normal: up, source: .depth, viewpoint: viewpoint))
        }
        return samples
    }

    private func isEast(_ wall: RoomSurface) -> Bool { wall.transform.position.x > 1 }
    private func isWest(_ wall: RoomSurface) -> Bool { wall.transform.position.x < -1 }

    private func share(_ direction: ScanAlignmentDirection) -> Double {
        Double(direction.agreeingCount) / Double(max(direction.sampleCount, 1))
    }

    // MARK: - The test from the review

    func testTheClutteredRoomWithTheFrameShiftedByTheDepthOfTheShelvesFails() {
        // Shelves 0.35 m in front of every wall, 35 of 100 samples on the walls. The frame
        // shifts by 0.35 m along x. On the east wall the shelves land on the wall: 65 of 100
        // agree. On the west wall nothing agrees.
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 35))
        let shifted = cluttered(model, onWall: 35).map {
            ScanAlignmentSample(position: $0.position + SIMD3(0.35, 0, 0), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        let result = ScanAlignmentCheck.evaluate(samples: shifted, geometry: model, rule: rule)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        // The other way, and along the other walls.
        for shift in [SIMD3<Float>(-0.35, 0, 0), SIMD3(0, 0, 0.35), SIMD3(0, 0, -0.35)] {
            let moved = cluttered(model, onWall: 35).map {
                ScanAlignmentSample(position: $0.position + shift, normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
            }
            XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: moved, geometry: model, rule: rule).verdict, .suspect, "\(shift)")
        }
    }

    // MARK: - Every wall direction by itself

    func testTheResultKeepsTheShareOfEveryWallDirection() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 45 : 85 }, geometry: model)
        XCTAssertEqual(result.directions.count, 4)
        let shares = result.directions.map { self.share($0) }.sorted()
        XCTAssertEqual(shares[0], 0.45, accuracy: 0.001)
        XCTAssertEqual(shares[1], 0.85, accuracy: 0.001)
        XCTAssertEqual(shares[3], 0.85, accuracy: 0.001)
        // Walls that face each other are two directions, 180 degrees apart.
        let facings = result.directions.map(\.facingDegrees).sorted()
        XCTAssertEqual(facings[2] - facings[0], 180, accuracy: 1)
        // On the floor plan they are two: across and along.
        XCTAssertEqual(result.wallDirectionCount, 2)
    }

    func testOneWallOfBookcasesDoesNotFailAGoodFrame() {
        // The wall with the bookcases has 45 percent on it, the others 85.
        // Changed with task 38: the scan itself is aligned now, because the wall opposite to
        // the bookcases agrees (the owner's scan of "Bath" was such a room, and was called
        // suspect for it). What this test is about holds as before: the position check later
        // passes.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 45 : 85 }, geometry: model)
        XCTAssertEqual(scan.verdict, .aligned)
        XCTAssertEqual(scan.clutteredDirections.count, 1)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)

        // Later the frame is as it was. The check sees the same room.
        let later = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 44 : 83 }, geometry: model, rule: rule)

        XCTAssertEqual(later.verdict, .aligned)
    }

    func testACleanWallIsNotExcusedByAClutteredOne() {
        // The scan: bookcases on the east wall (35 percent), the others clean (90).
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 35 : 90 }, geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        // Later the west wall, which was clean, has 35 percent. For the east wall that would
        // be enough. For the west wall it is not.
        let later = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) || self.isWest($0) ? 35 : 90 }, geometry: model, rule: rule)
        XCTAssertEqual(later.verdict, .suspect)
    }

    func testEveryDirectionIsAskedForItsOwnShareOfTheScan() {
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 45 : 85 }, geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let east = scan.directions.first { abs(self.share($0) - 0.45) < 0.001 }
        let other = scan.directions.first { abs(self.share($0) - 0.85) < 0.001 }
        XCTAssertEqual(rule.minimumShare(facingDegrees: east?.facingDegrees ?? -1), 0.36, accuracy: 0.0001)
        XCTAssertEqual(rule.minimumShare(facingDegrees: other?.facingDegrees ?? -1), 0.5, accuracy: 0.0001)
        // A direction that the scan did not see is asked for the share of all together.
        let between = ((east?.facingDegrees ?? 0) + 45).truncatingRemainder(dividingBy: 360)
        XCTAssertEqual(rule.minimumShare(facingDegrees: between), rule.minimumShare, accuracy: 0.0001)
    }

    // MARK: - The lower limit

    private func scan(share: Double) -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 400, agreeingCount: Int((400 * share).rounded()), ignoredSampleCount: 0, medianDistanceMeters: 0.3, verdict: .suspect,
            floorSampleCount: 30, floorOffsetMeters: 0.01, reason: .wallsDoNotMatch, wallDirectionCount: 2, depthSampleCount: 500,
            ruleVersion: ScanAlignmentConstants.ruleVersion
        )
    }

    func testThePositionCheckNeverAsksForLessThanAQuarter() {
        XCTAssertEqual(ScanAlignmentConstants.positionCheckSmallestShare, 0.25)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan(share: 0.35)).minimumShare, 0.28, accuracy: 0.0001)
        // The edge: 0.8 times 25 percent is 20 percent. A quarter is asked.
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan(share: 0.25)).minimumShare, 0.25, accuracy: 0.0001)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan(share: 0.3125)).minimumShare, 0.25, accuracy: 0.0001)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan(share: 0.05)).minimumShare, 0.25, accuracy: 0.0001)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: scan(share: 0.9)).minimumShare, 0.5, accuracy: 0.0001)
    }

    func testTheLowerLimitHoldsForEveryDirectionToo() {
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 10 : 85 }, geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let east = scan.directions.first { self.share($0) < 0.2 }
        XCTAssertEqual(rule.minimumShare(facingDegrees: east?.facingDegrees ?? -1), 0.25, accuracy: 0.0001)
        // Changed with task 43. Before: the same room later, with 10 percent on the east wall,
        // was suspect, because an excused wall needed a quarter of its samples on it. The
        // samples that are not on the east wall lie in front of it, and nothing lies behind
        // the west wall: a shift along x does not look like that. So the wall is excused, as
        // in the check of the scan. The quarter is still what is asked of the east wall.
        let later = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 10 : 85 }, geometry: model, rule: rule)
        XCTAssertEqual(later.verdict, .aligned)
        XCTAssertEqual(later.clutteredDirections.map { self.share($0) }, [0.1])
        // The same with the frame shifted by the depth of the things in front of the walls:
        // the surface of the west wall now lies behind it.
        let shifted = room(model) { self.isEast($0) ? 10 : 85 }.map {
            ScanAlignmentSample(position: $0.position + SIMD3(-0.35, 0, 0), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: shifted, geometry: model, rule: rule).verdict, .suspect)
    }

    func testAScanOf25PercentPassesAt25AndFailsAt24() {
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: scanResult(of: model, onWall: 25))
        XCTAssertEqual(rule.minimumShare, 0.25, accuracy: 0.0001)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 25), geometry: model, rule: rule).verdict, .aligned)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: cluttered(model, onWall: 24), geometry: model, rule: rule).verdict, .suspect)
    }

    // MARK: - The check of a scan

    func testTheCheckOfAScanJudgesEveryWallDirectionByItselfToo() {
        // Changed with task 38. Before: one wall at 40 percent with the wall opposite at 90
        // was suspect. The owner's scan of "Bath" was such a room, and that was a false alarm:
        // one wall alone is a wall with things in front of it. The directions are still
        // judged one by one, and the wall is named as cluttered.
        let model = classroom()
        let oneWall = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) ? 40 : 90 }, geometry: model)
        XCTAssertEqual(oneWall.verdict, .aligned)
        XCTAssertEqual(oneWall.clutteredDirections.map { self.share($0) }, [0.4])
        // Changed with task 43. Before: both walls across one axis at 40 percent were
        // suspect. What is not on them lies in front of both, and a shift along the axis puts
        // the surface of one of the two behind its wall. So both are excused now. Moved along
        // the axis by 0.2 m, the same room is suspect.
        let both = ScanAlignmentCheck.evaluate(samples: room(model) { self.isEast($0) || self.isWest($0) ? 40 : 90 }, geometry: model)
        XCTAssertEqual(both.verdict, .aligned)
        XCTAssertEqual(both.clutteredDirections.count, 2)
        let shifted = room(model) { self.isEast($0) || self.isWest($0) ? 40 : 90 }.map {
            ScanAlignmentSample(position: $0.position + SIMD3(0.2, 0, 0), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: shifted, geometry: model).verdict, .suspect)
    }

    func testOlderResultsDecodeWithoutDirections() throws {
        let json = Data(#"{"sampleCount":60,"agreeingCount":30,"verdict":"aligned"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ScanAlignmentResult.self, from: json).directions, [])
    }

    func testTheDirectionsAreWrittenToTheFile() throws {
        let model = classroom()
        let result = scanResult(of: model, onWall: 35)
        let read = try JSONDecoder().decode(ScanAlignmentResult.self, from: try JSONEncoder().encode(result))
        XCTAssertEqual(read.directions, result.directions)
        XCTAssertEqual(read.directions.count, 4)
    }
}
