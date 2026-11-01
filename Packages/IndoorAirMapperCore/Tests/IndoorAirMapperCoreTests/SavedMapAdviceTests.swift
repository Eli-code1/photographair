import XCTest
@testable import IndoorAirMapperCore

/// Build 75: a damaged room gets told what fixes it, and the position check stays as it is.
final class SavedMapAdviceTests: XCTestCase {
    private func record(savedOn: WorldMapSaveMoment, session: WorldMapSessionKind?) -> WorldMapRecord {
        WorldMapRecord(roomID: UUID(), savedAt: Date(timeIntervalSince1970: 0), mappingStatus: .mapped, bytes: 10, anchorCount: 1, includesTheMarker: true, secondsToGetTheMap: 0.1, savedOn: savedOn, session: session)
    }

    private func onDisk(_ record: WorldMapRecord?) -> WorldMapOnDisk {
        WorldMapOnDisk(mapURL: URL(fileURLWithPath: "/tmp/map"), record: record)
    }

    private func offer(
        _ origin: SavedMapOrigin, failed: Int, verified: Bool = false, confirming: Bool = false,
        canScan: Bool = true, inPlace: Bool = true
    ) -> SavedMapOffer? {
        SavedMapAdvice.offer(origin: origin, failedSequences: failed, isFrameVerified: verified, isConfirming: confirming, canScanFromHere: canScan, canRescanInPlace: inPlace)
    }

    func testOnlyAMapMarkedAsTheScansIsTheScans() {
        XCTAssertEqual(SavedMapOrigin(onDisk: onDisk(record(savedOn: .endOfScan, session: .scan))), .theScan)
        XCTAssertEqual(SavedMapOrigin(onDisk: onDisk(record(savedOn: .cameraScreenClosed, session: .scan))), .theScan)
        XCTAssertEqual(SavedMapOrigin(onDisk: onDisk(record(savedOn: .cameraScreenClosed, session: nil))), .notKnown)
        XCTAssertEqual(SavedMapOrigin(onDisk: onDisk(record(savedOn: .endOfScan, session: nil))), .notKnown)
        XCTAssertEqual(SavedMapOrigin(onDisk: onDisk(record(savedOn: .statusImproved, session: .comeBack))), .notKnown)
        XCTAssertEqual(SavedMapOrigin(onDisk: onDisk(nil)), .notKnown)
        XCTAssertEqual(SavedMapOrigin(onDisk: nil), .noMap)
    }

    func testAMapNotMarkedGetsTheOfferAtTheFirstFailure() {
        XCTAssertNil(offer(.notKnown, failed: 0))
        XCTAssertEqual(offer(.notKnown, failed: 1)?.line, "This room's saved map may be off: scan it again to place things here.")
    }

    func testAMapOfTheScanKeepsItsWordingUntilTheFailuresRepeat() {
        XCTAssertNil(offer(.theScan, failed: 0))
        XCTAssertNil(offer(.theScan, failed: 1))
        XCTAssertNotNil(offer(.theScan, failed: 2))
        XCTAssertNotNil(offer(.theScan, failed: 3))
    }

    func testARoomWithoutAMapHasNothingToBlameTheMapFor() {
        XCTAssertNil(offer(.noMap, failed: 5))
    }

    func testTheOfferIsNotMadeOnceThePositionIsConfirmedOrWhileItIsChecked() {
        XCTAssertNil(offer(.notKnown, failed: 3, verified: true))
        XCTAssertNil(offer(.notKnown, failed: 3, confirming: true))
    }

    func testTheOfferNeedsAScanFlowBehindTheScreen() {
        XCTAssertNil(offer(.notKnown, failed: 3, canScan: false))
    }

    func testTheButtonFollowsTheRuleForAnAnnotatedRoom() {
        XCTAssertEqual(offer(.notKnown, failed: 1, inPlace: true)?.buttonTitle, "Scan Again")
        XCTAssertEqual(offer(.notKnown, failed: 1, inPlace: false)?.buttonTitle, "Scan as New Room")
    }

    func testOnlyAFailedCheckCountsAgainstTheMap() {
        XCTAssertTrue(SavedMapAdvice.sequenceFailed(lastOutcome: .failed, isFrameVerified: false))
        XCTAssertTrue(SavedMapAdvice.sequenceFailed(lastOutcome: .correctionTakenBack, isFrameVerified: false))
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .failed, isFrameVerified: true))
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .couldNotRun, isFrameVerified: false))
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .brokenOff, isFrameVerified: false))
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .passed, isFrameVerified: false))
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: nil, isFrameVerified: false))
    }

    func testTheWordsAreAllowedOnAScreen() {
        XCTAssertEqual(AppMessage.annotateSavedMapMayBeOff.kind, .mustAct)
        for text in AppMessage.annotateSavedMapMayBeOff.texts {
            let lower = text.lowercased()
            for word in ["tracking", "frame", "coordinate", "relocalize", "features", "please", "\u{2014}"] {
                XCTAssertFalse(lower.contains(word), text)
            }
        }
    }
}
