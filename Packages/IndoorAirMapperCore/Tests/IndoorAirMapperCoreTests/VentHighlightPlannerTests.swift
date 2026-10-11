import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentHighlightPlannerTests: XCTestCase {
    private func candidate(_ x: Float, _ z: Float, id: UUID = UUID()) -> HVACCandidate {
        HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: 20, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    /// Low in the room at (0, 0.2, 0), looking straight up at the ceiling.
    private let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    func testAtMostSixNearestTheMiddleFirst() {
        let candidates = [candidate(0, 0), candidate(0.8, 0), candidate(-0.8, 0.2), candidate(0, 1.0), candidate(0.7, 0.9), candidate(-0.6, -0.8), candidate(0.4, -0.4), candidate(-0.3, 0.5)]
        let highlights = VentHighlightPlanner.highlights(candidates: candidates, camera: camera, marked: [])
        XCTAssertEqual(highlights.count, 6)
        XCTAssertEqual(highlights.first?.candidateID, candidates[0].id, "the one in the middle comes first")
        let distances = highlights.map { simd_distance($0.center, SIMD2(410, 590)) }
        XCTAssertEqual(distances, distances.sorted())
        for highlight in highlights { XCTAssertEqual(highlight.screenCorners.count, 4) }
    }

    func testCandidatesBehindOrOutOfTheViewAreNotShown() {
        let behind = candidate(0, 0)
        var below = behind
        below.center = CodableVector3(x: 0, y: 0.1, z: 0)
        let farAside = candidate(8, 0)
        let highlights = VentHighlightPlanner.highlights(candidates: [below, farAside], camera: camera, marked: [])
        XCTAssertTrue(highlights.isEmpty)
    }

    func testTheOutlineFollowsTheCamera() throws {
        let vent = candidate(0.3, 0)
        let before = try XCTUnwrap(VentHighlightPlanner.highlights(candidates: [vent], camera: camera, marked: []).first)
        let moved = ViewCamera.looking(from: SIMD3(-0.4, 0.2, 0), at: SIMD3(-0.4, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let after = try XCTUnwrap(VentHighlightPlanner.highlights(candidates: [vent], camera: moved, marked: []).first)
        XCTAssertNotEqual(before.center.x, after.center.x, accuracy: 20)
    }

    func testMarksAreKeptAndATapFindsTheOutline() throws {
        let a = candidate(0, 0), b = candidate(0.8, 0)
        let highlights = VentHighlightPlanner.highlights(candidates: [a, b], camera: camera, marked: [b.id])
        XCTAssertEqual(highlights.first { $0.candidateID == b.id }?.isMarked, true)
        XCTAssertEqual(highlights.first { $0.candidateID == a.id }?.isMarked, false)
        let tap = try XCTUnwrap(highlights.first { $0.candidateID == a.id }).center
        XCTAssertEqual(VentHighlightPlanner.highlight(at: tap, in: highlights)?.candidateID, a.id)
        XCTAssertNil(VentHighlightPlanner.highlight(at: SIMD2(5, 5), in: highlights))
        XCTAssertEqual(VentHighlightPlanner.toggled([b.id], a.id), [b.id, a.id])
        XCTAssertEqual(VentHighlightPlanner.toggled([b.id, a.id], b.id), [a.id], "a second tap takes the mark back")
    }

    func testTexts() {
        XCTAssertEqual(VentHighlightPlanner.markedLabel, "Marked as a vent")
        XCTAssertEqual(VentHighlightPlanner.completionLine(markedCount: 2), "You marked 2 vents. Tap to set their type.")
        XCTAssertEqual(VentHighlightPlanner.completionLine(markedCount: 1), "You marked 1 vent. Tap to set its type.")
        XCTAssertNil(VentHighlightPlanner.completionLine(markedCount: 0))
        XCTAssertEqual(VentHighlightPlanner.maximumShown, 6)
    }
}

final class ScanVentHighlightsFlagTests: XCTestCase {
    /// On by default since build 56: the device test of 2026-10-11 (two 20 s scans, outlines on then
    /// off) showed the same walls and the same frame rate. Older flags without the key read it as on.
    func testTheScanOverlayIsOnByDefaultAndOlderFlagsStillLoad() throws {
        XCTAssertTrue(FeatureFlags.defaults.scanVentHighlights)
        let older = #"{"automaticHVACDetection":true,"qualitativeAirflow":true,"airflowStreamlines":true,"hvacTrainingDataCapture":false,"worldMapPersistence":false,"ventTypeSuggestion":true}"#
        let flags = try JSONDecoder().decode(FeatureFlags.self, from: Data(older.utf8))
        XCTAssertTrue(flags.scanVentHighlights)
        var on = FeatureFlags.defaults
        on.scanVentHighlights = false
        XCTAssertEqual(try JSONDecoder().decode(FeatureFlags.self, from: JSONEncoder().encode(on)), on)
    }
}
