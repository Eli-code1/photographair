import XCTest
import simd
@testable import IndoorAirMapperCore

final class ScanAlignmentCheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func demoGeometry() -> RoomGeometry {
        DemoClassroom.make(now: now).geometry
    }

    /// Points spread over every wall of the geometry, between 0.6 m and 2.4 m above the floor,
    /// the way raycasts from a camera at head height would land.
    private func hitsOnWalls(of geometry: RoomGeometry) -> [SIMD3<Float>] {
        geometry.surfaces.filter { $0.kind == .wall }.flatMap { wall -> [SIMD3<Float>] in
            let matrix = wall.transform.simdMatrix
            let halfWidth = wall.dimensions.x / 2
            return [-0.8, -0.3, 0.2, 0.7].flatMap { (along: Float) -> [SIMD3<Float>] in
                [-0.3, 0.3].map { (up: Float) -> SIMD3<Float> in
                    let local = SIMD4<Float>(along * halfWidth, up * wall.dimensions.y, 0, 1)
                    let world = matrix * local
                    return SIMD3(world.x, world.y, world.z)
                }
            }
        }
    }

    private func rotatedAboutVertical(_ points: [SIMD3<Float>], degrees: Float) -> [SIMD3<Float>] {
        let rotation = simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0))
        return points.map { rotation.act($0) }
    }

    func testHitsOnTheWallsAreAligned() {
        let geometry = demoGeometry()
        let hits = hitsOnWalls(of: geometry)

        let result = ScanAlignmentCheck.evaluate(hits: hits, geometry: geometry)

        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.sampleCount, hits.count)
        XCTAssertEqual(result.agreeingCount, hits.count)
        XCTAssertEqual(result.medianDistanceMeters ?? 1, 0, accuracy: 0.001)
    }

    func testHitsTurned78DegreesAboutTheVerticalAxisAreSuspect() {
        let geometry = demoGeometry()
        let hits = rotatedAboutVertical(hitsOnWalls(of: geometry), degrees: 78)

        let result = ScanAlignmentCheck.evaluate(hits: hits, geometry: geometry)

        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.sampleCount, hits.count)
        XCTAssertLessThan(Double(result.agreeingCount), Double(result.sampleCount) * 0.5)
        XCTAssertGreaterThan(result.medianDistanceMeters ?? 0, ScanAlignmentConstants.toleranceMeters)
    }

    func testThreeHitsAreNotEnoughData() {
        let geometry = demoGeometry()
        let hits = Array(hitsOnWalls(of: geometry).prefix(3))

        let result = ScanAlignmentCheck.evaluate(hits: hits, geometry: geometry)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.sampleCount, 3)
    }

    func testEmptyGeometryIsNotEnoughData() {
        let hits = hitsOnWalls(of: demoGeometry())
        let empty = RoomGeometry(source: .roomPlan, capturedAt: now)

        let result = ScanAlignmentCheck.evaluate(hits: hits, geometry: empty)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.agreeingCount, 0)
        XCTAssertNil(result.medianDistanceMeters)
    }

    func testNoHitsAreNotEnoughData() {
        let result = ScanAlignmentCheck.evaluate(hits: [], geometry: demoGeometry())

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.sampleCount, 0)
        XCTAssertNil(result.medianDistanceMeters)
    }

    func testNonFiniteHitsAreIgnored() {
        let geometry = demoGeometry()
        let good = Array(hitsOnWalls(of: geometry).prefix(ScanAlignmentConstants.minimumSampleCount))
        let bad: [SIMD3<Float>] = [SIMD3(.nan, 0, 0), SIMD3(0, .infinity, 0), SIMD3(0, 0, -.infinity)]

        let result = ScanAlignmentCheck.evaluate(hits: bad + good + bad, geometry: geometry)

        XCTAssertEqual(result.sampleCount, good.count)
        XCTAssertEqual(result.agreeingCount, good.count)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testNonFiniteHitsDoNotCountTowardTheMinimum() {
        let geometry = demoGeometry()
        let good = Array(hitsOnWalls(of: geometry).prefix(ScanAlignmentConstants.minimumSampleCount - 1))
        let bad = Array(repeating: SIMD3<Float>(.nan, .nan, .nan), count: 10)

        let result = ScanAlignmentCheck.evaluate(hits: good + bad, geometry: geometry)

        XCTAssertEqual(result.sampleCount, good.count)
        XCTAssertEqual(result.verdict, .insufficientData)
    }

    func testExactlyHalfAgreeingIsAligned() {
        let geometry = demoGeometry()
        let onWalls = Array(hitsOnWalls(of: geometry).prefix(4))
        // The middle of the room at 1.5 m height is far from every wall and from the floor.
        let inTheAir = Array(repeating: SIMD3<Float>(0, 1.5, 0), count: 4)

        let result = ScanAlignmentCheck.evaluate(hits: onWalls + inTheAir, geometry: geometry)

        XCTAssertEqual(result.sampleCount, 8)
        XCTAssertEqual(result.agreeingCount, 4)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testOneLessThanHalfAgreeingIsSuspect() {
        let geometry = demoGeometry()
        let onWalls = Array(hitsOnWalls(of: geometry).prefix(3))
        let inTheAir = Array(repeating: SIMD3<Float>(0, 1.5, 0), count: 5)

        let result = ScanAlignmentCheck.evaluate(hits: onWalls + inTheAir, geometry: geometry)

        XCTAssertEqual(result.agreeingCount, 3)
        XCTAssertEqual(result.verdict, .suspect)
    }

    func testAHitJustInsideTheToleranceAgreesAndJustOutsideDoesNot() {
        let geometry = demoGeometry()
        // The demo floor is at y = 0 and the room is centered on the origin.
        let inside = Array(repeating: SIMD3<Float>(0.5, 0.09, 0.5), count: 8)
        let outside = Array(repeating: SIMD3<Float>(0.5, 0.11, 0.5), count: 8)

        XCTAssertEqual(ScanAlignmentCheck.evaluate(hits: inside, geometry: geometry).agreeingCount, 8)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(hits: outside, geometry: geometry).agreeingCount, 0)
    }

    func testConstantsHaveTheRuledValues() {
        XCTAssertEqual(ScanAlignmentConstants.toleranceMeters, 0.10)
        XCTAssertEqual(ScanAlignmentConstants.minimumSampleCount, 8)
        XCTAssertEqual(ScanAlignmentConstants.minimumAgreeingFraction, 0.5)
    }

    func testDocumentRoundTripsWithSchemaVersion() throws {
        let roomID = UUID()
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 3, medianDistanceMeters: 1.25, verdict: .suspect)
        let document = ScanAlignmentDocument(roomID: roomID, checkedAt: now, result: result)

        let data = try JSONCoding.encoder().encode(document)
        let decoded = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(decoded, document)
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        XCTAssertEqual(Set(json.keys), ["schemaVersion", "roomID", "checkedAt", "result", "userOverride"])
        XCTAssertEqual((json["result"] as? [String: Any])?["verdict"] as? String, "suspect")
        XCTAssertEqual(json["userOverride"] as? Bool, false)
    }

    func testDocumentRecordsThatTheUserContinuedAnyway() throws {
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 3, medianDistanceMeters: 1.25, verdict: .suspect)
        let document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result, userOverride: true)

        let data = try JSONCoding.encoder().encode(document)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["userOverride"] as? Bool, true)
        XCTAssertEqual(try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data), document)
    }

    func testADocumentWithoutTheOverrideFieldDecodesAsNotOverridden() throws {
        let json = """
        {"schemaVersion":1,"roomID":"\(UUID().uuidString)","checkedAt":"2026-09-27T12:00:00Z",
         "result":{"sampleCount":9,"agreeingCount":9,"medianDistanceMeters":0.01,"verdict":"aligned"}}
        """
        let document = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: Data(json.utf8))
        XCTAssertFalse(document.userOverride)
    }

    func testPlacementIsBlockedOnlyForASuspectScanThatWasNotOverridden() {
        func document(_ verdict: ScanAlignmentVerdict, userOverride: Bool) -> ScanAlignmentDocument {
            let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 3, medianDistanceMeters: 1, verdict: verdict)
            return ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result, userOverride: userOverride)
        }
        XCTAssertTrue(document(.suspect, userOverride: false).blocksPlacement)
        XCTAssertFalse(document(.suspect, userOverride: true).blocksPlacement)
        XCTAssertFalse(document(.aligned, userOverride: false).blocksPlacement)
        XCTAssertFalse(document(.insufficientData, userOverride: false).blocksPlacement)
    }

    func testScanAlignmentArtifactFileName() {
        XCTAssertEqual(RoomArtifact.scanAlignment.fileName, "scan-alignment.json")
    }
}
