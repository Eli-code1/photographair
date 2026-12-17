import XCTest
@testable import IndoorAirMapperCore

/// Task 41: what a candidate's picture looks like. Apple's image labels speak against a vent (a
/// framed picture, a television, a light). All labels and numbers here are made up.
final class HVACPictureLookTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.43)

    private func onWall(labels: [HVACVisionLabel]? = nil, colorfulness: Double? = nil, hasFrame: Bool? = nil) -> HVACCandidate {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.1, z: -1.49), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.5, heightMeters: 0.4, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.1, firstSeen: 0, lastSeen: 5, status: .stable
        )
        candidate.visionLabels = labels
        candidate.colorfulness = colorfulness
        candidate.hasFrame = hasFrame
        return candidate
    }

    private func label(_ identifier: String, _ confidence: Double) -> HVACVisionLabel {
        HVACVisionLabel(identifier: identifier, confidence: confidence)
    }

    // MARK: - Which labels are kept

    func testLabelsFromFifteenHundredthsOnAreKeptAtMostSixBestFirst() {
        let all = [("a", 0.9), ("b", 0.14), ("c", 0.15), ("d", 0.5), ("e", 0.3), ("f", 0.2), ("g", 0.8), ("h", 0.16), ("i", 0.7)]
        let kept = HVACPictureLook.keptLabels(all.map { label($0.0, $0.1) })
        XCTAssertEqual(kept.map(\.identifier), ["a", "g", "i", "d", "e", "f"])
        XCTAssertEqual(HVACPictureLook.keptLabels([label("c", 0.15), label("b", 0.1499)]).map(\.identifier), ["c"])
        XCTAssertEqual(HVACPictureLook.keptLabels([label("nan", .nan)]), [])
    }

    // MARK: - Points from labels

    func testAPictureLabelTakesPointsAwayByDegreeUpToTwentyFive() {
        XCTAssertEqual(HVACPictureLook.pointsAgainst([]), 0)
        XCTAssertEqual(HVACPictureLook.pointsAgainst([label("frame", 0.10)]), 0)
        XCTAssertEqual(HVACPictureLook.pointsAgainst([label("frame", 0.32)]), 14)
        XCTAssertEqual(HVACPictureLook.pointsAgainst([label("art", 0.50)]), 25)
        XCTAssertEqual(HVACPictureLook.pointsAgainst([label("painting", 0.92)]), 25)
        // The strongest label against counts, not the sum.
        XCTAssertEqual(HVACPictureLook.pointsAgainst([label("art", 0.32), label("frame", 0.30), label("lamp", 0.20)]), 14)
    }

    func testEveryNamedLabelSpeaksAgainstAVent() {
        for identifier in ["art", "frame", "painting", "decoration", "illustrations", "television", "consumer_electronics", "light", "lamp", "light_bulb", "people"] {
            XCTAssertEqual(HVACPictureLook.pointsAgainst([label(identifier, 0.6)]), 25, identifier)
        }
    }

    /// The owner's vents got window, structure, wood_processed, material, and machine.
    func testLabelsHisVentsHadSayNothing() {
        for identifier in ["window", "structure", "wood_processed", "material", "machine", "musical_instrument", "guitar", "textile"] {
            XCTAssertEqual(HVACPictureLook.pointsAgainst([label(identifier, 0.9)]), 0, identifier)
        }
    }

    func testTheScoreNamesTheFactorAndTheCandidateStays() {
        let score = HVACCandidateScorer().score(onWall(labels: [label("frame", 0.9)]), context: room)
        XCTAssertEqual(score.components["looksLikePicture"], -25)
        let plain = HVACCandidateScorer().score(onWall(), context: room)
        XCTAssertNil(plain.components["looksLikePicture"])
        XCTAssertEqual(plain.total - score.total, 25)
        let list = HVACCandidateListBuilder.build(candidates: [onWall(labels: [label("frame", 0.9)])], context: room, annotations: RoomAnnotations(roomID: UUID()))
        XCTAssertEqual(list.likely.count + list.lessLikely.count, 1, "a label never removes a candidate")
    }

    // MARK: - The larger of the two, not the sum

    func testLabelsAndColorsTogetherTakeTheLargerNotTheSum() {
        // Task 40 alone: 20 for many colors and 10 for a frame, 30 in all.
        let colorful = HVACCandidateScorer().score(onWall(colorfulness: 0.9, hasFrame: true), context: room)
        XCTAssertEqual(colorful.components["manyColors"], -20)
        XCTAssertEqual(colorful.components["framedPicture"], -10)
        // The labels say less (14): task 40's 30 stay, the labels add nothing.
        let weakLabel = HVACCandidateScorer().score(onWall(labels: [label("frame", 0.32)], colorfulness: 0.9, hasFrame: true), context: room)
        XCTAssertEqual(weakLabel.total, colorful.total)
        XCTAssertNil(weakLabel.components["looksLikePicture"])
        // The labels say more (25) than a little color (10): 25 in all.
        let someColor = HVACCandidateScorer().score(onWall(colorfulness: 0.4), context: room)
        XCTAssertEqual(someColor.components["manyColors"], -10)
        let strongLabel = HVACCandidateScorer().score(onWall(labels: [label("art", 0.9)], colorfulness: 0.4), context: room)
        XCTAssertEqual(strongLabel.components["looksLikePicture"], -25)
        XCTAssertNil(strongLabel.components["manyColors"])
        XCTAssertEqual(someColor.total - strongLabel.total, 15)
    }

    // MARK: - Kept with the candidate, the picture, and the answers

    func testTheLookOfAThumbnailGoesToItsCandidate() {
        let candidate = onWall()
        var info = HVACCandidateThumbnailInfo(candidateID: candidate.id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: 0.9)
        info.visionLabels = [label("lamp", 0.4)]
        info.featurePrint = HVACFeaturePrint(revision: 2, values: [0.6, 0.8])
        let withLook = HVACCandidate.addingThumbnailFacts(to: [candidate], from: [info])
        XCTAssertEqual(withLook.first?.visionLabels, [label("lamp", 0.4)])
        XCTAssertEqual(withLook.first?.featurePrint, HVACFeaturePrint(revision: 2, values: [0.6, 0.8]))
    }

    func testTheLookIsKeptInTheAnswersOfConfirmedAndRejectedCandidates() {
        var candidate = onWall(labels: [label("frame", 0.9)])
        candidate.featurePrint = HVACFeaturePrint(revision: 2, values: [1, 0])
        let score = HVACCandidateScorer().score(candidate, context: room)
        let confirmed = HVACAnswerEntryBuilder.confirmed(candidate, score: score, type: .supply, context: room, projectID: UUID(), roomID: UUID(), date: Date())
        XCTAssertEqual(confirmed.facts.visionLabels, [label("frame", 0.9)])
        XCTAssertEqual(confirmed.facts.featurePrint, candidate.featurePrint)
        let rejected = HVACAnswerEntryBuilder.rejected(candidate, score: score, context: room, projectID: UUID(), roomID: UUID(), date: Date())
        XCTAssertEqual(rejected.facts.featurePrint, candidate.featurePrint)
        // A take-back is no reference: it keeps no print.
        let takenBack = HVACAnswerEntryBuilder.rejectionTakenBack(rejected: rejected.facts, candidateID: candidate.id, projectID: UUID(), roomID: UUID(), date: Date())
        XCTAssertNil(takenBack.facts.featurePrint)
    }

    // MARK: - Files

    func testAFeaturePrintRoundTripsWithItsRevisionAndCount() throws {
        let print = HVACFeaturePrint(revision: 2, values: [0.25, -0.5, 1e-7, 3])
        let data = try JSONCoding.encoder().encode(print)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["revision", "count", "values"])
        XCTAssertEqual(object["count"] as? Int, 4)
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACFeaturePrint.self, from: data), print)
    }

    /// A print whose numbers do not match its count is not compared, and the file still reads.
    func testABrokenPrintReadsAsUnusable() throws {
        let json = #"{"revision": 2, "count": 3, "values": "AACAPw=="}"#
        let print = try JSONCoding.decoder().decode(HVACFeaturePrint.self, from: Data(json.utf8))
        XCTAssertFalse(print.isUsable)
        let garbage = #"{"revision": 2, "count": 1, "values": "not base64"}"#
        XCTAssertFalse(try JSONCoding.decoder().decode(HVACFeaturePrint.self, from: Data(garbage.utf8)).isUsable)
    }

    /// Task 55 (review B, minor 9): a print without its revision or count still reads, as unusable.
    func testAPrintWithoutRevisionOrCountReadsAsUnusable() throws {
        let noRevision = #"{"count": 1, "values": "AACAPw=="}"#
        XCTAssertFalse(try JSONCoding.decoder().decode(HVACFeaturePrint.self, from: Data(noRevision.utf8)).isUsable)
        let noCount = #"{"revision": 2, "values": "AACAPw=="}"#
        XCTAssertFalse(try JSONCoding.decoder().decode(HVACFeaturePrint.self, from: Data(noCount.utf8)).isUsable)
    }

    func testTheCandidatesFileKeepsTheLabelsAndLeavesThePrintToThePicture() throws {
        let roomID = UUID()
        var candidate = HVACCandidatesDocument.demo(roomID: roomID).candidates[0]
        candidate.visionLabels = [label("frame", 0.5)]
        candidate.featurePrint = HVACFeaturePrint(revision: 2, values: [1, 0])
        var info = HVACCandidateThumbnailInfo(candidateID: candidate.id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: 0.9)
        info.visionLabels = candidate.visionLabels
        info.featurePrint = candidate.featurePrint
        let document = HVACCandidatesDocument(roomID: roomID, candidates: [candidate], thumbnails: [info])
        let decoded = try HVACCandidatesDocument.decode(from: try JSONCoding.encoder().encode(document))
        XCTAssertEqual(decoded.candidates.first?.visionLabels, [label("frame", 0.5)])
        XCTAssertNil(decoded.candidates.first?.featurePrint, "768 numbers are kept once, with the picture")
        XCTAssertEqual(decoded.thumbnails.first?.featurePrint, candidate.featurePrint)
        XCTAssertEqual(decoded.thumbnails.first?.visionLabels, candidate.visionLabels)
    }

    func testOlderFilesAndAnswersReadWithoutALook() throws {
        let candidates = try HVACCandidatesDocument.decode(from: try JSONCoding.encoder().encode(HVACCandidatesDocument.demo(roomID: UUID())))
        XCTAssertTrue(candidates.candidates.allSatisfy { $0.visionLabels == nil && $0.featurePrint == nil })
        let info = #"{"candidateID": "B3D13A10-0000-4000-8000-000000000002", "corners": [], "orientation": "up", "pixelWidth": 4, "pixelHeight": 4, "visionConfidence": 0.9}"#
        let decodedInfo = try JSONCoding.decoder().decode(HVACCandidateThumbnailInfo.self, from: Data(info.utf8))
        XCTAssertNil(decodedInfo.visionLabels)
        XCTAssertNil(decodedInfo.featurePrint)
        let facts = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: Data(#"{"surfaceContext": "ceiling"}"#.utf8))
        XCTAssertNil(facts.visionLabels)
        XCTAssertNil(facts.featurePrint)
    }
}

/// Task 41: the Details of a candidate say what its picture looks like, one plain line each. The
/// row in the list keeps its two lines.
final class HVACCandidateLookTextTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.43)

    private func candidate(labels: [HVACVisionLabel]? = nil, print: HVACFeaturePrint? = nil) -> HVACCandidate {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.1, z: -1.49), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.3, heightMeters: 0.15, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.3, firstSeen: 0, lastSeen: 5, status: .stable
        )
        candidate.visionLabels = labels
        candidate.featurePrint = print
        return candidate
    }

    private func unit(_ first: Float, _ second: Float) -> HVACFeaturePrint {
        let length = (first * first + second * second).squareRoot()
        return HVACFeaturePrint(revision: 2, values: [first / length, second / length, 0])
    }

    private var answers: HVACAnswerModel {
        func entry(_ outcome: HVACAnswerOutcome, _ print: HVACFeaturePrint) -> HVACAnswerEntry {
            var facts = HVACAnswerFacts(surfaceContext: .upperWall)
            facts.featurePrint = print
            return HVACAnswerEntry(date: Date(), projectID: UUID(), roomID: UUID(), outcome: outcome, assignedType: nil, facts: facts, candidateID: UUID())
        }
        let vents = (0..<3).map { _ in entry(.confirmed, unit(1, 0)) }
        let rejected = (0..<5).map { _ in entry(.rejected, unit(-1, 0)) }
        return HVACAnswerModel(log: HVACAnswerLog(entries: vents + rejected))
    }

    private func row(_ candidate: HVACCandidate, answers: HVACAnswerModel? = nil) -> HVACCandidateRow? {
        let list = HVACCandidateListBuilder.build(
            candidates: [candidate], context: room, annotations: RoomAnnotations(roomID: UUID()), scorer: HVACCandidateScorer(answers: answers)
        )
        return (list.likely + list.lessLikely).first
    }

    /// Task 56: what the picture looks like is one short reason under "Why", when it is among the
    /// strongest.
    func testAPictureSaysSoUnderWhy() {
        XCTAssertTrue(row(candidate(labels: [HVACVisionLabel(identifier: "frame", confidence: 0.8)]))?.whyReasons.contains(HVACCandidateWhy.looksLikeAPicture) == true)
        XCTAssertEqual(row(candidate())?.whyReasons.contains(HVACCandidateWhy.looksLikeAPicture), false)
    }

    func testALikenessToConfirmedVentsSaysSoUnderWhy() {
        XCTAssertTrue(row(candidate(print: unit(1, 0.01)), answers: answers)?.whyReasons.contains(HVACCandidateWhy.likeAVentYouConfirmed) == true)
        XCTAssertEqual(row(candidate(print: unit(1, 0.01)))?.whyReasons.contains(HVACCandidateWhy.likeAVentYouConfirmed), false)
    }

    func testTheReasonsArePlainAndCalm() {
        XCTAssertEqual(HVACCandidateWhy.looksLikeAPicture, "Looks like a picture")
        XCTAssertEqual(HVACCandidateWhy.likeAVentYouConfirmed, "Like a vent you confirmed")
        // Task 66: the reasons are read in Settings, Diagnostics, not on the user's screens.
        XCTAssertEqual(AppMessage.settingsCandidateReasons.kind, .information)
        XCTAssertEqual(AppMessage.settingsCandidateReasons.place, .settings)
    }
}
