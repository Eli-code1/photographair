import XCTest
import simd
@testable import IndoorAirMapperCore

private struct ScriptedReasoner: PlacementReasoner {
    let respond: @Sendable (PlacementRoomFacts) throws -> PlacementReasonerAnswer
    func choosePlacement(for facts: PlacementRoomFacts) async throws -> PlacementReasonerAnswer { try respond(facts) }
}

private struct ReasonerBroke: Error {}

final class SamplerPlacementAdvisorTests: XCTestCase {
    private let date = PlacementTestRooms.date

    private func smallRoomFacts() throws -> PlacementRoomFacts {
        let room = try PlacementTestRooms.smallRoom()
        return PlacementTestRooms.facts(room.geometry, room.annotations)
    }

    func testNoReasonerMeansNoSuggestionButTheFactsAreKept() async throws {
        let facts = try smallRoomFacts()
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: nil, now: date)
        XCTAssertEqual(result.status, .reasonerUnavailable)
        XCTAssertTrue(result.suggestions.isEmpty)
        XCTAssertEqual(result.summary, "No suggestion is available on this iPad. The measured room facts are shown instead.")
        XCTAssertEqual(result.facts, facts)
    }

    func testValidAnswerBecomesLabeledEstimatedSuggestions() async throws {
        let facts = try smallRoomFacts()
        let ids = facts.candidates.map(\.id)
        let reasoner = ScriptedReasoner { _ in
            PlacementReasonerAnswer(choices: [.init(candidateID: ids[1], reason: "Open floor."), .init(candidateID: ids[0], reason: "On a table.")], overall: "Both are in the open part of the room.")
        }
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: reasoner, now: date)
        XCTAssertEqual(result.status, .suggested)
        XCTAssertEqual(result.suggestions.map(\.candidateID), [ids[1], ids[0]])
        XCTAssertEqual(result.suggestions.map(\.rankLabel), ["Best spot", "Also good"])
        XCTAssertEqual(result.suggestions[0].reason, "Open floor.")
        XCTAssertEqual(result.summary, "Both are in the open part of the room.")
        XCTAssertEqual(result.suggestions[0].provenance, SuggestionProvenance())
        XCTAssertTrue(result.suggestions[0].provenance.estimated)
        XCTAssertEqual(result.suggestions[0].details, facts.candidates[1].lines)
        let candidate = facts.candidates[1]
        XCTAssertEqual(result.suggestions[0].position, candidate.position)
        XCTAssertEqual(result.suggestions[0].surfaceHeightAboveFloorMeters, candidate.surfaceHeightAboveFloorMeters)
        let again = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: reasoner, now: date)
        XCTAssertEqual(again, result)
    }

    func testMadeUpAnswerBecomesNoSuggestion() async throws {
        let facts = try smallRoomFacts()
        let reasoner = ScriptedReasoner { _ in PlacementReasonerAnswer(choices: [.init(candidateID: "C42", reason: "Somewhere.")], overall: "Done.") }
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: reasoner, now: date)
        XCTAssertEqual(result.status, .answerRejected)
        XCTAssertTrue(result.suggestions.isEmpty)
    }

    func testFailingReasonerBecomesNoSuggestion() async throws {
        let facts = try smallRoomFacts()
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: ScriptedReasoner { _ in throw ReasonerBroke() }, now: date)
        XCTAssertEqual(result.status, .reasonerFailed)
        XCTAssertTrue(result.suggestions.isEmpty)
    }

    func testNoGeometryAsksForAScanAndNeverCallsTheReasoner() async throws {
        let facts = PlacementTestRooms.facts(nil, RoomAnnotations(roomID: PlacementTestRooms.roomID))
        XCTAssertTrue(facts.candidates.isEmpty)
        let reasoner = ScriptedReasoner { _ in XCTFail("must not be called"); throw ReasonerBroke() }
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: reasoner, now: date)
        XCTAssertEqual(result.status, .notScanned)
        XCTAssertEqual(result.summary, "Scan the room first. Suggestions need the scanned room.")
    }

    func testNoCandidatesNeverCallsTheReasoner() async throws {
        let tiny = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 0.3, length: 0.3, height: 2.5), capturedAt: date)
        let facts = PlacementTestRooms.facts(tiny, RoomAnnotations(roomID: PlacementTestRooms.roomID), kind: "AerosolSense")
        XCTAssertTrue(facts.candidates.isEmpty)
        let reasoner = ScriptedReasoner { _ in XCTFail("must not be called"); throw ReasonerBroke() }
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: reasoner, now: date)
        XCTAssertEqual(result.status, .noCandidates)
    }

    func testPromptIsInstructionsThenFacts() throws {
        let facts = try smallRoomFacts()
        XCTAssertEqual(SamplerPlacementPrompt.prompt(for: facts), SamplerPlacementPrompt.instructions + "\n\n" + facts.text)
        XCTAssertTrue(SamplerPlacementPrompt.instructions.contains("air that the people in this room breathe"))
    }

    func testEveryReasonRemovedStillShowsTheModelsChoiceWithANote() async throws {
        let facts = try smallRoomFacts()
        let reasoner = ScriptedReasoner { facts in
            PlacementReasonerAnswer(choices: [.init(candidateID: facts.candidates[0].id, reason: "It is 9.99 m from everything.")], overall: "")
        }
        let result = await SamplerPlacementAdvisor.advise(facts: facts, reasoner: reasoner, now: date)
        XCTAssertEqual(result.status, .suggested)
        XCTAssertEqual(result.suggestions.count, 1)
        XCTAssertNil(result.suggestions[0].reason)
        XCTAssertEqual(result.suggestions[0].reasonNote, "The model gave no usable reason.")
        XCTAssertEqual(result.suggestions[0].details, facts.candidates[0].lines)
    }

    func testLargeRoomIsFast() throws {
        var objects: [RoomObject] = []
        for index in 0..<30 {
            let category = index.isMultiple(of: 3) ? "chair" : (index.isMultiple(of: 2) ? "storage" : "table")
            objects.append(try AirflowTestRooms.object(category, center: SIMD3(Float(index % 6) * 3 - 7.5, 0.375, Float(index / 6) * 3.5 - 7), size: SIMD3(1.2, 0.75, 0.7)))
        }
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 20, length: 20, height: 3), objects: objects, capturedAt: date)
        let annotations = RoomAnnotations(roomID: PlacementTestRooms.roomID, hvac: [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-5, 3, -5), pattern: .fourWay),
            try AirflowTestRooms.vent(.supply, at: SIMD3(5, 3, 5), pattern: .downward, direction: SIMD3(0, -1, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(9.9, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ])
        // The time this thread was computing, not the time on the clock, which also counts the
        // wait for a free core on a busy machine and says nothing about the work.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let facts = PlacementTestRooms.facts(geometry, annotations, kind: "AerosolSense")
        let computingSeconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000_000
        XCTAssertLessThan(computingSeconds, 1.0)
        XCTAssertEqual(facts.candidates.count, PlacementCandidateGenerator.maximumCandidateCount)
    }
}
