import XCTest
import IndoorAirMapperCore

/// Deliberately not `@testable`: the app (another module) must be able to build these types, for previews and its
/// own tests.
final class PlacementPublicInitializerTests: XCTestCase {
    func testTheAppCanBuildAResult() {
        let roomID = UUID()
        let candidate = PlacementCandidateFacts(
            id: "C1", position: CodableVector3(x: 0, y: 0.75, z: 0), supportingObjectID: nil, surface: "floor",
            surfaceHeightAboveFloorMeters: 0, nearestWallMeters: 1.2,
            openings: [PlacementDistanceFact(label: "D1", kind: "door", meters: 2)],
            vents: [PlacementVentFact(label: "V1", type: .supply, meters: 2.5, dischargeAngleDegrees: nil, lineFromSupply: .clear)],
            seats: [], placedSamplers: [], lines: ["Floor, 0.00 m above the floor."]
        )
        let facts = PlacementRoomFacts(
            roomID: roomID, isScanned: true, samplerFootprint: .forKind("Apollo"), floorAreaSquareMeters: 12,
            ceilingHeightMeters: 2.5, outline: .scannedFloor, wallCount: 4, openings: [],
            furniture: [PlacementFurnitureFact(label: "F1", category: "table", topHeightAboveFloorMeters: 0.75, isSeat: false)],
            vents: [PlacementVentSummary(label: "V1", type: .supply, directionMeasured: false)],
            placedSamplerCount: 0, candidates: [candidate], text: "Room facts."
        )
        let suggestion = SamplerPlacementSuggestion(
            id: UUID(), candidateID: "C1", rankLabel: "Best spot", position: candidate.position, supportingObjectID: nil,
            surface: "floor", surfaceHeightAboveFloorMeters: 0, reason: "Open floor.", reasonNote: nil, details: candidate.lines,
            provenance: SuggestionProvenance()
        )
        let result = SamplerPlacementResult(
            roomID: roomID, status: .suggested, summary: "One spot.", suggestions: [suggestion], facts: facts,
            generatedAt: Date(timeIntervalSince1970: 0), candidateCountsTried: [1], candidateCountUsed: 1,
            failureReason: nil, rawAnswer: nil, removed: []
        )
        XCTAssertEqual(result.schemaVersion, facts.schemaVersion)
        XCTAssertEqual(result.suggestions.first?.candidateID, "C1")
    }
}
