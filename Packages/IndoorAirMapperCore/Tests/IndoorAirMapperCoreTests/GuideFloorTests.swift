import XCTest
import simd
@testable import IndoorAirMapperCore

/// Review M1 of task 104: the chevron strip lay 2 cm over the room model's floor, which can be up to about 5 cm under
/// the real floor and still pass the scan's check, so real things (the floor's live mesh) hid all of it. It lies on
/// the floor the depth sensor found now. Made-up numbers, none of the owner's.
final class GuideFloorTests: XCTestCase {
    /// The scan's check found the real floor `found` metres over the model's floor, from enough samples to count.
    private func scan(found: Double) -> ScanAlignmentResult {
        ScanAlignmentResult(sampleCount: 200, agreeingCount: 190, ignoredSampleCount: 0, medianDistanceMeters: 0.01, verdict: .aligned,
                            floorSampleCount: 80, floorOffsetMeters: abs(found), floorWasJudged: true, floorFoundMeters: found)
    }

    func testTheStripLiesItsLiftOverTheFoundFloorWhenTheModelFloorIs4CmUnderIt() throws {
        let modelFloor: Float = -1.25
        let floor = GuideFloor.y(modelFloorY: modelFloor, scan: scan(found: 0.04), liveFloorY: nil)
        XCTAssertEqual(floor, -1.21, accuracy: 1e-5, "the floor the scan's check found")
        let points: [SIMD3<Float>] = [SIMD3(0, modelFloor, 0), SIMD3(2, modelFloor, 0), SIMD3(2, modelFloor, 2)]
        let ribbon = try XCTUnwrap(GuideRibbon.drawing(along: points, fromMeters: 0.8, floorY: floor))
        for position in ribbon.positions {
            XCTAssertEqual(position.y, -1.21 + GuideRibbon.liftMeters, accuracy: 1e-5, "its lift (3 cm) over the real floor, not under it")
        }
    }

    func testAModelFloorOverTheRealFloorPutsTheStripDownOnTheRealOne() {
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0, scan: scan(found: -0.038), liveFloorY: nil), -0.038, accuracy: 1e-5)
    }

    func testWithoutAFloorToTrustTheStripStaysOnTheModelFloor() {
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0.1, scan: nil, liveFloorY: nil), 0.1, accuracy: 1e-6, "no check of the scan")
        let fewSamples = ScanAlignmentResult(sampleCount: 200, agreeingCount: 190, ignoredSampleCount: 0, medianDistanceMeters: 0.01, verdict: .aligned,
                                             floorSampleCount: 3, floorOffsetMeters: 0.04, floorWasJudged: true, floorFoundMeters: 0.04)
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0.1, scan: fewSamples, liveFloorY: nil), 0.1, accuracy: 1e-6, "too few floor samples to count")
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0, scan: scan(found: 0.3), liveFloorY: nil), 0, accuracy: 1e-6, "30 cm is no floor to trust")
    }

    func testALiveReadingThatAgreesWinsAndARugOrAStepDoesNot() {
        let found = scan(found: 0.03)
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0, scan: found, liveFloorY: 0.035), 0.035, accuracy: 1e-6, "the floor under the person now")
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0, scan: found, liveFloorY: 0.15), 0.03, accuracy: 1e-6, "a step 12 cm up is not the floor")
        XCTAssertEqual(GuideFloor.y(modelFloorY: 0, scan: nil, liveFloorY: -0.04), -0.04, accuracy: 1e-6, "the live floor alone, near the model's")
    }

    /// Review 2, m2: a reading over a bed or a desk didn't agree and replaced the last good one, so the strip jumped
    /// to the scan's floor and back. Only readings that agree are kept.
    func testAReadingOnFurnitureKeepsTheLastGoodFloor() {
        let found = scan(found: 0.03)
        XCTAssertEqual(GuideFloor.kept(reading: 0.035, last: nil, modelFloorY: 0, scan: found), 0.035)
        XCTAssertEqual(GuideFloor.kept(reading: 0.5, last: 0.035, modelFloorY: 0, scan: found), 0.035, "the bed is no floor")
        XCTAssertNil(GuideFloor.kept(reading: 0.75, last: nil, modelFloorY: 0, scan: found), "a desk, with no good reading yet")
        XCTAssertEqual(GuideFloor.kept(reading: 0.02, last: 0.035, modelFloorY: 0, scan: found), 0.02, "a newer good reading")
    }

    func testTheStripWithoutARealFloorStaysWhereTheWayIs() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0.2, 0), SIMD3(2, 0.2, 0)]
        let ribbon = try XCTUnwrap(GuideRibbon.drawing(along: points, fromMeters: 0))
        for position in ribbon.positions { XCTAssertEqual(position.y, 0.2 + GuideRibbon.liftMeters, accuracy: 1e-5) }
    }
}
