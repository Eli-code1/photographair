import XCTest
@testable import IndoorAirMapperCore

/// A reasoner that fails as told, and records how many candidates it was shown each time.
private final class FakeReasoner: PlacementReasoner, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Int] = []
    private let respond: @Sendable (PlacementRoomFacts) throws -> PlacementReasonerAnswer

    init(_ respond: @escaping @Sendable (PlacementRoomFacts) throws -> PlacementReasonerAnswer) {
        self.respond = respond
    }

    var candidateCountsSeen: [Int] { lock.withLock { seen } }

    func choosePlacement(for facts: PlacementRoomFacts) async throws -> PlacementReasonerAnswer {
        lock.withLock { seen.append(facts.candidates.count) }
        return try respond(facts)
    }
}

final class PlacementCandidateReductionTests: XCTestCase {
    private let date = PlacementTestRooms.date

    private func advise(_ reasoner: (any PlacementReasoner)?) async throws -> SamplerPlacementResult {
        let room = try PlacementTestRooms.smallRoom()
        return await SamplerPlacementAdvisor.advise(
            roomID: PlacementTestRooms.roomID, geometry: room.geometry, annotations: room.annotations,
            samplerKind: "Apollo", reasoner: reasoner, now: date
        )
    }

    private static func firstChoice(_ facts: PlacementRoomFacts) -> PlacementReasonerAnswer {
        PlacementReasonerAnswer(choices: [.init(candidateID: facts.candidates[0].id, reason: "Open floor.")], overall: "One spot.")
    }

    func testFirstTryUsesEightCandidates() async throws {
        let reasoner = FakeReasoner { Self.firstChoice($0) }
        let result = try await advise(reasoner)
        XCTAssertEqual(result.status, .suggested)
        XCTAssertEqual(reasoner.candidateCountsSeen, [8])
        XCTAssertEqual(result.candidateCountUsed, 8)
        XCTAssertEqual(result.candidateCountsTried, [8])
        XCTAssertEqual(result.facts.candidates.count, 8)
        XCTAssertEqual(result.rawAnswer, Self.firstChoice(result.facts))
    }

    func testContextTooLongRetriesWithSixThenFour() async throws {
        let reasoner = FakeReasoner { facts in
            guard facts.candidates.count <= 4 else { throw PlacementReasonerError.contextTooLong }
            return Self.firstChoice(facts)
        }
        let result = try await advise(reasoner)
        XCTAssertEqual(reasoner.candidateCountsSeen, [8, 6, 4])
        XCTAssertEqual(result.status, .suggested)
        XCTAssertEqual(result.candidateCountUsed, 4)
        XCTAssertEqual(result.candidateCountsTried, [8, 6, 4])
        XCTAssertEqual(result.facts.candidates.count, 4)
    }

    func testContextTooLongEvenWithFourGivesNoSuggestion() async throws {
        let reasoner = FakeReasoner { _ in throw PlacementReasonerError.contextTooLong }
        let result = try await advise(reasoner)
        XCTAssertEqual(reasoner.candidateCountsSeen, [8, 6, 4])
        XCTAssertEqual(result.status, .reasonerFailed)
        XCTAssertNil(result.candidateCountUsed)
        XCTAssertEqual(result.failureReason, PlacementReasonerError.contextTooLong.plainReason)
        XCTAssertTrue(result.suggestions.isEmpty)
    }

    func testOtherErrorsAreNotRetriedAndKeepTheirOwnReason() async throws {
        for error in [PlacementReasonerError.guardrailViolation, .refusal, .cancelled, .timedOut, .busy, .unreadableAnswer, .failed] {
            let reasoner = FakeReasoner { _ in throw error }
            let result = try await advise(reasoner)
            XCTAssertEqual(reasoner.candidateCountsSeen, [8], "\(error)")
            XCTAssertEqual(result.status, .reasonerFailed)
            XCTAssertEqual(result.failureReason, error.plainReason)
        }
    }

    func testAvailabilityErrorsMeanUnavailable() async throws {
        for error in [PlacementReasonerError.appleIntelligenceNotEnabled, .modelNotReady, .deviceNotEligible, .systemTooOld] {
            let result = try await advise(FakeReasoner { _ in throw error })
            XCTAssertEqual(result.status, .reasonerUnavailable, "\(error)")
            XCTAssertEqual(result.failureReason, error.plainReason)
        }
    }

    func testEveryErrorHasADistinctPlainReason() {
        let reasons = PlacementReasonerError.allCases.map(\.plainReason)
        XCTAssertEqual(Set(reasons).count, reasons.count)
        for reason in reasons {
            XCTAssertFalse(reason.isEmpty)
            XCTAssertFalse(reason.contains("\u{2014}"))
            XCTAssertTrue(reason.hasSuffix("."))
        }
    }

    func testUnknownErrorsCountAsFailed() async throws {
        struct Strange: Error {}
        let result = try await advise(FakeReasoner { _ in throw Strange() })
        XCTAssertEqual(result.status, .reasonerFailed)
        XCTAssertEqual(result.failureReason, PlacementReasonerError.failed.plainReason)
    }

    func testNoReasonerStillReturnsFactsWithEightCandidates() async throws {
        let result = try await advise(nil)
        XCTAssertEqual(result.status, .reasonerUnavailable)
        XCTAssertEqual(result.facts.candidates.count, 8)
        XCTAssertEqual(result.candidateCountsTried, [])
    }

    func testSanitizerRemovalsAreReported() async throws {
        let reasoner = FakeReasoner { facts in
            let ids = facts.candidates.map(\.id)
            return PlacementReasonerAnswer(choices: [
                .init(candidateID: "C42", reason: "Nowhere."),
                .init(candidateID: ids[0], reason: "Open floor. It is 9.99 m from the door."),
                .init(candidateID: ids[0], reason: "Again."),
            ], overall: "Fine.")
        }
        let result = try await advise(reasoner)
        XCTAssertEqual(result.suggestions.count, 1)
        XCTAssertEqual(result.suggestions[0].reason, "Open floor.")
        XCTAssertEqual(result.removed, [
            "C42 is not one of the listed candidates.",
            "Removed from the reason for C1 (a number not in the facts of that spot or room): \"It is 9.99 m from the door.\"",
            "C1 was chosen more than once.",
        ])
    }
}
