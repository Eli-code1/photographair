import XCTest
import simd
@testable import IndoorAirMapperCore

/// The vertical part of the alignment check. A frame that is shifted up or down keeps points of
/// a wall on the plane of that wall, so the wall test cannot see it. The floor can.
///
/// The numbers are from the field: the frame was 0.46 m too low and 1.16 m to the side.
final class ScanAlignmentFloorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let fieldDrop: Float = 0.46
    private let fieldSideways: Float = 1.16

    private func geometry() -> RoomGeometry {
        DemoClassroom.make(now: now).geometry
    }

    private func wallSamples(_ geometry: RoomGeometry) -> [ScanAlignmentSample] {
        geometry.surfaces.filter { $0.kind == .wall }.flatMap { wall -> [ScanAlignmentSample] in
            let matrix = wall.transform.simdMatrix
            return [-0.6, -0.2, 0.2, 0.6].map { (along: Float) -> ScanAlignmentSample in
                let world = matrix * SIMD4<Float>(along * wall.dimensions.x / 2, 0, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: wall.worldNormal)
            }
        }
    }

    /// Points on the floor around the middle of the room, where a camera that looks down hits it.
    private func floorSamples(_ geometry: RoomGeometry, count: Int = 12) -> [ScanAlignmentSample] {
        let floorY = geometry.floorY ?? 0
        return (0..<count).map { index in
            let angle = Float(index) / Float(count) * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(cos(angle) * 1.2, floorY, sin(angle) * 1.2), normal: up)
        }
    }

    /// Points on a table top, 0.74 m above the floor.
    private func tableSamples(_ geometry: RoomGeometry) -> [ScanAlignmentSample] {
        let floorY = geometry.floorY ?? 0
        return (0..<6).map { ScanAlignmentSample(position: SIMD3(0.5 + Float($0) * 0.1, floorY + 0.74, 0.2), normal: up) }
    }

    private func shifted(_ samples: [ScanAlignmentSample], by shift: SIMD3<Float>) -> [ScanAlignmentSample] {
        samples.map { ScanAlignmentSample(position: $0.position + shift, normal: $0.normal) }
    }

    func testUnshiftedSamplesAreAligned() {
        let model = geometry()
        let result = ScanAlignmentCheck.evaluate(samples: wallSamples(model) + floorSamples(model) + tableSamples(model), geometry: model)

        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.floorSampleCount, 12)
        XCTAssertEqual(result.floorOffsetMeters ?? 1, 0, accuracy: 0.001)
    }

    func testAFrameThatIs46CentimetersTooLowIsSuspectByTheFloorTestAlthoughTheWallsMatch() {
        let model = geometry()
        let samples = shifted(wallSamples(model) + floorSamples(model) + tableSamples(model), by: SIMD3(0, -fieldDrop, 0))

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)

        // The walls of the demo room are 3 m high, so points at half height stay on them.
        XCTAssertEqual(result.agreeingCount, result.sampleCount, "the wall test alone passes")
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
        XCTAssertEqual(result.floorOffsetMeters ?? 0, Double(fieldDrop), accuracy: 0.001)
    }

    func testAFrameThatIsTooHighIsSuspectToo() {
        let model = geometry()
        let samples = shifted(wallSamples(model) + floorSamples(model), by: SIMD3(0, 0.30, 0))

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)

        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
    }

    func testAFrameThatIs116CentimetersToTheSideIsSuspectByTheWallTest() {
        let model = geometry()
        // Toward the east wall. The floor stays at its height.
        let samples = shifted(wallSamples(model) + floorSamples(model), by: SIMD3(fieldSideways, 0, 0))

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)

        XCTAssertEqual(result.floorOffsetMeters ?? 1, 0, accuracy: 0.001, "the floor test alone passes")
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
    }

    func testTheShiftFromTheFieldIsSuspect() {
        let model = geometry()
        let samples = shifted(wallSamples(model) + floorSamples(model), by: SIMD3(fieldSideways, -fieldDrop, 0))
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: samples, geometry: model).verdict, .suspect)
    }

    func testWithoutFloorSamplesTheVerticalTestCannotDecide() {
        let model = geometry()
        let result = ScanAlignmentCheck.evaluate(samples: wallSamples(model), geometry: model)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewFloorSamples)
        XCTAssertEqual(result.floorSampleCount, 0)
        XCTAssertNil(result.floorOffsetMeters)
        XCTAssertTrue(ScanRules.alignmentMessage(for: result)?.contains("floor") == true)
    }

    func testFourFloorSamplesAreTooFew() {
        let model = geometry()
        let few = Array(floorSamples(model).prefix(ScanAlignmentConstants.minimumFloorSampleCount - 1))
        let result = ScanAlignmentCheck.evaluate(samples: wallSamples(model) + few, geometry: model)
        XCTAssertEqual(result.reason, .tooFewFloorSamples)
    }

    func testWithoutWallSamplesTheWallTestCannotDecide() {
        let model = geometry()
        let result = ScanAlignmentCheck.evaluate(samples: floorSamples(model), geometry: model)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewWallSamples)
    }

    func testAFailedTestCountsMoreThanATestThatCouldNotDecide() {
        let model = geometry()
        let samples = shifted(floorSamples(model), by: SIMD3(0, -fieldDrop, 0))
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
    }

    func testTableTopsAreNotTakenForTheFloor() {
        let model = geometry()
        // Far more samples on the table than on the floor.
        let table = (0..<40).map { _ in tableSamples(model) }.flatMap { $0 }
        let result = ScanAlignmentCheck.evaluate(samples: wallSamples(model) + floorSamples(model) + table, geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.floorSampleCount, 12)
    }

    func testCeilingsAreNotTakenForTheFloor() {
        let model = geometry()
        let ceiling = (0..<12).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.1, (model.ceilingY ?? 3), 0), normal: SIMD3(0, -1, 0)) }
        let result = ScanAlignmentCheck.evaluate(samples: wallSamples(model) + ceiling, geometry: model)
        XCTAssertEqual(result.floorSampleCount, 0)
        XCTAssertEqual(result.reason, .tooFewFloorSamples)
    }

    func testAnOffsetJustInsideTheToleranceIsAligned() {
        let model = geometry()
        let inside = shifted(wallSamples(model) + floorSamples(model), by: SIMD3(0, -0.04, 0))
        let outside = shifted(wallSamples(model) + floorSamples(model), by: SIMD3(0, -0.06, 0))
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: inside, geometry: model).verdict, .aligned)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: outside, geometry: model).verdict, .suspect)
    }

    func testAModelWithoutAFloorCannotBeCheckedVertically() {
        var model = geometry()
        model.surfaces.removeAll { $0.kind == .floor }
        let complete = geometry()
        let result = ScanAlignmentCheck.evaluate(samples: wallSamples(complete) + floorSamples(complete), geometry: model)
        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .noFloorInModel)
    }

    func testConstants() {
        XCTAssertEqual(ScanAlignmentConstants.floorToleranceMeters, 0.05)
        XCTAssertEqual(ScanAlignmentConstants.minimumFloorSampleCount, 5)
        XCTAssertEqual(ScanAlignmentConstants.upFacingNormalLimitDegrees, 30)
    }

    // MARK: - Texts and documents

    func testMessages() {
        func result(_ verdict: ScanAlignmentVerdict, _ reason: ScanAlignmentReason?, offset: Double? = nil) -> ScanAlignmentResult {
            ScanAlignmentResult(sampleCount: 20, agreeingCount: 10, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: verdict, floorSampleCount: 9, floorOffsetMeters: offset, reason: reason)
        }
        XCTAssertNil(ScanRules.alignmentMessage(for: result(.aligned, nil)))
        XCTAssertEqual(ScanRules.alignmentMessage(for: result(.suspect, .wallsDoNotMatch)), ScanRules.alignmentSuspectMessage)
        XCTAssertEqual(
            ScanRules.alignmentMessage(for: result(.suspect, .floorHeightDoesNotMatch, offset: 0.46)),
            "The floor of the room model is not at the height where the camera finds the floor (0.46 m apart). "
                + "Annotations placed now could be at the wrong height. Scan the room again, moving slowly for at least 15 seconds."
        )
        XCTAssertEqual(
            ScanRules.alignmentMessage(for: result(.insufficientData, .tooFewFloorSamples)),
            "The app could not check the height of the floor, because too little of the floor was seen. "
                + "Scan again and point the iPad at the floor too, or continue and check positions in Review in 3D."
        )
        XCTAssertEqual(ScanRules.alignmentMessage(for: result(.insufficientData, .tooFewWallSamples)), ScanRules.alignmentUncheckedMessage(reason: nil))
    }

    func testTheNumberInTheMessageUsesADot() {
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 10, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: .suspect, floorSampleCount: 9, floorOffsetMeters: 1.5, reason: .floorHeightDoesNotMatch)
        XCTAssertTrue(ScanRules.alignmentMessage(for: result)?.contains("1.50 m") == true)
    }

    func testTheNewFieldsRoundTripAndOlderDocumentsStillDecode() throws {
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 10, ignoredSampleCount: 4, medianDistanceMeters: 0.03, verdict: .suspect, floorSampleCount: 9, floorOffsetMeters: 0.46, reason: .floorHeightDoesNotMatch)
        let document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result)
        let data = try JSONCoding.encoder().encode(document)
        XCTAssertEqual(try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data), document)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((json["result"] as? [String: Any])?["reason"] as? String, "floorHeightDoesNotMatch")

        let older = """
        {"schemaVersion":1,"roomID":"\(UUID().uuidString)","checkedAt":"2026-09-27T12:00:00Z","userOverride":false,"acknowledgedUnchecked":false,
         "result":{"sampleCount":167,"agreeingCount":121,"ignoredSampleCount":60,"medianDistanceMeters":0.042,"verdict":"aligned"}}
        """
        let decoded = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: Data(older.utf8))
        XCTAssertEqual(decoded.result.floorSampleCount, 0)
        XCTAssertNil(decoded.result.floorOffsetMeters)
        XCTAssertNil(decoded.result.reason)
        XCTAssertTrue(decoded.allowsPlacement)
    }

    func testTheBlockMessageOfADocumentNamesTheFloorWhenThatIsTheReason() {
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 10, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: .suspect, floorSampleCount: 9, floorOffsetMeters: 0.46, reason: .floorHeightDoesNotMatch)
        let document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result)
        XCTAssertEqual(ScanRules.placementBlockMessage(for: document), ScanRules.alignmentMessage(for: result))
    }
}
