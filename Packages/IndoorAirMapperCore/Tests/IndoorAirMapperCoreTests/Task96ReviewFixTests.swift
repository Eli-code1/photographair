import XCTest
import simd
@testable import IndoorAirMapperCore

/// The independent review of task 96 (task-96-review.md), fixed on task 96's branch.
final class Task96ReviewFixTests: XCTestCase {
    private func inCeiling(x: Float, z: Float = 0, width: Float, height: Float, grille: Double?, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    // MARK: M1. The siblings are worked out before the row leaves the list

    /// The pipeline's own order: the row is taken out of the carried list first (the tracker's reject, `carried.removeAll`),
    /// and only then are its siblings settled.
    private func settleInThePipelinesOrder(_ row: HVACCandidate, carried: inout [HVACCandidate]) -> [HVACCandidate] {
        var list = carried
        let siblings = HVACCandidateSelection.settle(
            row, list: carried, rules: nil,
            takeOutRow: { list.removeAll { $0.id == row.id } },
            takeOutSibling: { sibling in list.removeAll { $0.id == sibling.id } }
        )
        carried = list
        return siblings
    }

    func testTheXOnOneHalfOfARegisterSettlesTheOtherHalfInThePipelinesOrder() throws {
        let left = inCeiling(x: 0.425, width: 0.17, height: 0.07, grille: 0.64, sightings: 50)
        let right = inCeiling(x: 0.575, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let elsewhere = inCeiling(x: 1.5, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        var carried = [left, right, elsewhere]
        let row = try XCTUnwrap(HVACCandidateSelection.select(carried, rules: nil).kept.first { $0.id == left.id })
        XCTAssertEqual(settleInThePipelinesOrder(row, carried: &carried).map(\.id), [right.id])
        XCTAssertEqual(HVACCandidateSelection.select(carried, rules: nil).kept.map(\.id), [elsewhere.id],
                       "the other half is not a row of its own afterwards")
    }

    func testASecondSightingIsSettledWithItsRowInThePipelinesOrder() throws {
        let first = inCeiling(x: 0, width: 0.3, height: 0.3, grille: 0.6, sightings: 40)
        let again = inCeiling(x: 0.12, width: 0.3, height: 0.3, grille: 0.6, sightings: 12)
        var carried = [first, again]
        let row = try XCTUnwrap(HVACCandidateSelection.select(carried, rules: nil).kept.first { $0.id == first.id })
        XCTAssertEqual(settleInThePipelinesOrder(row, carried: &carried).map(\.id), [again.id])
        XCTAssertTrue(carried.isEmpty)
    }

    func testEveryPartOfAFourPartRegisterIsSettledInThePipelinesOrder() throws {
        let parts = (0..<4).map { inCeiling(x: Float($0) * 0.15, width: 0.17, height: 0.07, grille: 0.64, sightings: 50 - $0) }
        let elsewhere = inCeiling(x: 2.5, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        var carried = parts + [elsewhere]
        let row = try XCTUnwrap(HVACCandidateSelection.select(carried, rules: nil).kept.first { $0.id == parts[0].id })
        XCTAssertEqual(Set(settleInThePipelinesOrder(row, carried: &carried).map(\.id)), Set(parts.dropFirst().map(\.id)))
        XCTAssertEqual(carried.map(\.id), [elsewhere.id])
    }

    func testWithTheRowAlreadyGoneNothingIsFolded() throws {
        let left = inCeiling(x: 0.425, width: 0.17, height: 0.07, grille: 0.64, sightings: 50)
        let right = inCeiling(x: 0.575, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let row = try XCTUnwrap(HVACCandidateSelection.select([left, right], rules: nil).kept.first { $0.id == left.id })
        XCTAssertEqual(HVACCandidateSelection.foldedInto(row, among: [right], rules: nil).map(\.id), [],
                       "a list without the row can't say what was folded into it")
    }

    // MARK: M2. A vent model that failed to load outlines nothing new, and the scan's line says so

    func testTheScansLineSaysWhenTheVentModelIsUnavailable() {
        var rectangles = HVACSourceStats()
        rectangles.addFrame(found: 3, droppedOnOpenings: 0, milliseconds: 20)
        XCTAssertEqual(
            HVACSourceStats.scanLine(rectangles: rectangles, detector: HVACSourceStats(), modelLoadMilliseconds: nil, modelUnavailable: true),
            "vent detector scan frames=0 found=0 dropped=0 ingested=0 ms mean=none max=none modelLoadMs=none ventModel=unavailable; "
                + "rectangles frames=1 found=3 dropped=0"
        )
    }

    func testARectangleOnlyCandidateIsNeverOutlinedOrOffered() {
        let rectangleOnly = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: 14, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 9, status: .stable
        )
        XCTAssertFalse(HVACLikelyCandidateRule.looksLikeEnough(rectangleOnly), "Apple's rectangle search finds nothing by itself")
        XCTAssertEqual(HVACCandidateOffer.offered([rectangleOnly], marked: []).map(\.id), [], "nor offers it after the scan")
    }

    // MARK: L5. A raw facing of center hits keeps the old wall-like limit in the score

    func testAFloorRegistersRawFacingIsNotScoredAsALowWall() {
        let rise: Float = 0.45
        var register = HVACCandidate(
            center: CodableVector3(x: 1, y: 0.03, z: 1), normal: CodableVector3(x: (1 - rise * rise).squareRoot(), y: rise, z: 0),
            widthMeters: 0.3, heightMeters: 0.12, observationCount: 10, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004,
            meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 9, status: .stable
        )
        register.boxSource = .detectorPlane
        register.seenByDetector = 10
        register.centerHitSightings = 10
        XCTAssertNil(register.trustedFacing)
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        XCTAssertNotEqual(HVACCandidateScorer().score(register, context: context).surfaceContext, .lowerWall, "its facing was never measured")
        var measured = register
        measured.centerHitSightings = 0
        measured.normal = CodableVector3(x: cos(20 * .pi / 180), y: sin(20 * .pi / 180), z: 0)
        measured.center = CodableVector3(x: 1, y: 0.5, z: 1)
        XCTAssertNotNil(measured.trustedFacing)
        XCTAssertEqual(HVACCandidateScorer().score(measured, context: context).surfaceContext, .lowerWall, "a measured lean of 20 degrees is a wall's")
    }

    // MARK: L7. Small moves of a suggested sampler add up

    func testTenSmallMovesLeaveTheSuggestedSpot() throws {
        var provenance = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        provenance.suggestion = PlacementSuggestionRecord(guidanceName: "generalGuidance", guidanceVersion: 6, relaxedPrinciples: [])
        provenance.facing = .suggested
        var position = SIMD3<Float>(2, 0, 1)
        for _ in 0..<10 {
            let next = position + SIMD3(0.09, 0, 0)
            provenance = AnnotationEditor.leavingTheSuggestedSpot(provenance, from: position, to: next)
            position = next
        }
        XCTAssertNil(provenance.suggestion, "90 cm from the suggested spot")
        XCTAssertNil(provenance.facing)
    }

    func testMovesThereAndBackStayAtTheSuggestedSpot() throws {
        var provenance = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        provenance.suggestion = PlacementSuggestionRecord(guidanceName: "generalGuidance", guidanceVersion: 6, relaxedPrinciples: [])
        let start = SIMD3<Float>(2, 0, 1)
        for _ in 0..<5 {
            provenance = AnnotationEditor.leavingTheSuggestedSpot(provenance, from: start, to: start + SIMD3(0.08, 0, 0))
            provenance = AnnotationEditor.leavingTheSuggestedSpot(provenance, from: start + SIMD3(0.08, 0, 0), to: start)
        }
        XCTAssertNotNil(provenance.suggestion)
        XCTAssertEqual(simd_length(try XCTUnwrap(provenance.suggestion?.offsetFromSuggestedSpot).simd), 0, accuracy: 1e-5)
    }

    // MARK: L10. A typed position is judged against the room, with a line that says so

    func testATypedPositionIsJudgedAgainstTheRoom() throws {
        let posix = Locale(identifier: "en_US_POSIX")
        let room = try AirflowTestRooms.standardRoom()
        let far = try XCTUnwrap(room.boundsMax).x + 60
        var form = ReviewPositionForm(position: SIMD3(1.25, 0.8, 2), locale: posix, room: room)
        form.xText = String(try XCTUnwrap(room.boundsMax).x + 2)
        XCTAssertNil(form.issue(locale: posix), "2 m past a wall, through a door")
        form.xText = String(try XCTUnwrap(room.boundsMax).x + 12.5)
        XCTAssertEqual(form.issue(locale: posix), "Check X, Y, and Z: that spot is far from the room.")
        XCTAssertNil(form.parsedPosition(locale: posix))
        form.xText = "abc"
        XCTAssertEqual(form.issue(locale: posix), "Enter X, Y, and Z as numbers in meters.")

        let hall = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 3, length: 120, height: 3), objects: [],
                                capturedAt: Date(timeIntervalSince1970: 0))
        var inTheHall = ReviewPositionForm(position: SIMD3(0, 0.8, 0), locale: posix, room: hall)
        inTheHall.zText = "-55"
        XCTAssertNil(inTheHall.issue(locale: posix), "a long hall keeps its far end, beyond 50 m")
        var noRoom = ReviewPositionForm(position: SIMD3(1.25, 0.8, 2), locale: posix)
        noRoom.xText = String(far)
        XCTAssertEqual(noRoom.issue(locale: posix), "Check X, Y, and Z: that spot is far from the room.", "without a room model: 50 m from the scan's start")
    }

    // MARK: L8. Bring Back and delete let go of every part of a long register

    func testBringBackAndDeleteLetGoOfEveryPartOfAFourPartRegister() {
        let union = inCeiling(x: 0.225, width: 0.62, height: 0.07, grille: 0.64, sightings: 50)
        let parts = (0..<4).map { HVACResolvedSpot(center: SIMD3(Float($0) * 0.15, 2.7, 0), normal: SIMD3(0, -1, 0), widthMeters: 0.17, heightMeters: 0.07) }
        let wall = HVACResolvedSpot(center: SIMD3(0.1, 2.5, 0), normal: SIMD3(1, 0, 0), widthMeters: 0.4, heightMeters: 0.2)
        let elsewhere = HVACResolvedSpot(center: SIMD3(1.5, 2.7, 0), normal: SIMD3(0, -1, 0), widthMeters: 0.17, heightMeters: 0.07)
        let row = HVACResolvedSpot(candidate: union)
        var dismissed = HVACCandidateTracker(suppressedSpots: [row] + parts + [wall, elsewhere])
        XCTAssertEqual(dismissed.liftSuppression(of: union), 5, "the row and its four parts, not the wall grille or the register beside it")
        var deleted = HVACCandidateTracker(suppressedSpots: [row] + parts + [wall, elsewhere])
        XCTAssertEqual(deleted.lift(row), 5)
    }

    // MARK: L4. A brought-back candidate is outlined on the camera screen, as it is offered

    func testABroughtBackCandidateIsOutlinedOnTheCameraScreen() {
        func rectangleOnly() -> HVACCandidate {
            HVACCandidate(
                center: CodableVector3(x: 0, y: 1.5, z: -2), normal: CodableVector3(x: 0, y: 0, z: 1), widthMeters: 0.5, heightMeters: 0.3,
                observationCount: 20, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.6,
                firstSeen: 0, lastSeen: 9, status: .stable
            )
        }
        let poster = rectangleOnly()
        var flagged = rectangleOnly()
        flagged.broughtBack = true
        let broughtBackHere = rectangleOnly()
        let outlined = VentHighlightPlanner.outlinable([poster, flagged, broughtBackHere], marked: [], broughtBack: [broughtBackHere.id]).map(\.id)
        XCTAssertEqual(outlined, [flagged.id, broughtBackHere.id])
        XCTAssertEqual(outlined, HVACCandidateOffer.offered([poster, flagged, broughtBackHere], marked: [], broughtBack: [broughtBackHere.id]).map(\.id),
                       "the camera screen outlines what the list offers")
    }
}
