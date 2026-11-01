import XCTest
@testable import IndoorAirMapperCore

/// Build 73 logs: on coming back the position was really off by up to about 1 m. Two returns
/// passed on the map of the scan's session, every return after a re-save failed. That link is a
/// hypothesis, so the map of the scan is kept, and the log says each time a save was skipped.
final class WorldMapKeepsTheScanMapTests: XCTestCase {
    func testTheSessionOfTheScanSavesAtTheEndOfTheScanWhateverTheStatusAndTheFrame() {
        for status in WorldMappingStatus.allCases {
            for frame in WorldFrameState.allCases {
                let decision = WorldMapSaveRule.decision(at: .endOfScan, session: .scan, frame: frame, kept: nil, now: status)
                XCTAssertTrue(decision.saves, "\(status) \(frame)")
                XCTAssertNil(decision.skipReason)
            }
        }
    }

    func testARescanReplacesTheMapWhateverWasKept() {
        for kept in WorldMappingStatus.allCases {
            XCTAssertTrue(WorldMapSaveRule.decision(at: .endOfScan, session: .scan, frame: .held, kept: kept, now: .limited).saves)
        }
    }

    func testAComeBackWithAHeldPositionDoesNotSave() {
        assertComeBackNeverSaves(frame: .held)
    }

    func testAComeBackWithAnUnverifiedPositionDoesNotSave() {
        assertComeBackNeverSaves(frame: .unverified)
    }

    func testAComeBackWithAFailedPositionDoesNotSave() {
        assertComeBackNeverSaves(frame: .lost)
    }

    func testAComeBackDoesNotSaveInAnyOtherStateEither() {
        assertComeBackNeverSaves(frame: .notEstablished)
        assertComeBackNeverSaves(frame: .restoring)
    }

    func testAComeBackDoesNotSaveWhenTheKeptMapHasNoRecord() {
        let decision = WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .comeBack, frame: .held, kept: nil, now: .mapped)
        XCTAssertFalse(decision.saves)
        XCTAssertEqual(decision.skipReason, .comeBackKeepsTheScanMap)
    }

    func testTheSessionOfTheScanStillSavesABetterMapWhileThePositionIsHeld() {
        let improved = WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: .extending, now: .mapped)
        XCTAssertTrue(improved.saves)
        XCTAssertNil(improved.skipReason)
        XCTAssertTrue(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: .extending, now: .extending).saves)
    }

    func testAfterTheEndOfTheScanItsSessionDoesNotSaveAPositionThatIsNotHeld() {
        for frame in WorldFrameState.allCases where frame != .held {
            for moment in [WorldMapSaveMoment.statusImproved, .cameraScreenClosed] {
                let decision = WorldMapSaveRule.decision(at: moment, session: .scan, frame: frame, kept: .limited, now: .mapped)
                XCTAssertFalse(decision.saves, "\(moment) \(frame)")
                XCTAssertEqual(decision.skipReason, .positionNotHeld)
            }
        }
    }

    func testAMapThatIsNotBetterSaysSo() {
        let decision = WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: .mapped, now: .mapped)
        XCTAssertFalse(decision.saves)
        XCTAssertEqual(decision.skipReason, .notBetterThanKeptMap)
    }

    func testTheSkipLineSaysWhatTheLabLogsNeed() {
        let kept = WorldMapRecord(
            roomID: UUID(), savedAt: Date(timeIntervalSince1970: 1_790_000_000), mappingStatus: .extending, bytes: 1,
            anchorCount: 1, includesTheMarker: true, secondsToGetTheMap: 0.02, savedOn: .endOfScan, session: .scan
        )
        XCTAssertEqual(
            WorldMapSaveRule.skipLine(
                reason: .comeBackKeepsTheScanMap, moment: .cameraScreenClosed, session: .comeBack,
                frame: .unverified, hasGivenUp: false, now: .mapped, kept: kept
            ),
            "world map not saved: reason=comeBackKeepsTheScanMap moment=cameraScreenClosed session=comeBack "
                + "frame=unverified gaveUp=false status=mapped keptStatus=extending keptSavedOn=endOfScan keptSession=scan"
        )
    }

    func testTheSkipLineOfAKeptMapWithoutARecordSaysUnknown() {
        let line = WorldMapSaveRule.skipLine(
            reason: .comeBackKeepsTheScanMap, moment: .cameraScreenClosed, session: .comeBack,
            frame: .lost, hasGivenUp: true, now: .limited, kept: nil
        )
        XCTAssertTrue(line.hasSuffix("frame=lost gaveUp=true status=limited keptStatus=unknown keptSavedOn=unknown keptSession=unknown"), line)
    }

    func testARecordSaysItsSessionAndOneOfAnEarlierBuildDoesNotKnow() throws {
        let record = WorldMapRecord(
            roomID: UUID(), savedAt: Date(timeIntervalSince1970: 1_790_000_000), mappingStatus: .mapped, bytes: 1,
            anchorCount: 1, includesTheMarker: true, secondsToGetTheMap: 0.02, session: .scan
        )
        let decoded = try JSONCoding.decoder().decode(WorldMapRecord.self, from: JSONCoding.encoder().encode(record))
        XCTAssertEqual(decoded.session, .scan)
        XCTAssertTrue(record.recordLine.hasSuffix("session=scan"), record.recordLine)

        let earlier = """
        {"schemaVersion":1,"roomID":"\(UUID().uuidString)","savedAt":"2026-10-15T14:46:20Z","mappingStatus":"extending",
         "bytes":3948629,"anchorCount":2,"includesTheMarker":true,"secondsToGetTheMap":0.02,"savedOn":"cameraScreenClosed"}
        """
        let old = try JSONCoding.decoder().decode(WorldMapRecord.self, from: Data(earlier.utf8))
        XCTAssertNil(old.session)
        XCTAssertTrue(old.recordLine.hasSuffix("session=unknown"), old.recordLine)
    }

    private func assertComeBackNeverSaves(frame: WorldFrameState, line: UInt = #line) {
        for moment in WorldMapSaveMoment.allCases {
            for kept in WorldMappingStatus.allCases {
                for now in WorldMappingStatus.allCases {
                    let decision = WorldMapSaveRule.decision(at: moment, session: .comeBack, frame: frame, kept: kept, now: now)
                    XCTAssertFalse(decision.saves, "\(moment) \(frame) kept \(kept) now \(now)", line: line)
                    XCTAssertEqual(decision.skipReason, .comeBackKeepsTheScanMap, line: line)
                }
            }
        }
    }
}
