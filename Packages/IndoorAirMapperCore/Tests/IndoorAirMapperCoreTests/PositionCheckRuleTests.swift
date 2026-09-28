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
        XCTAssertEqual(rule, .ofToday)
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
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: nil), .ofToday)
        // A scan whose check could not run.
        let unchecked = ScanAlignmentResult(sampleCount: 0, agreeingCount: 0, ignoredSampleCount: 0, medianDistanceMeters: nil, verdict: .insufficientData)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: unchecked), .ofToday)
        // A scan with too few wall samples to have a share.
        let few = ScanAlignmentResult(
            sampleCount: 6, agreeingCount: 6, ignoredSampleCount: 0, medianDistanceMeters: 0.01, verdict: .insufficientData,
            depthSampleCount: 40, ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: few), .ofToday)
        // A scan that was checked with samples from raycasts: its share is another measure.
        let older = ScanAlignmentResult(sampleCount: 167, agreeingCount: 121, ignoredSampleCount: 0, medianDistanceMeters: 0.042, verdict: .aligned)
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: older), .ofToday)
        // A scan in which nothing lay on its walls has no share to compare with.
        let none = ScanAlignmentResult(
            sampleCount: 60, agreeingCount: 0, ignoredSampleCount: 0, medianDistanceMeters: 1.2, verdict: .suspect,
            depthSampleCount: 90, ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        XCTAssertEqual(ScanAlignmentRule.forThePositionCheck(after: none), .ofToday)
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
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: low, geometry: model, rule: rule).reason, .floorHeightDoesNotMatch)
    }
}
