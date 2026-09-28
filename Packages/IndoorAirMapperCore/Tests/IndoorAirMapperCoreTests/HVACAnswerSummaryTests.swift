import XCTest
@testable import IndoorAirMapperCore

/// Settings, "What the app learned from your answers" (Task 33).
final class HVACAnswerSummaryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func entry(_ outcome: HVACAnswerOutcome, _ surface: HVACSurfaceContext, reason: HVACAnswerHiddenReason? = nil, at offset: TimeInterval) -> HVACAnswerEntry {
        HVACAnswerEntry(date: start.addingTimeInterval(offset), projectID: UUID(), roomID: UUID(), outcome: outcome,
                        assignedType: outcome == .rejected ? nil : .supply,
                        facts: HVACAnswerFacts(surfaceContext: surface, widthMeters: 0.4, heightMeters: 0.4), hiddenReason: reason)
    }

    private var log: HVACAnswerLog {
        HVACAnswerLog(entries:
            (0..<5).map { entry(.confirmed, .floor, at: Double($0)) }
            + (0..<3).map { entry(.rejected, .ceiling, at: 10 + Double($0)) }
            + [entry(.addedByHand, .upperWall, reason: .tooFewSightings, at: 20), entry(.addedByHand, .upperWall, reason: .neverSeen, at: 21)]
        )
    }

    func testCountsByKind() {
        let summary = HVACAnswerSummary(log: log)
        XCTAssertEqual(summary.counts.map(\.count), [5, 3, 2])
        XCTAssertEqual(summary.counts.map(\.title), ["Confirmed", "Rejected", "Added by hand"])
    }

    func testFactorRowsSayWhatEachDoesNeverANumberOfPoints() throws {
        let summary = HVACAnswerSummary(log: log)
        let floor = try XCTUnwrap(summary.rows.first { $0.place == "on the floor" })
        XCTAssertEqual(floor.effect, "Makes it more likely")
        XCTAssertEqual(floor.answersText, "5 answers, 5 vents")
        let ceiling = try XCTUnwrap(summary.rows.first { $0.place == "on the ceiling" })
        XCTAssertEqual(ceiling.effect, "Makes it less likely")
        let upperWall = try XCTUnwrap(summary.rows.first { $0.place == "high on a wall" })
        XCTAssertEqual(upperWall.effect, "No effect yet, 2 answers")
        for row in summary.rows {
            XCTAssertFalse(row.effect.contains("point"))
            XCTAssertFalse(row.effect.contains("%"))
        }
    }

    /// Hand added vents the app had seen but not offered, by reason. "Never seen" is not "seen".
    func testMissedVentsSeenButNotShownByReason() {
        let summary = HVACAnswerSummary(log: log)
        XCTAssertEqual(summary.missed.map(\.title), ["Seen too few times"])
        XCTAssertEqual(summary.missed.map(\.count), [1])
        XCTAssertEqual(summary.neverSeenCount, 1)
    }

    func testForgettingKeepsTheCountsOfTheFileButLearnsNothing() {
        var forgotten = log
        forgotten.countsFrom = start.addingTimeInterval(1000)
        let summary = HVACAnswerSummary(log: forgotten)
        XCTAssertEqual(summary.totalInFile, 10)
        XCTAssertEqual(summary.counts.map(\.count), [0, 0, 0])
        XCTAssertTrue(summary.rows.isEmpty)
        XCTAssertEqual(summary.countsFrom, forgotten.countsFrom)
    }

    func testWithFewAnswersEveryRowSaysSo() {
        let few = HVACAnswerLog(entries: (0..<3).map { entry(.confirmed, .floor, at: Double($0)) })
        let row = HVACAnswerSummary(log: few).rows.first
        XCTAssertEqual(row?.effect, "No effect yet, 3 of 8 answers needed")
    }
}
