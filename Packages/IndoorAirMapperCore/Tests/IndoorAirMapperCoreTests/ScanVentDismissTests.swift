import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 58: each outline during the scan has one badge at its top right corner, an X that says
/// "not a vent", or a check once it is marked. An X is kept as a rejection answered during the scan.
final class ScanVentDismissTests: XCTestCase {
    private func highlight(marked: Bool, corners: [SIMD2<Float>] = [SIMD2(100, 100), SIMD2(200, 110), SIMD2(190, 200), SIMD2(90, 190)]) -> VentHighlight {
        VentHighlight(candidateID: UUID(), screenCorners: corners, center: SIMD2(145, 150), isMarked: marked)
    }

    // MARK: - The badge

    func testAnOutlineHasAnXUntilItIsMarkedThenACheck() {
        XCTAssertEqual(highlight(marked: false).badge, .dismiss)
        XCTAssertEqual(highlight(marked: true).badge, .check)
    }

    func testTheBadgeSizesAndLabels() {
        XCTAssertEqual(VentHighlightBadgeLayout.drawnDiameter, 28)
        XCTAssertEqual(VentHighlightBadgeLayout.hitDiameter, 44)
        XCTAssertEqual(VentHighlightBadge.dismiss.symbolName, "xmark")
        XCTAssertEqual(VentHighlightBadge.check.symbolName, "checkmark")
        XCTAssertEqual(VentHighlightBadge.dismiss.accessibilityLabel, "Not a vent")
        XCTAssertEqual(VentHighlightBadge.check.accessibilityLabel, "Marked as a vent")
    }

    func testTheBadgeSitsOnTheTopRightCorner() {
        let safe = VentHighlightBadgeLayout.SafeArea(minimum: SIMD2(0, 0), maximum: SIMD2(820, 1180))
        XCTAssertEqual(VentHighlightBadgeLayout.center(of: highlight(marked: false), in: safe), SIMD2(200, 110))
        // The same quad in the other winding: still the corner up and to the right on screen.
        let reversed = highlight(marked: false, corners: [SIMD2(90, 190), SIMD2(190, 200), SIMD2(200, 110), SIMD2(100, 100)])
        XCTAssertEqual(VentHighlightBadgeLayout.center(of: reversed, in: safe), SIMD2(200, 110))
    }

    func testTheBadgeStaysInTheSafeAreaWithItsWholeHitArea() {
        let safe = VentHighlightBadgeLayout.SafeArea(minimum: SIMD2(0, 24), maximum: SIMD2(820, 1160))
        let offTheTopRight = highlight(marked: false, corners: [SIMD2(700, -40), SIMD2(900, -30), SIMD2(890, 60), SIMD2(690, 50)])
        XCTAssertEqual(VentHighlightBadgeLayout.center(of: offTheTopRight, in: safe), SIMD2(798, 46))
        let offTheBottomLeft = highlight(marked: false, corners: [SIMD2(-200, 1200), SIMD2(-100, 1190), SIMD2(-110, 1300), SIMD2(-210, 1310)])
        XCTAssertEqual(VentHighlightBadgeLayout.center(of: offTheBottomLeft, in: safe), SIMD2(22, 1138))
    }

    // MARK: - The answer

    private func candidate() -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: .stable
        )
    }

    func testARejectionDuringTheScanSaysSo() {
        let room = RoomSpatialContext(floorY: 0, ceilingY: 2.7)
        let vent = candidate()
        let score = HVACCandidateScorer().score(vent, context: room)
        let during = HVACAnswerEntryBuilder.rejected(vent, score: score, context: room, projectID: UUID(), roomID: UUID(), date: Date(), duringScan: true)
        XCTAssertEqual(during.outcome, .rejected)
        XCTAssertTrue(during.facts.answeredDuringScan)
        XCTAssertEqual(during.candidateID, vent.id)
        let inTheList = HVACAnswerEntryBuilder.rejected(vent, score: score, context: room, projectID: UUID(), roomID: UUID(), date: Date())
        XCTAssertFalse(inTheList.facts.answeredDuringScan)
    }

    func testTheFieldRoundTripsAndIsFalseWhenAbsent() throws {
        var facts = HVACAnswerFacts(surfaceContext: .ceiling, observationCount: 6)
        XCTAssertFalse(facts.answeredDuringScan)
        facts.answeredDuringScan = true
        let decoded = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: JSONCoding.encoder().encode(facts))
        XCTAssertEqual(decoded, facts)
        XCTAssertTrue(decoded.answeredDuringScan)

        let older = Data(#"{"surfaceContext": "ceiling", "observationCount": 6, "ventLook": 0.8}"#.utf8)
        let olderFacts = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: older)
        XCTAssertFalse(olderFacts.answeredDuringScan, "absent is false")
        XCTAssertEqual(olderFacts.observationCount, 6)
        XCTAssertEqual(olderFacts.ventLook, 0.8)
    }

    func testAnAnswerDuringTheScanRaisesTheFileToVersionThree() {
        XCTAssertEqual(HVACAnswerLog.currentSchemaVersion, 3)
        var log = HVACAnswerLog(schemaVersion: 1)
        var entry = HVACAnswerEntry(date: Date(timeIntervalSince1970: 0), projectID: UUID(), roomID: UUID(), outcome: .rejected,
                                    assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling))
        log.append(entry)
        XCTAssertEqual(log.schemaVersion, 1, "an answer without the new facts leaves an older file as it is")
        entry.id = UUID()
        entry.facts.ventLook = 0.9
        log.append(entry)
        XCTAssertEqual(log.schemaVersion, 2, "a look raises it to the version of the look")
        entry.id = UUID()
        entry.facts.answeredDuringScan = true
        log.append(entry)
        XCTAssertEqual(log.schemaVersion, 3)
    }

    func testAVersionTwoFileReadsAsBefore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("t58-answers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(rootDirectory: root)
        _ = try await store.listProjects()
        let url = root.appendingPathComponent(HVACAnswerLog.fileName)
        let before = HVACAnswerEntry(date: Date(timeIntervalSince1970: 0), projectID: UUID(), roomID: UUID(), outcome: .rejected,
                                     assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling))
        var json = try XCTUnwrap(String(data: JSONCoding.encoder().encode(HVACAnswerLog(schemaVersion: 2, entries: [before])), encoding: .utf8))
        json = json.replacingOccurrences(of: #","answeredDuringScan":false"#, with: "")
            .replacingOccurrences(of: #""answeredDuringScan" : false,"#, with: "")
            .replacingOccurrences(of: #","answeredDuringScan" : false"#, with: "")
        try Data(json.utf8).write(to: url)
        let read = try await store.loadHVACAnswerLog()
        XCTAssertEqual(read.schemaVersion, 2)
        XCTAssertEqual(read.entries.first?.facts.answeredDuringScan, false)
    }

    func testTheReadmeSaysItInOneLine() {
        XCTAssertTrue(ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0)).contains("answeredDuringScan"), "the export's README names the field")
    }
}
