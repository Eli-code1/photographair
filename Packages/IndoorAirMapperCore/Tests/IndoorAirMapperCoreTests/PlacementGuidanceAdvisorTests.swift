import XCTest
import simd
@testable import IndoorAirMapperCore

final class PlacementGuidanceAdvisorTests: XCTestCase {
    private let date = PlacementTestRooms.date
    private let g = PlacementGuidance.generalGuidance

    private func advise(_ geometry: RoomGeometry?, hvac: [HVACAnnotation] = [], samplers: [SamplerAnnotation] = [], kind: String? = "Apollo") -> PlacementGuidanceResult {
        let roomID = PlacementTestRooms.roomID
        return PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, samplers: samplers, hvac: hvac),
            samplerKind: kind, now: date
        )
    }

    private func check(_ suggestion: PlacementGuidanceSuggestion, _ principle: PlacementPrinciple) throws -> PlacementPrincipleCheck {
        try XCTUnwrap(suggestion.whyHere.first { $0.principle == principle })
    }

    private func sampler(at position: SIMD3<Float>) throws -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: "S-1", samplerType: "Apollo", transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    func testDemoClassroomGivesThreeSpacedRepeatableSuggestions() throws {
        let bundle = DemoClassroom.make(now: date)
        func run() -> PlacementGuidanceResult {
            PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "AerosolSense", now: date)
        }
        let result = run()
        XCTAssertEqual(result, run())
        XCTAssertEqual(result.guidanceName, "generalGuidance")
        XCTAssertEqual(result.guidanceVersion, 6, "version 6 since task 49")
        XCTAssertEqual(result.suggestions.count, 3)
        XCTAssertTrue(["Best spot", "Best available spot"].contains(result.suggestions[0].label))
        XCTAssertEqual(result.suggestions.dropFirst().map(\.label), ["Also good", "Also good"])
        // Task 143 moves each suggestion after the rules were measured, so the device's footprint stands where it fit
        // (`centered`): by the intake's offset from the middle of the drawn device, turned the way it faces. That is
        // about 5 cm for an AerosolSense since task 148 (its cap is 3.5 cm forward of the middle and 3 cm right), so two
        // suggestions spaced at the limit where they were measured can end up to twice that closer.
        let description = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        let box = SamplerCatalog.boundingBox(of: description.parts)
        let shift = simd_length(SIMD2((box.min.x + box.max.x) / 2 - description.intakePoint.x, (box.min.z + box.max.z) / 2 - description.intakePoint.z))
        XCTAssertLessThan(shift, 0.06)
        for (index, first) in result.suggestions.enumerated() {
            XCTAssertFalse(first.whyHere.contains { $0.mark == .notSuggested })
            XCTAssertEqual(first.whyHere.count, 10)
            for second in result.suggestions.dropFirst(index + 1) {
                XCTAssertGreaterThanOrEqual(simd_distance(first.basePosition.simd, second.basePosition.simd), Float(g.minimumSpacingBetweenSuggestionsMeters) - 2 * shift - 1e-4)
            }
            for placed in bundle.annotations.samplers {
                XCTAssertGreaterThanOrEqual(simd_distance(first.intakePosition.simd, placed.transform.position), Float(g.otherSamplerMinimumMeters))
            }
        }
    }

    func testFloorSpotsProposeTheBestHeightOnAStand() throws {
        let result = advise(try AirflowTestRooms.standardRoom())
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertTrue(first.needsStand)
        XCTAssertEqual(first.intakeHeightAboveFloorMeters, g.bestIntakeHeightMeters, accuracy: 1e-6)
        XCTAssertEqual(first.baseHeightAboveFloorMeters, PlacementFactsBuilder.rounded(g.bestIntakeHeightMeters - 0.069), accuracy: 1e-6)
        XCTAssertEqual(first.basePosition.y, Float(first.baseHeightAboveFloorMeters), accuracy: 1e-3)
    }

    func testALowCeilingLowersTheStand() throws {
        let low = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 6, length: 6, height: 1.1), capturedAt: date)
        let first = try XCTUnwrap(advise(low, kind: "Apollo").suggestions.first)
        // The Apollo on its tripod mount is 0.124 m tall with its intake 0.069 m above its base: its top must stay
        // under the 1.1 m ceiling. (An AerosolSense cannot go on a stand, guidance version 5.)
        XCTAssertEqual(first.intakeHeightAboveFloorMeters, 1.1 - 0.124 + 0.069, accuracy: 0.011)
    }

    func testTableSpotHeightDependsOnTheSampler() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        let room = try XCTUnwrap(PlacementGeometry(geometry: try AirflowTestRooms.standardRoom(objects: [table]), annotations: RoomAnnotations(roomID: UUID())))
        let candidate = try XCTUnwrap(PlacementCandidateGenerator.allCandidates(in: room, footprint: .forKind("Apollo")).first { $0.supportingObject != nil })
        let apollo = try XCTUnwrap(PlacementGuidanceMeasure.spot(for: candidate, in: room, sampler: SamplerDimensions.apollo, standHeightRange: nil, guidance: g))
        let aerosol = try XCTUnwrap(PlacementGuidanceMeasure.spot(for: candidate, in: room, sampler: SamplerDimensions.aerosolSense, standHeightRange: nil, guidance: g))
        XCTAssertEqual(apollo.intakeHeightAboveFloorMeters, 0.75 + 0.067, accuracy: 1e-5, "on a top it stands on its rubber feet")
        XCTAssertEqual(aerosol.intakeHeightAboveFloorMeters, 0.75 + 0.368, accuracy: 1e-5)
        XCTAssertFalse(apollo.onStand)
        XCTAssertNil(PlacementGuidanceMeasure.spot(for: candidate, in: room, sampler: nil, standHeightRange: nil, guidance: g), "unknown type on a top")
    }

    func testTinyRoomRelaxesTheWallRuleFirstAndSaysSo() throws {
        // 0.5 m wide: too narrow for a stand's feet, so only the table top is left, and it is within 0.3 m of a wall.
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(0.45, 0.75, 0.6))
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 0.5, length: 1.5, height: 2.5), objects: [table], capturedAt: date)
        let result = advise(geometry)
        XCTAssertEqual(result.relaxedPrinciples, [.wallsAndCorners])
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertEqual(first.relaxedPrinciples, [.wallsAndCorners])
        XCTAssertTrue(try check(first, .wallsAndCorners).sentence.contains("relaxed"))
        XCTAssertEqual(try check(first, .wallsAndCorners).mark, .weak)
        XCTAssertTrue(result.summary.contains("walls and corners was relaxed"), result.summary)
    }

    func testRelaxationFollowsTheOrderSixFourFiveTwo() {
        func checks(_ broken: [PlacementPrinciple]) -> [PlacementPrincipleCheck] {
            PlacementPrinciple.allCases.map { PlacementPrincipleCheck($0, broken.contains($0) ? .notSuggested : .fits, meters: nil, sentence: "x.", credit: 1) }
        }
        let order = g.relaxationOrder
        XCTAssertEqual(order, [6, 4, 5, 2])
        // A breaks 4 and 5, B breaks 2: relaxing 6, then 4, is not enough; 5 brings A back before 2 is ever relaxed.
        let a = PlacementGuidanceAdvisor.relax([checks([.nearPeople, .doorsAndWindows]), checks([.supplyStream])], order: order)
        XCTAssertEqual(a.kept, [0])
        XCTAssertEqual(a.relaxed, [.wallsAndCorners, .nearPeople, .doorsAndWindows])
        // Nothing broken: nothing relaxed.
        let b = PlacementGuidanceAdvisor.relax([checks([]), checks([.wallsAndCorners])], order: order)
        XCTAssertEqual(b.kept, [0])
        XCTAssertEqual(b.relaxed, [])
        // Principles 1, 7 and 9 are never relaxed.
        for never in [PlacementPrinciple.breathingHeight, .freeAir, .stableAndReachable] {
            let c = PlacementGuidanceAdvisor.relax([checks([never, .wallsAndCorners])], order: order)
            XCTAssertEqual(c.kept, [])
            XCTAssertEqual(c.relaxed, [])
        }
    }

    func testRoomsWithoutVentsOrSeatsSayWhatWasNotKnown() throws {
        let noVents = advise(try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("chair", center: SIMD3(1, 0.45, 1), size: SIMD3(0.5, 0.9, 0.5))]))
        XCTAssertTrue(noVents.notKnown.contains(PlacementGuidanceAdvisor.noVentsSentence))
        XCTAssertEqual(PlacementGuidanceAdvisor.noVentsSentence, "No vents are marked in this room, so the air supply was not considered. Mark the vents for a better suggestion.")
        let first = try XCTUnwrap(noVents.suggestions.first)
        XCTAssertEqual(try check(first, .supplyStream).mark, .notKnown)
        XCTAssertEqual(try check(first, .towardReturn).mark, .notKnown)
        XCTAssertNotEqual(try check(first, .nearPeople).mark, .notKnown)

        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 0), pattern: .downward)
        let noSeats = advise(try AirflowTestRooms.standardRoom(), hvac: [supply])
        XCTAssertTrue(noSeats.notKnown.contains { $0.hasPrefix("No seats were found") })
        XCTAssertFalse(noSeats.notKnown.contains(PlacementGuidanceAdvisor.noVentsSentence))
        XCTAssertEqual(try check(try XCTUnwrap(noSeats.suggestions.first), .nearPeople).mark, .notKnown)

        let neither = advise(try AirflowTestRooms.standardRoom())
        XCTAssertTrue(neither.notKnown.contains(PlacementGuidanceAdvisor.noVentsSentence))
        XCTAssertTrue(neither.notKnown.contains { $0.hasPrefix("No seats were found") })
        XCTAssertFalse(neither.suggestions.isEmpty)
    }

    func testSupplyPointingAtASpotRemovesItUnlessSomethingIsInBetween() throws {
        // A wall supply at 1.2 m throwing along +X; the spot is 2.5 m away on that line.
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 1.2, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let spotPoint = SIMD3<Float>(-1.4, 0, 0)
        func supplyCheck(objects: [RoomObject]) throws -> PlacementPrincipleCheck {
            let geometry = try AirflowTestRooms.standardRoom(objects: objects)
            let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: UUID(), hvac: [supply])))
            let candidate = PlacementCandidate(position: spotPoint, surfaceHeightAboveFloorMeters: 0, supportingObject: nil)
            let spot = try XCTUnwrap(PlacementGuidanceMeasure.spot(for: candidate, in: room, sampler: SamplerDimensions.apollo, standHeightRange: nil, guidance: g))
            let checks = PlacementGuidanceMeasure.checks(for: spot, in: room, sampler: SamplerDimensions.apollo, guidance: g)
            return try XCTUnwrap(checks.first { $0.principle == .supplyStream })
        }
        let open = try supplyCheck(objects: [])
        XCTAssertEqual(open.mark, .notSuggested)
        XCTAssertTrue(open.sentence.contains("air stream"), open.sentence)
        let screen = try AirflowTestRooms.object("storage", center: SIMD3(-2.6, 0.9, 0), size: SIMD3(0.4, 1.8, 1.0))
        XCTAssertEqual(try supplyCheck(objects: [screen]).mark, .fits)
    }

    func testASecondSamplerKeepsItsDistanceFromTheFirst() throws {
        let placed = try sampler(at: SIMD3(0, 1.2, 0))
        let result = advise(try AirflowTestRooms.standardRoom(), samplers: [placed])
        XCTAssertFalse(result.suggestions.isEmpty)
        for suggestion in result.suggestions {
            XCTAssertGreaterThanOrEqual(simd_distance(suggestion.intakePosition.simd, SIMD3(0, 1.2, 0)), Float(g.otherSamplerMinimumMeters))
        }
    }

    func testNoGeometryAsksForAScan() {
        let result = advise(nil)
        XCTAssertTrue(result.suggestions.isEmpty)
        XCTAssertEqual(result.summary, "Scan the room first to get suggested placements.")
    }

    func testNoScoreOrPercentAnywhere() throws {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "Apollo", now: date)
        let json = String(decoding: try JSONCoding.encoder().encode(result), as: UTF8.self)
        for text in [json, result.summary, result.note] + result.notKnown + result.suggestions.flatMap({ [$0.sentence] + $0.whyHere.map(\.sentence) }) {
            XCTAssertFalse(text.contains("%"), text)
            XCTAssertFalse(text.lowercased().contains("score"), text)
            XCTAssertFalse(text.lowercased().contains("credit"), text)
            XCTAssertFalse(text.lowercased().contains("rank"), text)
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
        XCTAssertEqual(result.note, "A suggestion from general practice for room air sampling. It is not a measurement and not proven for every room. You decide.")
    }

    func testTheSentenceIsBuiltFromMeasuredFacts() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, -2), pattern: .downward)
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(1.5, 0.45, 1.5), size: SIMD3(0.5, 0.9, 0.5))
        let result = advise(try AirflowTestRooms.standardRoom(objects: [chair]), hvac: [supply])
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertTrue(first.sentence.hasPrefix("At breathing height"), first.sentence)
        let supplyMeters = try XCTUnwrap(try check(first, .supplyStream).measuredMeters)
        XCTAssertTrue(first.sentence.contains("\(PlacementGuidanceText.meters(supplyMeters)) m from the supply vent"), first.sentence)
    }

    func testAcceptedSuggestionProvenanceAndOldFilesStillDecode() throws {
        let result = advise(try AirflowTestRooms.standardRoom())
        let first = try XCTUnwrap(result.suggestions.first)
        let provenance = PlacementGuidanceAdvisor.provenance(accepting: first, from: result)
        XCTAssertEqual(provenance.placementMethod, .manualEntry)
        // Version 6 since task 49: the version recorded is the one that made the suggestion.
        XCTAssertEqual(provenance.suggestion, PlacementSuggestionRecord(guidanceName: "generalGuidance", guidanceVersion: 6, relaxedPrinciples: []))
        let decoded = try JSONCoding.decoder().decode(AnnotationProvenance.self, from: try JSONCoding.encoder().encode(provenance))
        XCTAssertEqual(decoded, provenance)
        let old = #"{"placementMethod":"lidarRaycast","classificationMethod":"userEntered","detectionMethod":"manual","estimated":false,"trackingQualityAtPlacement":"normal"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AnnotationProvenance.self, from: Data(old.utf8)).suggestion)
    }

    // MARK: - Without a tripod

    private func adviseWithoutStand(_ geometry: RoomGeometry, kind: String = "Apollo", hvac: [HVACAnnotation] = []) -> PlacementGuidanceResult {
        let roomID = PlacementTestRooms.roomID
        return PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
            samplerKind: kind, standAvailable: false, now: date
        )
    }

    func testWithoutAStandATableTopIsSuggestedAtTheHeightItGives() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        let result = adviseWithoutStand(try AirflowTestRooms.standardRoom(objects: [table]))
        XCTAssertFalse(result.standAvailable)
        XCTAssertFalse(result.suggestions.isEmpty)
        for suggestion in result.suggestions {
            XCTAssertFalse(suggestion.needsStand)
            XCTAssertEqual(suggestion.supportingObjectID, table.id)
            XCTAssertEqual(suggestion.intakeHeightAboveFloorMeters, 0.82, accuracy: 0.005)
            XCTAssertTrue(suggestion.sentence.hasPrefix("On the table, intake 0.8 m above the floor"), suggestion.sentence)
        }
    }

    func testWithoutAStandAndWithoutFurnitureNothingIsSuggestedAndTheResultSaysWhy() throws {
        let result = adviseWithoutStand(try AirflowTestRooms.standardRoom())
        XCTAssertTrue(result.suggestions.isEmpty)
        XCTAssertEqual(result.summary, "No table or shelf at a usable height was found, so without a tripod the sampler would stand on the floor, below breathing height.")
    }

    func testWithAStandOneFurnitureTopIsKeptAsTheNoTripodAlternative() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(-2, 0.375, 1.5), size: SIMD3(1.6, 0.75, 0.8))
        let result = advise(try AirflowTestRooms.standardRoom(objects: [table]), kind: "Apollo")
        XCTAssertTrue(result.standAvailable)
        XCTAssertEqual(result.suggestions.count, 3)
        XCTAssertTrue(result.suggestions[0].needsStand)
        let onTable = result.suggestions.filter { $0.supportingObjectID == table.id }
        XCTAssertEqual(onTable.count, 1)
        XCTAssertEqual(onTable.first?.label, "Also good")
        XCTAssertEqual(onTable.first?.note, "No tripod needed")
        XCTAssertTrue(result.suggestions.filter { $0.supportingObjectID == nil }.allSatisfy { $0.note == nil })
        // The spacing holds between picks of the same kind; the alternative may stand closer (version 2).
        let stands = result.suggestions.filter { $0.supportingObjectID == nil }
        for (index, first) in stands.enumerated() {
            for second in stands.dropFirst(index + 1) {
                XCTAssertGreaterThanOrEqual(simd_distance(first.basePosition.simd, second.basePosition.simd), Float(g.minimumSpacingBetweenSuggestionsMeters))
            }
        }
    }

    func testAFurnitureTopThatBreaksARuleIsNotForcedIn() throws {
        // A table with its top above the reachable limit for the AerosolSense intake (1.5 + 0.368 > 1.8).
        let high = try AirflowTestRooms.object("storage", center: SIMD3(-2, 0.75, 1.5), size: SIMD3(1.0, 1.5, 0.5))
        let result = advise(try AirflowTestRooms.standardRoom(objects: [high]), kind: "AerosolSense")
        XCTAssertTrue(result.suggestions.allSatisfy { $0.supportingObjectID == nil })
    }

    // MARK: - Version 2

    func testVersionTwoTableHasTheNewNumbers() {
        // Version 6 (task 49) keeps the numbers of version 2.
        XCTAssertEqual(g.version, 6)
        XCTAssertEqual(g.lowestFurnitureIntakeWithoutStandMeters, 0.40)
        XCTAssertEqual(g.relaxationOrderWithoutStand, [6, 4, 5, 2, 1])
        XCTAssertEqual(g.relaxationOrder, [6, 4, 5, 2])
    }

    func testTheNoTripodAlternativeMayStandCloserThanTheSpacing() throws {
        // A coffee table right next to the middle of a small room, where the best stand spot is.
        // 0.66 m high, so an Apollo on it has its intake at 0.72 m, within the acceptable height.
        let table = try AirflowTestRooms.object("table", center: SIMD3(0.8, 0.33, 0), size: SIMD3(1.0, 0.66, 0.6))
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(-1.8, 0.45, 1.3), size: SIMD3(0.5, 0.9, 0.5))
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 5, length: 4, height: 2.5), objects: [table, chair], capturedAt: date)
        let result = advise(geometry, kind: "Apollo")
        let alternative = try XCTUnwrap(result.suggestions.first { $0.note == "No tripod needed" })
        XCTAssertEqual(alternative.supportingObjectID, table.id)
        XCTAssertEqual(result.suggestions.filter { $0.note != nil }.count, 1)
        let stands = result.suggestions.filter { $0.supportingObjectID == nil }
        for (index, first) in stands.enumerated() {
            for second in stands.dropFirst(index + 1) {
                XCTAssertGreaterThanOrEqual(simd_distance(first.basePosition.simd, second.basePosition.simd), Float(g.minimumSpacingBetweenSuggestionsMeters))
            }
        }
        XCTAssertTrue(alternative.whyHere.allSatisfy { $0.mark != .notSuggested })
    }

    func testWithoutATripodALowCoffeeTableIsTheBestAvailableSpot() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0.5, 0.26, 0), size: SIMD3(1.0, 0.52, 0.6))
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 5, length: 4, height: 2.5), objects: [table], capturedAt: date)
        let result = adviseWithoutStand(geometry, kind: "Apollo")
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertEqual(first.label, "Best available spot")
        XCTAssertEqual(first.supportingObjectID, table.id)
        XCTAssertEqual(first.intakeHeightAboveFloorMeters, 0.52 + 0.067, accuracy: 0.006)
        XCTAssertTrue(first.sentence.hasPrefix("Lower than breathing height. A tripod or a higher table would be better."), first.sentence)
        XCTAssertEqual(try check(first, .breathingHeight).mark, .weak)
        // Only the rule the table actually breaks is named, although 6, 4, 5, 2 were relaxed before it.
        XCTAssertEqual(result.relaxedPrinciples, [.breathingHeight])
        XCTAssertTrue(result.summary.contains("the rule for breathing height was relaxed"), result.summary)
        XCTAssertTrue(result.suggestions.allSatisfy { $0.supportingObjectID != nil }, "the floor is never relaxed")
    }

    func testWithoutATripodATableBelowTheLowestIntakeIsNotSuggested() throws {
        let low = try AirflowTestRooms.object("table", center: SIMD3(0.5, 0.15, 0), size: SIMD3(1.0, 0.30, 0.6))
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 5, length: 4, height: 2.5), objects: [low], capturedAt: date)
        // Apollo intake 0.30 + 0.067 = 0.37 m, below 0.40 m.
        let result = adviseWithoutStand(geometry, kind: "Apollo")
        XCTAssertTrue(result.suggestions.isEmpty)
    }

    func testWithATripodBreathingHeightIsNeverRelaxed() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.26, 0), size: SIMD3(0.45, 0.52, 0.6))
        // Too narrow for a stand's feet: only the coffee table is a candidate, and it is too low.
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 0.55, length: 1.5, height: 2.5), objects: [table], capturedAt: date)
        let result = advise(geometry, kind: "Apollo")
        XCTAssertTrue(result.suggestions.isEmpty)
        XCTAssertFalse(result.relaxedPrinciples.contains(.breathingHeight))
    }

    func testTheSummaryNamesThePlacedSamplerThatRemovedTheLastSpots() throws {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(
            roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
            samplerKind: "Apollo", standAvailable: false, now: date
        )
        XCTAssertTrue(result.suggestions.isEmpty)
        XCTAssertTrue(result.summary.contains("within 2.0 m of sampler AE-104"), result.summary)
    }

    func testLargeRoomIsFast() throws {
        var objects: [RoomObject] = []
        for index in 0..<30 {
            let category = index.isMultiple(of: 3) ? "chair" : (index.isMultiple(of: 2) ? "storage" : "table")
            objects.append(try AirflowTestRooms.object(category, center: SIMD3(Float(index % 6) * 3 - 7.5, 0.375, Float(index / 6) * 3.5 - 7), size: SIMD3(1.2, 0.75, 0.7)))
        }
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 20, length: 20, height: 3), objects: objects, capturedAt: date)
        let hvac = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-5, 3, -5), pattern: .fourWay),
            try AirflowTestRooms.vent(.supply, at: SIMD3(5, 3, 5), pattern: .downward, direction: SIMD3(0, -1, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(9.9, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        let roomID = PlacementTestRooms.roomID
        var work = PlacementGuidanceMeasure.Work()
        let start = Date()
        let result = PlacementGuidanceAdvisor.evaluate(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
            samplerKind: "Apollo", standHeightRange: nil, guidance: g, now: date, work: &work
        )
        // Only catches a disaster: the Mac running the tests is often loaded by other work (audit TEST-12: 10 s could
        // still be reached under load; the work counts below are the real measure).
        XCTAssertLessThan(Date().timeIntervalSince(start), 120)
        XCTAssertEqual(result.suggestions.count, 3)
        // The work itself: every spot is measured once, plus once more for each of the three picks. The costly
        // tests run only where they can matter (inside a supply's stream cone, or objects within reach of the intake).
        XCTAssertGreaterThan(work.spots, 1000)
        XCTAssertLessThan(work.lineOfSightTests, work.spots / 5)
        XCTAssertLessThan(work.objectDistanceTests, work.spots)
    }
}
