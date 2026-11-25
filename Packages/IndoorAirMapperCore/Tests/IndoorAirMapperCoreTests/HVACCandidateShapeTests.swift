import XCTest
@testable import IndoorAirMapperCore

/// Task 57: a candidate says which shape the app saw it as, rectangle or round. Only the rectangle
/// search exists; the field is there for a finder of round diffusers. Old files read as rectangle.
final class HVACCandidateShapeTests: XCTestCase {
    private func candidate() -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 0, y: 2.5, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.3, heightMeters: 0.3,
            observationCount: 8, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 4, status: .stable
        )
    }

    func testTheFileKeepsTheShapeAndOlderFilesReadAsRectangle() throws {
        var round = candidate()
        XCTAssertEqual(round.shape, .rectangle)
        round.shape = .round
        let data = try JSONCoding.encoder().encode(round)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["shape"] as? String, "round")
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACCandidate.self, from: data).shape, .round)

        object["shape"] = nil
        let older = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(older.shape, .rectangle)
    }

    /// A rectangle read from a file of before equals one made now, so nothing changes for the
    /// lists that compare them.
    func testARectangleOfAnOldFileEqualsOneMadeNow() throws {
        let made = candidate()
        let read = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONCoding.encoder().encode(made))
        XCTAssertEqual(read, made)
        var turned = made
        turned.shape = .round
        turned.shape = .rectangle
        XCTAssertEqual(turned, made)
    }

    /// The export says it: the answers carry the shape of the candidate, and the README names it.
    func testTheAnswersAndTheExportSayTheShape() throws {
        var round = candidate()
        round.shape = .round
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        XCTAssertEqual(HVACAnswerEntryBuilder.facts(of: round, surface: .ceiling, context: context).shape, .round)
        XCTAssertEqual(HVACAnswerEntryBuilder.facts(of: candidate(), surface: .ceiling, context: context).shape, .rectangle)
        let older = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: Data(#"{"surfaceContext":"ceiling"}"#.utf8))
        XCTAssertNil(older.shape, "an older answer does not say")
        let readme = ExportReadme.text(projectName: "Test", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        // Task 59: the README names every shape, the detector's labels too. Audit STORE-11: the one-class vent model of
        // build 93 on gives no label, so the six labels are what older answers can carry, and its confidence starts at 0.5.
        XCTAssertTrue(readme.contains("the shape"), readme)
        XCTAssertTrue(readme.contains("rectangle; in answers from before"), readme)
        XCTAssertTrue(readme.contains("square, round, slot, floor, wall, or fan"))
        XCTAssertTrue(readme.contains("its best confidence, 0.5 to 1"), readme)
    }
}
