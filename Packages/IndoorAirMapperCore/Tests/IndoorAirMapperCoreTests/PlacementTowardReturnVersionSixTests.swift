import XCTest
import simd
@testable import IndoorAirMapperCore

/// Guidance version 6 (task 49): nearness to the return or exhaust is the strongest reason of the ranking and counts
/// by degree. The rules that remove spots do not change.
final class PlacementTowardReturnVersionSixTests: XCTestCase {
    private let date = PlacementTestRooms.date
    private let g = PlacementGuidance.generalGuidance

    // MARK: The table

    func testTheTableIsVersionSixWithTheNewWeights() {
        XCTAssertEqual(g.version, 6)
        let w = g.weights
        XCTAssertEqual(w.towardReturn, 25)
        XCTAssertEqual(w.supplyStream, 20)
        XCTAssertEqual(w.breathingHeight, 20)
        XCTAssertEqual(w.nearPeople, 15)
        XCTAssertEqual(w.doorsAndWindows, 8)
        XCTAssertEqual(w.wallsAndCorners, 7)
        XCTAssertEqual(w.otherSources, 3)
        XCTAssertEqual(w.central, 2)
        XCTAssertEqual(PlacementPrinciple.allCases.map { w.weight(of: $0) }.reduce(0, +), 100, accuracy: 1e-9)
        let strongest = PlacementPrinciple.allCases.max { w.weight(of: $0) < w.weight(of: $1) }
        XCTAssertEqual(strongest, .towardReturn)
    }

    func testTheReadingOfWhereTheAirLeavesIsOnePlaceInTheTable() {
        XCTAssertEqual(g.ventTypesWhereAirLeaves, [.returnAir, .exhaust])
    }

    // MARK: Credit by degree

    private func credit(_ sinkMeters: Double, supply: Double? = 20) -> Double {
        PlacementPrinciples.towardReturn(nearestSinkMeters: sinkMeters, nearestSupplyMeters: supply, g).credit
    }

    func testTheCreditFollowsTheDistanceToTheReturn() {
        let expected: [(Double, Double)] = [
            (0.3, 0.25), (0.5, 0.5), (0.75, 0.5), (1.0, 1.0), (1.5, 1.0), (2.0, 1.0), (3.5, 0.625), (5.0, 0.25), (8.0, 0.25),
        ]
        for (meters, share) in expected {
            XCTAssertEqual(credit(meters), share, accuracy: 1e-9, "at \(meters) m")
            XCTAssertEqual(credit(meters, supply: nil), share, accuracy: 1e-9, "at \(meters) m, no supply")
        }
    }

    func testTheMarksStayPlain() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 0.3, nearestSupplyMeters: 20, g).mark, .weak)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 0.75, nearestSupplyMeters: 20, g).mark, .weak)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 1.0, nearestSupplyMeters: 20, g).mark, .fits)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 3.5, nearestSupplyMeters: 20, g).mark, .fits)
        // Task 50: from 4.0 m, where the share has fallen to half, the mark says weak.
        XCTAssertEqual(g.returnFitsUpToMeters, 4.0)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 4.0, nearestSupplyMeters: 20, g).credit, 0.5, accuracy: 1e-9)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 3.99, nearestSupplyMeters: 20, g).mark, .fits)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 4.0, nearestSupplyMeters: 20, g).mark, .weak)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 5.0, nearestSupplyMeters: 20, g).mark, .weak)
        XCTAssertEqual(g.version, 6, "the mark changes, the ranking does not")
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 8.0, nearestSupplyMeters: 20, g).mark, .weak, "far from where the air leaves")
    }

    func testNearerToASupplyThanToEveryReturnEarnsAtMostHalf() {
        let p = PlacementPrinciples.self
        let supplySide = p.towardReturn(nearestSinkMeters: 1.5, nearestSupplyMeters: 1.2, g)
        XCTAssertEqual(supplySide.credit, 0.5, accuracy: 1e-9)
        XCTAssertEqual(supplySide.mark, .weak)
        XCTAssertTrue(supplySide.sentence.contains("supply side"), supplySide.sentence)
        // Below half already: the lower share stays.
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 0.3, nearestSupplyMeters: 0.2, g).credit, 0.25, accuracy: 1e-9)
        XCTAssertEqual(p.towardReturn(nearestSinkMeters: 8.0, nearestSupplyMeters: 6.0, g).credit, 0.25, accuracy: 1e-9)
    }

    func testTheWhyHereSentenceGivesTheDistanceToTheReturnAndToTheSupply() {
        let check = PlacementPrinciples.towardReturn(nearestSinkMeters: 1.6, sinkName: "Return 1", nearestSupplyMeters: 3.2, g)
        XCTAssertEqual(check.sentence, "It is 1.6 m from Return 1, where the air leaves the room, and 3.2 m from the nearest supply vent.")
        XCTAssertEqual(check.phrase, "1.6 m from the return, where the air leaves the room")
        let exhaust = PlacementPrinciples.towardReturn(nearestSinkMeters: 2.4, sinkName: "Exhaust 1", sinkIsExhaust: true, nearestSupplyMeters: nil, g)
        XCTAssertEqual(exhaust.phrase, "2.4 m from the exhaust, where the air leaves the room")
        XCTAssertFalse(exhaust.sentence.contains("supply"), exhaust.sentence)
        for token in ["%", "score", "\u{2014}", "m/s", "CFM", "ACH"] {
            XCTAssertFalse(check.sentence.contains(token))
        }
    }

    // MARK: In a room

    private func advise(_ geometry: RoomGeometry, hvac: [HVACAnnotation], kind: String = "Apollo", standAvailable: Bool = true, guidance: PlacementGuidance = .generalGuidance) -> PlacementGuidanceResult {
        let roomID = PlacementTestRooms.roomID
        return PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
            samplerKind: kind, standAvailable: standAvailable, guidance: guidance, now: date
        )
    }

    private func check(_ suggestion: PlacementGuidanceSuggestion, _ principle: PlacementPrinciple) throws -> PlacementPrincipleCheck {
        try XCTUnwrap(suggestion.whyHere.first { $0.principle == principle })
    }

    /// The owner's kind of room: a floor register at one end, a return high in the wall at the other.
    private func floorRegisterAndHighReturn() throws -> [HVACAnnotation] {
        [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3.5, 0.02, 0), pattern: .downward, surfaceNormal: SIMD3(0, 1, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.99, 2.2, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
    }

    func testTheBestSpotIsOnTheReturnSideAndItsSentenceNamesTheReturnFirst() throws {
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(0, 0.45, 1.5), size: SIMD3(0.5, 0.9, 0.5))
        let result = advise(try AirflowTestRooms.standardRoom(objects: [chair]), hvac: try floorRegisterAndHighReturn())
        XCTAssertEqual(result.guidanceVersion, 6)
        let first = try XCTUnwrap(result.suggestions.first)
        let toReturn = try XCTUnwrap(try check(first, .towardReturn).measuredMeters)
        let toSupply = try XCTUnwrap(try check(first, .supplyStream).measuredMeters)
        XCTAssertLessThan(toReturn, toSupply)
        XCTAssertTrue(first.sentence.hasPrefix("\(PlacementGuidanceText.meters(toReturn)) m from the return, where the air leaves the room"), first.sentence)
        let why = try check(first, .towardReturn).sentence
        XCTAssertTrue(why.contains("\(PlacementGuidanceText.meters(toReturn)) m from Return 1"), why)
        XCTAssertTrue(why.contains("\(PlacementGuidanceText.meters(toSupply)) m from the nearest supply vent"), why)
    }

    func testWithSeveralReturnsTheNearestCounts() throws {
        let hvac = try floorRegisterAndHighReturn() + [try AirflowTestRooms.vent(.exhaust, at: SIMD3(0, 2.2, -2.99), surfaceNormal: SIMD3(0, 0, 1))]
        let result = advise(try AirflowTestRooms.standardRoom(), hvac: hvac)
        XCTAssertFalse(result.suggestions.isEmpty)
        let sinks = hvac.filter { $0.type != .supply }.map(\.transform.position)
        for suggestion in result.suggestions {
            let nearest = sinks.map { Double(simd_distance($0, suggestion.intakePosition.simd)) }.min() ?? 0
            XCTAssertEqual(try XCTUnwrap(try check(suggestion, .towardReturn).measuredMeters), nearest, accuracy: 1e-4)
        }
    }

    func testWithoutAReturnThePrincipleIsLeftOutAndTheTextSaysSo() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.5, 0.02, 0), pattern: .downward, surfaceNormal: SIMD3(0, 1, 0))
        let result = advise(try AirflowTestRooms.standardRoom(), hvac: [supply])
        XCTAssertTrue(result.notKnown.contains("No return or exhaust is marked, so the suggestion leaves out the way air leaves the room."))
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertEqual(try check(first, .towardReturn).mark, .notKnown)
        XCTAssertFalse(first.sentence.contains("where the air leaves"), first.sentence)
    }

    func testChangingTheReadingInTheTableChangesWhichVentsCount() throws {
        var exhaustOnly = PlacementGuidance.generalGuidance
        exhaustOnly.ventTypesWhereAirLeaves = [.exhaust]
        let result = advise(try AirflowTestRooms.standardRoom(), hvac: try floorRegisterAndHighReturn(), guidance: exhaustOnly)
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertEqual(try check(first, .towardReturn).mark, .notKnown)
        XCTAssertTrue(result.notKnown.contains("No return or exhaust is marked, so the suggestion leaves out the way air leaves the room."))
    }

    // MARK: What is recorded

    func testVersionSixIsRecordedAndAnOlderVersionFiveRecordReadsAsBefore() throws {
        let result = advise(try AirflowTestRooms.standardRoom(), hvac: try floorRegisterAndHighReturn())
        let first = try XCTUnwrap(result.suggestions.first)
        let provenance = PlacementGuidanceAdvisor.provenance(accepting: first, from: result)
        XCTAssertEqual(provenance.suggestion, PlacementSuggestionRecord(guidanceName: "generalGuidance", guidanceVersion: 6, relaxedPrinciples: []))
        let old = #"{"placementMethod":"manualEntry","classificationMethod":"userEntered","detectionMethod":"notApplicable","estimated":true,"trackingQualityAtPlacement":"normal","#
            + #""suggestion":{"guidanceName":"generalGuidance","guidanceVersion":5,"relaxedPrinciples":[6],"suggestedByAppConfirmedByUser":true}}"#
        let decoded = try JSONCoding.decoder().decode(AnnotationProvenance.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.suggestion, PlacementSuggestionRecord(guidanceName: "generalGuidance", guidanceVersion: 5, relaxedPrinciples: [6]))
    }

    func testAboutThisGuidanceShowsVersionSixAndTheNewReason() throws {
        XCTAssertEqual(g.name, "generalGuidance")
        XCTAssertEqual(g.version, 6)
        let entry = try XCTUnwrap(g.about.first { $0.principle == .towardReturn })
        XCTAssertTrue(entry.text.contains("where the air leaves the room"), entry.text)
        XCTAssertFalse(entry.text.contains("\u{2014}"))
    }
}
