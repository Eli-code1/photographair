import XCTest
@testable import IndoorAirMapperCore

/// Audit GEOM-7: the live check calls a scan with walls on one side only (no two directions 45 degrees apart)
/// serious. Read back from the file, `wallDirectionCount` counts directions more than 15 degrees apart, so two walls 30
/// degrees apart read as 2, the walls "passed", and with a small finding next to it placing opened unasked.
final class StoredOneSidedWallsTests: XCTestCase {
    private func stored(reason: ScanAlignmentReason) -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 200, agreeingCount: 180, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .insufficientData,
            floorSampleCount: 5, floorWasJudged: false, findingKind: .serious, reason: reason, wallDirectionCount: 2,
            depthSampleCount: 400, ruleVersion: ScanAlignmentConstants.ruleVersion,
            directions: [
                ScanAlignmentDirection(facingDegrees: 10, sampleCount: 100, agreeingCount: 90, inFrontCount: 10, behindCount: 0),
                ScanAlignmentDirection(facingDegrees: 40, sampleCount: 100, agreeingCount: 90, inFrontCount: 10, behindCount: 0),
            ]
        )
    }

    func testAStoredResultWithWallsOnOneSideOnlyStaysSerious() {
        for reason in [ScanAlignmentReason.tooFewWallDirections, .tooFewWallSamples, .noDepthData] {
            let result = stored(reason: reason)
            XCTAssertEqual(ScanFindings.kindToday(of: result), .serious, "\(reason)")
            XCTAssertFalse(ScanFindings.passesToday(result), "\(reason)")
            XCTAssertFalse(ScanAlignmentDocument(roomID: UUID(), checkedAt: Date(), result: result).allowsPlacement, "\(reason)")
        }
    }
}
