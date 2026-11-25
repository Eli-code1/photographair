import XCTest
import simd
@testable import IndoorAirMapperCore

/// "I have a tripod": on, the advisor's answer as it is; off, only spots that need no stand.
final class PlacementSuggestionRequestTests: XCTestCase {
    private let date = PlacementTestRooms.date

    private func demo(standAvailable: Bool, kind: String? = "Apollo") -> PlacementGuidanceResult {
        let bundle = DemoClassroom.make(now: date)
        return PlacementSuggestionRequest.advise(
            roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
            samplerKind: kind, standAvailable: standAvailable, now: date
        )
    }

    func testWithATripodTheAnswerIsTheAdvisorsOwn() {
        let bundle = DemoClassroom.make(now: date)
        let plain = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "Apollo", now: date)
        XCTAssertEqual(demo(standAvailable: true), plain)
    }

    /// A 5 m by 6 m room with a table in the middle, nothing else.
    private func tableRoom(standAvailable: Bool) throws -> PlacementGuidanceResult {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 5, length: 6, height: 2.7), objects: [table], capturedAt: date)
        return PlacementSuggestionRequest.advise(
            roomID: PlacementTestRooms.roomID, geometry: geometry, annotations: RoomAnnotations(roomID: PlacementTestRooms.roomID),
            samplerKind: "Apollo", standAvailable: standAvailable, now: date
        )
    }

    func testWithoutATripodNoSpotNeedsAStand() throws {
        XCTAssertTrue(try tableRoom(standAvailable: true).suggestions.contains { $0.needsStand }, "With a tripod the floor wins")
        let result = try tableRoom(standAvailable: false)
        XCTAssertFalse(result.suggestions.isEmpty, "The sampler fits on the table")
        XCTAssertTrue(result.suggestions.first?.surface.contains("table") == true, result.suggestions.first?.surface ?? "")
        XCTAssertTrue(result.suggestions.allSatisfy { !$0.needsStand })
        XCTAssertTrue(["Best spot", "Best available spot"].contains(result.suggestions[0].label))
        XCTAssertTrue(result.suggestions.dropFirst().allSatisfy { $0.label == "Also good" })
    }

    /// Audit PLACE-2: when the advisor itself finds nothing without a tripod, its own reason stays (the rule that removed
    /// the last spots), not a general sentence in its place.
    func testWithoutATripodAndNoSpotTheAdvisorsOwnReasonStays() throws {
        let bundle = DemoClassroom.make(now: date)
        let rooms: [(RoomGeometry, RoomAnnotations)] = [
            (bundle.geometry, bundle.annotations),
            (try AirflowTestRooms.standardRoom(), RoomAnnotations(roomID: PlacementTestRooms.roomID)),
        ]
        for (geometry, annotations) in rooms {
            let result = PlacementSuggestionRequest.advise(
                roomID: annotations.roomID, geometry: geometry, annotations: annotations, samplerKind: "Apollo", standAvailable: false, now: date
            )
            let own = PlacementGuidanceAdvisor.advise(
                roomID: annotations.roomID, geometry: geometry, annotations: annotations, samplerKind: "Apollo",
                standHeightRange: PlacementHeightRange(lowestMeters: 1, highestMeters: 0), standAvailable: false, now: date
            )
            XCTAssertEqual(result.suggestions, [])
            XCTAssertEqual(own.suggestions, [])
            XCTAssertEqual(result.summary, own.summary)
            XCTAssertNotEqual(result.summary, PlacementSuggestionRequest.noSpotWithoutTripod)
            for word in ["score", "point", "detector", "confidence"] {
                XCTAssertFalse(result.summary.localizedCaseInsensitiveContains(word), result.summary)
            }
        }
    }

    /// Review 2 of task 101 (minor 4): every line the advisor can put under Suggested Spots, and the notes of a spot, is
    /// an `AppMessage` with a kind, so the word checks of the table read them all: why nothing fits for every rule, with
    /// and without a tripod, the counts and the relaxed rules, and the fixed sentences.
    func testEveryPlacementLineOfReviewIsInTheMessageTable() throws {
        let g = PlacementGuidance.generalGuidance
        let summaries = Set(AppMessage.reviewPlacementSummary.texts)
        var expected = [PlacementGuidanceText.scanFirst, PlacementGuidanceText.noSpotFits, PlacementGuidanceText.noFurnitureWithoutStand,
                        PlacementGuidanceText.noSpotAfterRelaxing, PlacementSuggestionRequest.noSpotWithoutTripod]
        for rule in PlacementPrinciple.allCases {
            for stand in [true, false] {
                for sampler in [nil, "AE-104"] as [String?] {
                    expected.append(PlacementGuidanceText.nothingSuggested(rule: rule, what: stand ? "spot" : "table or shelf top", samplerID: sampler,
                                                                           standAvailable: stand, g))
                }
            }
            expected.append(PlacementGuidanceText.summary(count: 1, relaxed: [rule]))
        }
        expected += (1...4).map { PlacementGuidanceText.summary(count: $0, relaxed: []) }
        for text in expected { XCTAssertTrue(summaries.contains(text), "not in AppMessage.reviewPlacementSummary: \(text)") }
        XCTAssertEqual(AppMessage.reviewPlacementSummary.kind, .information)
        XCTAssertEqual(AppMessage.reviewPlacementSummary.place, .review)

        let notes = Set(AppMessage.reviewPlacementSpotNotes.texts)
        for text in [PlacementGuidanceText.noTripodNeeded, PlacementGuidanceText.onTheFloorBelowBreathingHeight(intakeMeters: 0.4),
                     PlacementGuidanceText.lowerThanBreathingHeight] {
            XCTAssertTrue(notes.contains(text), "not in AppMessage.reviewPlacementSpotNotes: \(text)")
        }
        XCTAssertEqual(AppMessage.reviewPlacementSpotNotes.kind, .information)

        // The summaries the demo rooms really show are among them, word for word.
        let bundle = DemoClassroom.make(now: date)
        for stand in [true, false] {
            let shown = PlacementSuggestionRequest.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
                                                          samplerKind: "Apollo", standAvailable: stand, now: date).summary
            XCTAssertTrue(summaries.contains(shown), shown)
        }
        XCTAssertTrue(summaries.contains(try tableRoom(standAvailable: false).summary))
    }

    func testWithoutAScanTheScanMessageStays() {
        let result = PlacementSuggestionRequest.advise(
            roomID: PlacementTestRooms.roomID, geometry: nil, annotations: RoomAnnotations(roomID: PlacementTestRooms.roomID),
            samplerKind: "Apollo", standAvailable: false, now: date
        )
        XCTAssertEqual(result.summary, "Scan the room first to get suggested placements.")
    }

    func testASpotOnATripodSaysSoInItsRow() throws {
        let floor = try XCTUnwrap(demo(standAvailable: true).suggestions.first { $0.needsStand })
        XCTAssertEqual(floor.standLine, "On a tripod, intake \(PlacementGuidanceText.meters(floor.intakeHeightAboveFloorMeters)) m above the floor")
        let top = try XCTUnwrap(try tableRoom(standAvailable: false).suggestions.first)
        XCTAssertNil(top.standLine)
    }
}
