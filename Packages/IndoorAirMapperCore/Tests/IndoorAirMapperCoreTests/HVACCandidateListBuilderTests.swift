import XCTest
import simd
@testable import IndoorAirMapperCore

final class HVACCandidateListBuilderTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 3)
    private let english = Locale(identifier: "en_US")
    private let noAnnotations = RoomAnnotations(roomID: UUID())

    private static func candidate(
        center: SIMD3<Float>,
        normal: SIMD3<Float>,
        width: Float = 0.61,
        height: Float = 0.61,
        grille: Double? = 0.8,
        status: HVACCandidateStatus = .stable
    ) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal),
            widthMeters: width, heightMeters: height, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 3, status: status
        )
    }

    /// 20 + 15 + 25 + 10 + 10 + 5 = 85 points, high.
    private let ceilingVent = HVACCandidateListBuilderTests.candidate(center: SIMD3(0, 2.98, 0), normal: SIMD3(0, -1, 0))
    /// 20 + 15 + 15 + 10 + 5 = 65 points, medium.
    private let upperWallGrille = HVACCandidateListBuilderTests.candidate(center: SIMD3(3.99, 2.4, 0), normal: SIMD3(-1, 0, 0), width: 0.84, height: 0.25, grille: nil)
    /// A rectangle on a table top: 20 + 15 + 10 + 5 - 30 = 20 points, low.
    private let tableTop = HVACCandidateListBuilderTests.candidate(center: SIMD3(1, 0.75, 1), normal: SIMD3(0, 1, 0), grille: nil)

    func testRowTextsForACeilingVent() throws {
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: noAnnotations, locale: english)
        let row = try XCTUnwrap(list.likely.first)
        XCTAssertEqual(row.contextText, "Ceiling")
        XCTAssertEqual(row.sizeText, "Approx. 0.61 × 0.61 m")
        XCTAssertEqual(row.confidenceText, "Candidate confidence: high")
        XCTAssertEqual(row.score.level, .high)
        XCTAssertEqual(list.headline, "Possible features detected: 1")
    }

    func testMediumAndHighFirstLowInLessLikely() {
        let list = HVACCandidateListBuilder.build(candidates: [tableTop, upperWallGrille, ceilingVent], context: room, annotations: noAnnotations, locale: english)
        XCTAssertEqual(list.likely.map(\.id), [ceilingVent.id, upperWallGrille.id], "higher score first")
        XCTAssertEqual(list.likely.last?.contextText, "Upper wall")
        XCTAssertEqual(list.likely.last?.confidenceText, "Candidate confidence: medium")
        XCTAssertEqual(list.lessLikely.map(\.id), [tableTop.id])
        XCTAssertEqual(list.lessLikely.map(\.contextText), ["Furniture height surface"])
        XCTAssertEqual(list.lessLikely.first?.confidenceText, "Candidate confidence: low")
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list.headline, "Possible features detected: 3")
    }

    func testOnlyStableCandidatesAreListed() {
        let tracking = Self.candidate(center: SIMD3(0, 2.98, 1), normal: SIMD3(0, -1, 0), status: .tracking)
        let list = HVACCandidateListBuilder.build(candidates: [tracking], context: room, annotations: noAnnotations, locale: english)
        XCTAssertTrue(list.isEmpty)
        XCTAssertEqual(list.headline, "Possible features detected: 0")
    }

    /// Review Focus 3: a candidate with NaN geometry is never shown, so it can never be confirmed.
    func testNonFiniteCandidatesAreDropped() {
        let broken = Self.candidate(center: SIMD3(.nan, 2.98, 0), normal: SIMD3(0, -1, 0))
        let noSize = Self.candidate(center: SIMD3(0, 2.98, 0), normal: SIMD3(0, -1, 0), width: .infinity)
        XCTAssertTrue(HVACCandidateListBuilder.build(candidates: [broken, noSize], context: room, annotations: noAnnotations, locale: english).isEmpty)
    }

    /// Without floor and ceiling heights the location is unknown, and that is said plainly.
    func testUnknownContextWithoutRoomGeometry() throws {
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent], context: RoomSpatialContext(), annotations: noAnnotations, locale: english)
        let row = try XCTUnwrap((list.likely + list.lessLikely).first)
        XCTAssertEqual(row.contextText, "Location unknown")
    }

    func testSizeUsesTheLocaleForDisplay() {
        XCTAssertEqual(HVACCandidateText.size(widthMeters: 0.61, heightMeters: 0.254, locale: Locale(identifier: "de_DE")), "Approx. 0,61 × 0,25 m")
    }

    /// Spec §31: never a percent or a probability.
    func testNoTextShowsANumberForConfidence() {
        for level in [HVACConfidenceLevel.low, .medium, .high] {
            let text = HVACCandidateText.confidence(level)
            XCTAssertFalse(text.contains("%"))
            XCTAssertFalse(text.contains(where: \.isNumber))
        }
    }

    func testContextTexts() {
        XCTAssertEqual(HVACCandidateText.context(.ceiling), "Ceiling")
        XCTAssertEqual(HVACCandidateText.context(.upperWall), "Upper wall")
        XCTAssertEqual(HVACCandidateText.context(.lowerWall), "Lower wall")
        XCTAssertEqual(HVACCandidateText.context(.floor), "Floor")
        XCTAssertEqual(HVACCandidateText.context(.furnitureHeightSurface), "Furniture height surface")
        XCTAssertEqual(HVACCandidateText.context(.unknown), "Location unknown")
    }

    /// Spec §35 and §41: the choices and their defaults.
    func testTypeChoices() {
        XCTAssertEqual(HVACCandidateText.typeChoices.map(\.title), ["Supply", "Return", "Exhaust", "Unknown HVAC"])
        XCTAssertEqual(HVACCandidateText.typeChoices.map(\.value), [.supply, .returnAir, .exhaust, .unknown])
        XCTAssertEqual(HVACCandidateText.defaultType, .unknown)
    }

    /// Spec §139 text, verbatim.
    func testEmptyStateText() {
        XCTAssertEqual(HVACCandidateText.emptyTitle, "No HVAC features were detected automatically.")
        XCTAssertEqual(HVACCandidateText.emptyMessage, "You can add them manually.")
        XCTAssertEqual(HVACCandidateText.addFeature, "Add HVAC Feature")
        XCTAssertEqual(HVACCandidateText.addMissedFeature, "Add Missed HVAC Feature")
    }

    // MARK: - Resolved spots (spec §33, §166)

    private func hvac(at position: SIMD3<Float>, method: DetectionMethod) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: try SpatialTransform(translation: position), detectionMethod: method,
            userConfirmed: true, createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    /// Task 33 changed this: a candidate at a rejected spot is not offered as new, but it is
    /// listed under "Less likely" as "Rejected before" (an older record without a normal matches by place).
    func testCandidateNearASavedRejectedSpotIsNotOffered() {
        var annotations = noAnnotations
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(center: CodableVector3(SIMD3(0.1, 2.98, 0)), widthMeters: 0.6, heightMeters: 0.6, rejectedAt: Date())]
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent, upperWallGrille], context: room, annotations: annotations, locale: english)
        XCTAssertEqual(list.likely.map(\.id), [upperWallGrille.id])
        XCTAssertEqual(list.lessLikely.map(\.note), ["Rejected before"])
    }

    func testCandidateAtAConfirmedHVACIsNotListed() throws {
        var annotations = noAnnotations
        annotations.hvac = [try hvac(at: SIMD3(0, 2.95, 0.05), method: .visionAutomatic)]
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: annotations, locale: english)
        XCTAssertTrue(list.isEmpty)
    }

    /// A vent the user already placed by hand must not be suggested again.
    func testCandidateAtAManualHVACIsNotListed() throws {
        var annotations = noAnnotations
        annotations.hvac = [try hvac(at: SIMD3(3.9, 2.4, 0.1), method: .manual)]
        let list = HVACCandidateListBuilder.build(candidates: [upperWallGrille], context: room, annotations: annotations, locale: english)
        XCTAssertTrue(list.isEmpty)
    }

    func testCandidateOneMeterFromEveryResolvedSpotIsListed() throws {
        var annotations = noAnnotations
        annotations.hvac = [try hvac(at: SIMD3(1, 2.98, 0), method: .manual)]
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(center: CodableVector3(SIMD3(-1, 2.98, 0)), widthMeters: 0.6, heightMeters: 0.6, rejectedAt: Date())]
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: annotations, locale: english)
        XCTAssertEqual(list.count, 1)
    }

    /// Spec §41: the discharge pattern belongs to supplies only.
    func testDischargePatternIsKeptOnlyForSupplies() {
        XCTAssertTrue(HVACCandidateText.asksDischargePattern(for: .supply))
        XCTAssertFalse(HVACCandidateText.asksDischargePattern(for: .returnAir))
    }

    func testScreenTitles() {
        XCTAssertEqual(HVACCandidateText.confirmSheetTitle, "Confirm HVAC Feature")
        XCTAssertEqual(HVACCandidateText.manualNoteTitle, "Add an HVAC feature by hand")
        XCTAssertEqual(HVACCandidateText.errorTitle, "Something went wrong")
        XCTAssertEqual(HVACCandidateText.detectionPausedMessage, "Automatic detection is paused because saved annotations could not be read.")
    }

    // MARK: Task 18 rules

    private static func variant(of base: HVACCandidate, center: SIMD3<Float>? = nil, width: Float? = nil, height: Float? = nil, spread: Float? = nil) -> HVACCandidate {
        var copy = base
        copy.id = UUID()
        if let center { copy.center = CodableVector3(center) }
        if let width { copy.widthMeters = width }
        if let height { copy.heightMeters = height }
        if let spread { copy.positionSpreadMeters = spread }
        return copy
    }

    /// Owner data: several stable candidates had sides of 1 to 5 cm. They are not vents. Task 36:
    /// the longer side must be 0.12 m, and the shorter 0.05 m (a floor register can be that short).
    func testTooSmallCandidatesAreNotListedOrCounted() {
        let strip = Self.variant(of: ceilingVent, center: SIMD3(2, 2.98, 0), width: 0.04, height: 0.4)
        let knob = Self.variant(of: ceilingVent, center: SIMD3(-2, 2.98, 0), width: 0.10, height: 0.08)
        let list = HVACCandidateListBuilder.build(candidates: [strip, knob, ceilingVent], context: room, annotations: noAnnotations, locale: english)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.headline, "Possible features detected: 1")
        XCTAssertNil(list.row(for: strip.id))
        XCTAssertNil(list.row(for: knob.id))
        XCTAssertEqual(list.setAside.map(\.reason), [.tooSmall, .tooSmall])
    }

    /// Task 36: the owner's real register, fan, and floor supply were seen in parts, and their
    /// centers wandered 0.11 to 0.19 m within the vent. Unsteady no longer moves a candidate to
    /// "Less likely", and no note says so: a calm row has two lines.
    func testUnsteadyCandidateKeepsItsPlaceWithoutANote() throws {
        let unsteady = Self.variant(of: ceilingVent, spread: 0.197)
        let list = HVACCandidateListBuilder.build(candidates: [unsteady], context: room, annotations: noAnnotations, locale: english)
        XCTAssertTrue(list.lessLikely.isEmpty)
        let row = try XCTUnwrap(list.likely.first)
        XCTAssertNil(row.note)
        XCTAssertEqual(row.score.level, .high)
        XCTAssertNil(HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: noAnnotations, locale: english).likely.first?.note)
    }

    /// Ceiling first, then upper wall, then the rest by score, whatever the scores are.
    func testMainSectionIsOrderedCeilingThenUpperWallThenScore() {
        // The upper wall grille scores 75 and the ceiling vent without grille and plane agreement
        // 70, yet the ceiling vent is listed first.
        var plain = Self.variant(of: ceilingVent)
        plain.meanGrilleScore = nil
        plain.meanPlaneFitErrorMeters = 0.1
        // Task 41: 0.61 m square without a grille is a ceiling tile and would lose 50 points.
        plain.widthMeters = 0.45
        plain.heightMeters = 0.45
        var wallWithGrille = Self.variant(of: upperWallGrille)
        wallWithGrille.meanGrilleScore = 0.9
        let lowerWall = HVACCandidateListBuilderTests.candidate(center: SIMD3(-3.99, 1.2, 0), normal: SIMD3(1, 0, 0))
        let list = HVACCandidateListBuilder.build(candidates: [lowerWall, wallWithGrille, plain], context: room, annotations: noAnnotations, locale: english)
        XCTAssertEqual(list.likely.map(\.contextText), ["Ceiling", "Upper wall", "Lower wall"])
    }

    /// Numbers stay with their candidate while the screen is open: resolving 2 does not make 3 into 2.
    func testNumberingIsStableWhenACandidateIsResolved() throws {
        var numbering = HVACCandidateNumbering()
        let first = HVACCandidateListBuilder.build(candidates: [ceilingVent, upperWallGrille, tableTop], context: room, annotations: noAnnotations, numbering: &numbering, locale: english)
        XCTAssertEqual((first.likely + first.lessLikely).map(\.number), [1, 2, 3])
        let third = try XCTUnwrap(first.row(for: tableTop.id))
        let second = HVACCandidateListBuilder.build(candidates: [ceilingVent, tableTop], context: room, annotations: noAnnotations, numbering: &numbering, locale: english)
        XCTAssertEqual(second.row(for: tableTop.id)?.number, third.number)
        XCTAssertEqual(second.row(for: ceilingVent.id)?.number, 1)
        let newcomer = Self.variant(of: ceilingVent, center: SIMD3(-1.5, 2.98, 1))
        let third2 = HVACCandidateListBuilder.build(candidates: [ceilingVent, tableTop, newcomer], context: room, annotations: noAnnotations, numbering: &numbering, locale: english)
        XCTAssertEqual(third2.row(for: newcomer.id)?.number, 4, "a new candidate gets the next unused number")
    }

    func testThumbnailTexts() {
        XCTAssertEqual(HVACCandidateText.noPicture, "No picture was saved for this candidate.")
        XCTAssertEqual(HVACCandidateText.showInRoom, "Show in Room")
        XCTAssertEqual(HVACCandidateText.unsteadyNote, "Position was unsteady")
        XCTAssertEqual(HVACCandidateText.candidateTitle(3), "Candidate 3")
    }

    // MARK: Where it is, in plain words

    func testHeightAboveTheFloorIsSaidInPlainWords() throws {
        let list = HVACCandidateListBuilder.build(candidates: [upperWallGrille], context: room, annotations: noAnnotations, locale: english)
        XCTAssertEqual(try XCTUnwrap(list.likely.first).heightText, "About 2.4 m above the floor")
        XCTAssertEqual(HVACCandidateText.heightAboveFloor(centerY: 0.749, floorY: 0, locale: english), "About 0.7 m above the floor")
        XCTAssertEqual(HVACCandidateText.heightAboveFloor(centerY: 1.26, floorY: 0, locale: Locale(identifier: "de_DE")), "About 1,3 m above the floor")
    }

    func testHeightTextWithoutAFloorOrBelowItIsLeftOut() throws {
        XCTAssertNil(HVACCandidateText.heightAboveFloor(centerY: 1.2, floorY: nil, locale: english))
        XCTAssertEqual(HVACCandidateText.heightAboveFloor(centerY: -0.02, floorY: 0, locale: english), "At floor level")
        XCTAssertNil(HVACCandidateText.heightAboveFloor(centerY: .nan, floorY: 0, locale: english))
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent], context: RoomSpatialContext(), annotations: noAnnotations, locale: english)
        XCTAssertNil(try XCTUnwrap(list.likely.first ?? list.lessLikely.first).heightText)
    }
}

// MARK: - Task 33: the room remembers

extension HVACCandidateListBuilderTests {
    private var scanDate: Date { Date(timeIntervalSince1970: 1_790_000_000) }

    func testARejectedSpotIsNotOfferedAgainButListedAsRejectedBefore() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        let rejection = RejectedHVACCandidate(rejecting: ceilingVent, scanCompletedAt: scanDate, at: scanDate)
        annotations.rejectedHVACCandidates = [rejection]
        var seenAgain = ceilingVent
        seenAgain.id = UUID()
        seenAgain.center = CodableVector3(x: 0.1, y: 2.98, z: 0.1)
        let list = HVACCandidateListBuilder.build(candidates: [seenAgain, upperWallGrille], context: room, annotations: annotations, roomScanCompletedAt: scanDate, locale: english)
        XCTAssertEqual(list.likely.map(\.id), [upperWallGrille.id], "not offered as new")
        let row = try XCTUnwrap(list.lessLikely.first)
        XCTAssertEqual(row.note, "Rejected before")
        XCTAssertEqual(row.rejectedBefore, rejection.id, "can be brought back")
        XCTAssertEqual(list.count, 1, "not counted as a possible vent")
        XCTAssertEqual(list.headline, "Possible features detected: 1")
    }

    /// After leaving the screen the rejected candidate is gone from the detector's list; the
    /// record kept with the rejection still shows it.
    func testARejectedCandidateIsListedFromItsRecordAlone() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        let rejection = RejectedHVACCandidate(rejecting: ceilingVent, scanCompletedAt: scanDate, at: scanDate)
        annotations.rejectedHVACCandidates = [rejection]
        let list = HVACCandidateListBuilder.build(candidates: [], context: room, annotations: annotations, roomScanCompletedAt: scanDate, locale: english)
        XCTAssertFalse(list.isEmpty)
        XCTAssertEqual(list.lessLikely.map(\.id), [ceilingVent.id])
        XCTAssertEqual(list.lessLikely.first?.note, "Rejected before")
        XCTAssertEqual(list.count, 0)
    }

    func testACandidateFacingAnotherWayIsAnotherThing() {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(rejecting: ceilingVent, scanCompletedAt: scanDate, at: scanDate)]
        var wallFacing = ceilingVent
        wallFacing.id = UUID()
        wallFacing.normal = CodableVector3(x: -1, y: 0, z: 0)
        let list = HVACCandidateListBuilder.build(candidates: [wallFacing], context: room, annotations: annotations, roomScanCompletedAt: scanDate, locale: english)
        XCTAssertNotNil((list.likely + list.lessLikely).first { $0.id == wallFacing.id && $0.rejectedBefore == nil })
    }

    /// After a rescan with a new coordinate frame the old positions mean other places.
    func testARejectionOfAnotherScanIsNotCompared() {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(rejecting: ceilingVent, scanCompletedAt: scanDate, at: scanDate)]
        var seenAgain = ceilingVent
        seenAgain.id = UUID()
        let list = HVACCandidateListBuilder.build(candidates: [seenAgain], context: room, annotations: annotations, roomScanCompletedAt: scanDate.addingTimeInterval(3600), locale: english)
        XCTAssertEqual(list.likely.map(\.id), [seenAgain.id])
        XCTAssertTrue(list.lessLikely.isEmpty, "the old record is not listed either")
    }

    func testACandidateWithinThirtyCentimetersOfASavedVentIsNotOffered() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.hvac = [try hvac(at: SIMD3(0.25, 2.98, 0), method: .manual)]
        XCTAssertTrue(HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: annotations, locale: english).isEmpty)
        annotations.hvac = [try hvac(at: SIMD3(0.4, 2.98, 0), method: .manual)]
        XCTAssertEqual(HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: annotations, locale: english).count, 1)
    }

    func testRowsSayWhatWasLearned() throws {
        let entries = (0..<5).map { index in
            HVACAnswerEntry(date: scanDate.addingTimeInterval(Double(index)), projectID: UUID(), roomID: UUID(), outcome: .rejected, assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling))
        } + (0..<5).map { index in
            HVACAnswerEntry(date: scanDate.addingTimeInterval(10 + Double(index)), projectID: UUID(), roomID: UUID(), outcome: .confirmed, assignedType: .supply, facts: HVACAnswerFacts(surfaceContext: .upperWall))
        }
        let scorer = HVACCandidateScorer(answers: HVACAnswerModel(log: HVACAnswerLog(entries: entries)))
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: RoomAnnotations(roomID: UUID()), scorer: scorer, locale: english)
        let row = try XCTUnwrap((list.likely + list.lessLikely).first)
        XCTAssertEqual(row.reasons, ["0 of your 5 answers about things on the ceiling were vents."])
        XCTAssertNotNil(row.score.components["learnedFromAnswers"])
    }
}
