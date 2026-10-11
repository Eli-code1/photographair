import XCTest
@testable import IndoorAirMapperCore

/// Task 41: likeness of a candidate's feature print to the prints of the answers. A confirmed vent
/// is a reference for, a rejected candidate one against. All vectors are made up: unit vectors in
/// a plane, so the distance between two is known exactly.
final class HVACLikenessTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.43)

    /// A unit vector at `degrees` in the first two of four dimensions. The distance between two is
    /// 2 sin(angle / 2): 0.60 at 34.9 degrees, 0.80 at 47.2 degrees.
    private func print(_ degrees: Double, revision: Int = 2, count: Int = 4) -> HVACFeaturePrint {
        let radians = degrees * .pi / 180
        var values = [Float](repeating: 0, count: count)
        values[0] = Float(cos(radians))
        values[1] = Float(sin(radians))
        return HVACFeaturePrint(revision: revision, values: values)
    }

    /// The angle whose print lies `distance` from the print at 0 degrees.
    private func degrees(atDistance distance: Double) -> Double {
        2 * asin(distance / 2) * 180 / .pi
    }

    private func entry(_ outcome: HVACAnswerOutcome, _ print: HVACFeaturePrint?, candidateID: UUID = UUID(), at offset: TimeInterval = 0) -> HVACAnswerEntry {
        var facts = HVACAnswerFacts(surfaceContext: .upperWall, widthMeters: 0.3, heightMeters: 0.15)
        facts.featurePrint = print
        return HVACAnswerEntry(
            date: Date(timeIntervalSince1970: 1_000 + offset), projectID: UUID(), roomID: UUID(), outcome: outcome,
            assignedType: outcome == .rejected ? nil : .returnAir, facts: facts, candidateID: candidateID
        )
    }

    /// Three vents at 0 degrees and just under, five rejected things at 180 degrees and just over.
    private func log(forAt forDegrees: [Double] = [0, -1, -2], againstAt againstDegrees: [Double] = [180, 181, 182, 183, 184]) -> HVACAnswerLog {
        HVACAnswerLog(entries: forDegrees.map { entry(.confirmed, print($0)) } + againstDegrees.map { entry(.rejected, print($0)) })
    }

    // MARK: - Distances and points

    func testTheNearestReferenceForAndAgainstGiveTheirDistances() throws {
        let likeness = HVACLikeness(log: log())
        let result = likeness.assess(print(10), candidateID: UUID())
        XCTAssertEqual(try XCTUnwrap(result.nearestFor), 2 * sin(5 * .pi / 180), accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(result.nearestAgainst), 2 * sin(85 * .pi / 180), accuracy: 1e-5)
    }

    func testPointsForCountByDegreeUpToFifteen() {
        let likeness = HVACLikeness(log: log())
        XCTAssertEqual(likeness.assess(print(0), candidateID: UUID()).pointsFor, 15)
        XCTAssertEqual(likeness.assess(print(degrees(atDistance: 0.60)), candidateID: UUID()).pointsFor, 15)
        XCTAssertEqual(likeness.assess(print(degrees(atDistance: 0.68)), candidateID: UUID()).pointsFor, 9)
        XCTAssertEqual(likeness.assess(print(degrees(atDistance: 0.80)), candidateID: UUID()).pointsFor, 0)
        XCTAssertEqual(likeness.assess(print(90), candidateID: UUID()).pointsFor, 0)
    }

    func testPointsAgainstCountByDegreeUpToFifteen() {
        let likeness = HVACLikeness(log: log())
        let near = 180 - degrees(atDistance: 0.50)
        XCTAssertEqual(likeness.assess(print(180), candidateID: UUID()).pointsAgainst, 15)
        XCTAssertEqual(likeness.assess(print(near), candidateID: UUID()).pointsAgainst, 15)
        XCTAssertEqual(likeness.assess(print(180 - degrees(atDistance: 0.62)), candidateID: UUID()).pointsAgainst, 6)
        XCTAssertEqual(likeness.assess(print(180 - degrees(atDistance: 0.70)), candidateID: UUID()).pointsAgainst, 0)
        XCTAssertEqual(likeness.assess(print(180), candidateID: UUID()).points, -15)
        XCTAssertEqual(likeness.assess(print(0), candidateID: UUID()).points, 15)
    }

    // MARK: - What is compared

    func testOnlyPrintsOfTheSameRevisionAndCountAreCompared() {
        let otherRevision = HVACLikeness(log: HVACAnswerLog(entries:
            [0, 1, 2].map { entry(.confirmed, print($0, revision: 1)) } + [180, 181, 182, 183, 184].map { entry(.rejected, print($0)) }))
        let result = otherRevision.assess(print(0), candidateID: UUID())
        XCTAssertEqual(result, .silent, "no vent of this revision: too few references for")

        let otherCount = HVACLikeness(log: log())
        XCTAssertEqual(otherCount.assess(print(0, count: 5), candidateID: UUID()), .silent)
        XCTAssertEqual(otherCount.assess(print(0, revision: 3), candidateID: UUID()), .silent)
    }

    func testSilentWithFewerThanThreeForOrFiveAgainst() {
        XCTAssertEqual(HVACLikeness(log: log(forAt: [0, 1])).assess(print(0), candidateID: UUID()), .silent)
        XCTAssertEqual(HVACLikeness(log: log(againstAt: [180, 181, 182, 183])).assess(print(180), candidateID: UUID()), .silent)
        XCTAssertNotEqual(HVACLikeness(log: log()).assess(print(0), candidateID: UUID()), .silent)
        XCTAssertEqual(HVACLikeness(log: log()).assess(nil, candidateID: UUID()), .silent)
    }

    func testTheCandidatesOwnAnswerIsLeftOut() {
        let own = UUID()
        var entries = log(forAt: [0, 1]).entries
        entries.append(entry(.confirmed, print(90), candidateID: own))
        let likeness = HVACLikeness(log: HVACAnswerLog(entries: entries))
        XCTAssertEqual(likeness.assess(print(90), candidateID: own), .silent, "without its own answer only two vents are left")
        XCTAssertEqual(likeness.assess(print(90), candidateID: UUID()).pointsFor, 15)
    }

    func testOldAnswersWithoutAPrintCountAsBeforeAndGiveNoReference() {
        var entries = log(forAt: [0, 1]).entries
        entries.append(entry(.confirmed, nil))
        let log = HVACAnswerLog(entries: entries)
        XCTAssertEqual(HVACLikeness(log: log).assess(print(0), candidateID: UUID()), .silent)
        XCTAssertEqual(HVACAnswerModel(log: log).answerCount, 8, "the answer still counts for task 33")
    }

    func testVentsAddedByHandAndTakenBackRejectionsAreNoReferences() {
        let rejectedID = UUID()
        var entries = log(forAt: [0, 1], againstAt: [180, 181, 182, 183]).entries
        entries.append(entry(.addedByHand, print(2)))
        entries.append(entry(.rejected, print(184), candidateID: rejectedID))
        entries.append(entry(.rejectionTakenBack, nil, candidateID: rejectedID))
        let likeness = HVACLikeness(log: HVACAnswerLog(entries: entries))
        XCTAssertEqual(likeness.referencesFor.count, 2)
        XCTAssertEqual(likeness.referencesAgainst.count, 4)
    }

    func testAnswersBeforeForgetDoNotCount() {
        var log = log()
        log.countsFrom = Date(timeIntervalSince1970: 5_000)
        XCTAssertEqual(HVACLikeness(log: log).referencesFor.count, 0)
    }

    // MARK: - Caps

    func testAtMostSixtyForAndOneHundredTwentyAgainstTheNewestKept() {
        let forEntries = (0..<70).map { entry(.confirmed, print(Double($0) / 10), at: TimeInterval($0)) }
        let againstEntries = (0..<130).map { entry(.rejected, print(180 + Double($0) / 10), at: TimeInterval($0)) }
        let likeness = HVACLikeness(log: HVACAnswerLog(entries: forEntries + againstEntries))
        XCTAssertEqual(likeness.referencesFor.count, 60)
        XCTAssertEqual(likeness.referencesAgainst.count, 120)
        XCTAssertEqual(likeness.referencesFor.first?.candidateID, forEntries[10].candidateID)
        XCTAssertEqual(likeness.referencesAgainst.last?.candidateID, againstEntries[129].candidateID)
    }

    /// The file keeps a print only where it can be used: the newest 60 confirmed and 120 rejected.
    /// The answers themselves stay.
    /// Task 55 (review B, minor 8): a rejection taken back is no reference and uses no place. The
    /// caps are applied as each answer comes, so the place counts for the answers after it.
    func testATakenBackRejectionUsesNoPlaceOfTheCap() {
        var log = HVACAnswerLog()
        for index in 0..<119 { log.append(entry(.rejected, print(Double(index)), at: TimeInterval(index))) }
        let broughtBack = UUID()
        log.append(entry(.rejected, print(200), candidateID: broughtBack, at: 200))
        log.append(entry(.rejectionTakenBack, nil, candidateID: broughtBack, at: 201))
        log.append(entry(.rejected, print(300), at: 300))
        let kept = log.entries.filter { $0.outcome == .rejected && $0.facts.featurePrint != nil }
        XCTAssertEqual(kept.count, 120)
        XCTAssertFalse(kept.contains { $0.candidateID == broughtBack })
        XCTAssertNotNil(log.entries[0].facts.featurePrint, "the oldest of the 120 keeps its print")
    }

    func testTheAnswersFileDropsPrintsBeyondTheCaps() {
        var log = HVACAnswerLog()
        for index in 0..<70 { log.append(entry(.confirmed, print(Double(index)), at: TimeInterval(index))) }
        for index in 0..<125 { log.append(entry(.rejected, print(Double(index)), at: TimeInterval(100 + index))) }
        XCTAssertEqual(log.entries.count, 195)
        XCTAssertEqual(log.entries.filter { $0.outcome == .confirmed && $0.facts.featurePrint != nil }.count, 60)
        XCTAssertEqual(log.entries.filter { $0.outcome == .rejected && $0.facts.featurePrint != nil }.count, 120)
        XCTAssertNil(log.entries[9].facts.featurePrint)
        XCTAssertNotNil(log.entries[10].facts.featurePrint)
    }

    func testTheStoreAppliesTheCaps() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProjectStore(rootDirectory: folder)
        for index in 0..<62 {
            try await store.appendHVACAnswer(entry(.confirmed, print(Double(index)), at: TimeInterval(index)))
        }
        let log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.count, 62)
        XCTAssertEqual(log.entries.filter { $0.facts.featurePrint != nil }.count, 60)
    }

    // MARK: - The score

    func testTheScoreNamesTheLikenessAndLeavesItOutWhenSilent() {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.1, z: -1.49), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.3, heightMeters: 0.15, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.3, firstSeen: 0, lastSeen: 5, status: .stable
        )
        candidate.featurePrint = print(0)
        let learned = HVACCandidateScorer(answers: HVACAnswerModel(log: log()))
        XCTAssertEqual(learned.score(candidate, context: room).components["likenessToAnswers"], 15)
        candidate.featurePrint = print(180)
        XCTAssertEqual(learned.score(candidate, context: room).components["likenessToAnswers"], -15)
        let tooFew = HVACCandidateScorer(answers: HVACAnswerModel(log: log(forAt: [0])))
        XCTAssertNil(tooFew.score(candidate, context: room).components["likenessToAnswers"])
    }
}
