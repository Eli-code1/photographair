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
    func testTypeAndDischargeChoices() {
        XCTAssertEqual(HVACCandidateText.typeChoices.map(\.title), ["Supply", "Return", "Exhaust", "Unknown HVAC"])
        XCTAssertEqual(HVACCandidateText.typeChoices.map(\.value), [.supply, .returnAir, .exhaust, .unknown])
        XCTAssertEqual(HVACCandidateText.defaultType, .unknown)
        XCTAssertEqual(HVACCandidateText.dischargeChoices.map(\.title), ["Downward", "Four-way", "Linear / directional", "Custom", "Unknown"])
        XCTAssertEqual(HVACCandidateText.defaultDischargePattern, .unknown)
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

    func testCandidateNearASavedRejectedSpotIsNotListed() {
        var annotations = noAnnotations
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(center: CodableVector3(SIMD3(0.1, 2.98, 0)), widthMeters: 0.6, heightMeters: 0.6, rejectedAt: Date())]
        let list = HVACCandidateListBuilder.build(candidates: [ceilingVent, upperWallGrille], context: room, annotations: annotations, locale: english)
        XCTAssertEqual(list.likely.map(\.id), [upperWallGrille.id])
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
        XCTAssertEqual(HVACCandidateText.dischargePattern(for: .supply, chosen: .fourWay), .fourWay)
        XCTAssertEqual(HVACCandidateText.dischargePattern(for: .exhaust, chosen: .fourWay), .unknown)
        XCTAssertEqual(HVACCandidateText.dischargePattern(for: .unknown, chosen: .downward), .unknown)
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

    /// Owner data: several stable candidates had sides of 1 to 5 cm. They are not vents.
    func testTooSmallCandidatesAreNotListedOrCounted() {
        let tiny = Self.variant(of: ceilingVent, center: SIMD3(2, 2.98, 0), width: 0.05, height: 0.4)
        let list = HVACCandidateListBuilder.build(candidates: [tiny, ceilingVent], context: room, annotations: noAnnotations, locale: english)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.headline, "Possible features detected: 1")
        XCTAssertNil(list.row(for: tiny.id))
    }

    func testUnsteadyCandidateGoesToLessLikelyWithANote() throws {
        let unsteady = Self.variant(of: ceilingVent, spread: 0.197)
        let list = HVACCandidateListBuilder.build(candidates: [unsteady], context: room, annotations: noAnnotations, locale: english)
        XCTAssertTrue(list.likely.isEmpty)
        let row = try XCTUnwrap(list.lessLikely.first)
        XCTAssertEqual(row.note, "Position was unsteady")
        XCTAssertEqual(row.score.level, .high, "the score is kept; only the section changes")
        XCTAssertNil(HVACCandidateListBuilder.build(candidates: [ceilingVent], context: room, annotations: noAnnotations, locale: english).likely.first?.note)
    }

    /// Ceiling first, then upper wall, then the rest by score, whatever the scores are.
    func testMainSectionIsOrderedCeilingThenUpperWallThenScore() {
        // The upper wall grille scores 75 and the ceiling vent without grille and plane agreement
        // 70, yet the ceiling vent is listed first.
        var plain = Self.variant(of: ceilingVent)
        plain.meanGrilleScore = nil
        plain.meanPlaneFitErrorMeters = 0.1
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
