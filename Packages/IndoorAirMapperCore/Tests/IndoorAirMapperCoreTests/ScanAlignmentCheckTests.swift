import XCTest
import simd
@testable import IndoorAirMapperCore

final class ScanAlignmentCheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    private func demoGeometry() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        // Since task 43 samples that meet a wall in a door or a window are left out. The
        // counts below are of the walls, so the room has neither.
        geometry.surfaces.removeAll { $0.kind == .door || $0.kind == .window }
        return geometry
    }

    /// Samples spread over every wall of the geometry, between 0.6 m and 2.4 m above the floor,
    /// the way raycasts from a camera at head height would land. The normal is the wall's normal.
    private func samplesOnWalls(of geometry: RoomGeometry) -> [ScanAlignmentSample] {
        geometry.surfaces.filter { $0.kind == .wall }.flatMap { wall -> [ScanAlignmentSample] in
            let matrix = wall.transform.simdMatrix
            let halfWidth = wall.dimensions.x / 2
            let places: [Float] = (0..<20).map { (Float($0) + 0.5) / 20 * 1.8 - 0.9 }
            return places.flatMap { (along: Float) -> [ScanAlignmentSample] in
                [-0.3, 0.3].map { (upward: Float) -> ScanAlignmentSample in
                    let world = matrix * SIMD4<Float>(along * halfWidth, upward * wall.dimensions.y, 0, 1)
                    return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: wall.worldNormal)
                }
            }
        }
    }

    /// Samples on the floor around the world origin, where a camera that looks down would hit it.
    private func samplesOnFloor(count: Int = 24) -> [ScanAlignmentSample] {
        let floorY = demoGeometry().floorY ?? 0
        return (0..<count).map { index in
            let angle = Float(index) / Float(count) * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(cos(angle) * 0.8, floorY, sin(angle) * 0.8), normal: up)
        }
    }

    /// The same physical situation as a room model that is turned against the camera view.
    private func turned(_ samples: [ScanAlignmentSample], degrees: Float) -> [ScanAlignmentSample] {
        let rotation = simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0))
        return samples.map { ScanAlignmentSample(position: rotation.act($0.position), normal: $0.normal.map { rotation.act($0) }) }
    }

    /// The walls of the demo room in two groups: one direction and the direction across it.
    private func wallsByDirection(_ geometry: RoomGeometry) -> (first: [RoomSurface], second: [RoomSurface]) {
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        guard let reference = walls.first?.worldNormal else { return ([], []) }
        return (
            walls.filter { abs(simd_dot($0.worldNormal, reference)) > 0.9 },
            walls.filter { abs(simd_dot($0.worldNormal, reference)) < 0.1 }
        )
    }

    /// Samples on walls, taking turns between the two directions of walls, starting with the first.
    private func samplesOnWallsTakingTurns(_ geometry: RoomGeometry, count: Int) -> [ScanAlignmentSample] {
        let groups = wallsByDirection(geometry)
        let all = samplesOnWalls(of: geometry)
        let first = all.filter { sample in groups.first.contains { $0.worldNormal == sample.normal } }
        let second = all.filter { sample in groups.second.contains { $0.worldNormal == sample.normal } }
        return (0..<count).compactMap { index in
            let group = index.isMultiple(of: 2) ? first : second
            return index / 2 < group.count ? group[index / 2] : nil
        }
    }

    /// The middle of the room at 1.5 m height is far from every wall. The normals are those of
    /// walls, taking turns between the two directions, starting with the second.
    private func inTheAir(_ geometry: RoomGeometry, count: Int) -> [ScanAlignmentSample] {
        let groups = wallsByDirection(geometry)
        let normals = [groups.second.first?.worldNormal, groups.first.first?.worldNormal].compactMap { $0 }
        guard !normals.isEmpty else { return [] }
        return (0..<count).map { ScanAlignmentSample(position: SIMD3(0, 1.5, 0), normal: normals[$0 % normals.count]) }
    }

    // MARK: - Verdicts

    func testWallSamplesOnAModelThatLinesUpAreAligned() {
        let geometry = demoGeometry()
        let samples = samplesOnWalls(of: geometry)

        let result = ScanAlignmentCheck.evaluate(samples: samples + samplesOnFloor(), geometry: geometry)

        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.sampleCount, samples.count)
        XCTAssertEqual(result.agreeingCount, samples.count)
        XCTAssertEqual(result.floorSampleCount, 24)
        XCTAssertEqual(result.ignoredSampleCount, 0)
        XCTAssertEqual(result.medianDistanceMeters ?? 1, 0, accuracy: 0.001)
    }

    func testWallSamplesOnAModelTurned78DegreesAreSuspect() {
        let geometry = demoGeometry()
        let samples = turned(samplesOnWalls(of: geometry), degrees: 78)

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)

        XCTAssertEqual(result.verdict, .suspect)
        // Task 125: a sample that misses its wall and lies in the box of furniture of the room
        // model is left out. Of the turned samples 2 of 160 land in the demo room's furniture.
        XCTAssertEqual(result.sampleCount + result.furnitureSampleCount, samples.count)
        XCTAssertLessThanOrEqual(result.furnitureSampleCount, 2)
        XCTAssertLessThan(Double(result.agreeingCount), Double(result.sampleCount) * ScanAlignmentConstants.minimumAgreeingFraction)
        XCTAssertGreaterThan(result.medianDistanceMeters ?? 0, ScanAlignmentConstants.toleranceMeters)
    }

    func testFloorOnlySamplesOnAModelTurned78DegreesAreNotEnoughData() {
        // A turn about the vertical axis hardly moves floor points near the origin, so they
        // would all "agree" with the floor of a turned model. They must not count.
        let geometry = demoGeometry()
        let samples = turned(samplesOnFloor(), degrees: 78)

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewWallSamples)
        XCTAssertEqual(result.sampleCount, 0)
        // They are used for the height of the floor, and for nothing else.
        XCTAssertEqual(result.floorSampleCount, samples.count)
    }

    func testMixedSamplesAreJudgedByTheWallSamplesOnly() {
        let geometry = demoGeometry()
        let walls = turned(samplesOnWalls(of: geometry), degrees: 78)
        let floor = turned(samplesOnFloor(count: 100), degrees: 78)

        let result = ScanAlignmentCheck.evaluate(samples: floor + walls, geometry: geometry)

        XCTAssertEqual(result.verdict, .suspect)
        // Task 125: the few that land in the furniture of the room model are left out.
        XCTAssertEqual(result.sampleCount + result.furnitureSampleCount, walls.count)
        XCTAssertLessThanOrEqual(result.furnitureSampleCount, 2)
        XCTAssertEqual(result.floorSampleCount, floor.count)
    }

    func testWallSamplesAreComparedWithVerticalSurfacesOnly() {
        // A sample with a wall's normal that lies on the floor of the model is not on a wall of the model.
        let samples = Array(repeating: ScanAlignmentSample(position: SIMD3(0.5, 0.02, 0.5), normal: SIMD3(0, 0, 1)), count: 8)
        // Without the furniture of the demo room: the table stands at this place.
        var geometry = demoGeometry()
        geometry.objects = []

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)

        XCTAssertEqual(result.sampleCount, 8)
        XCTAssertEqual(result.agreeingCount, 0)
        XCTAssertEqual(result.verdict, .suspect)
    }

    func testSevenWallSamplesAreNotEnoughData() {
        let geometry = demoGeometry()
        let samples = Array(samplesOnWalls(of: geometry).prefix(ScanAlignmentConstants.minimumSampleCount - 1))

        let result = ScanAlignmentCheck.evaluate(samples: samples + samplesOnFloor(), geometry: geometry)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.sampleCount, 7)
    }

    func testAModelWithoutVerticalSurfacesIsNotEnoughData() {
        let samples = samplesOnWalls(of: demoGeometry())
        var floorOnly = demoGeometry()
        floorOnly.surfaces.removeAll { $0.kind != .floor }
        let empty = RoomGeometry(source: .roomPlan, capturedAt: now)

        for geometry in [floorOnly, empty] {
            let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)
            XCTAssertEqual(result.verdict, .insufficientData)
            XCTAssertEqual(result.agreeingCount, 0)
            XCTAssertNil(result.medianDistanceMeters)
        }
    }

    func testNoSamplesAreNotEnoughData() {
        let result = ScanAlignmentCheck.evaluate(samples: [], geometry: demoGeometry())

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.sampleCount, 0)
        XCTAssertNil(result.medianDistanceMeters)
    }

    func testSamplesWithoutAUsableNormalOrPositionAreIgnored() {
        let geometry = demoGeometry()
        let good = samplesOnWallsTakingTurns(geometry, count: ScanAlignmentConstants.minimumSampleCount)
        let position = good[0].position
        let bad = [
            ScanAlignmentSample(position: position, normal: nil),
            ScanAlignmentSample(position: position, normal: SIMD3(0, 0, 0)),
            ScanAlignmentSample(position: position, normal: SIMD3(.nan, 0, 1)),
            ScanAlignmentSample(position: SIMD3(.nan, 0, 0), normal: SIMD3(1, 0, 0)),
            ScanAlignmentSample(position: SIMD3(0, .infinity, 0), normal: SIMD3(1, 0, 0)),
        ]

        let result = ScanAlignmentCheck.evaluate(samples: bad + good + bad + samplesOnFloor(), geometry: geometry)

        XCTAssertEqual(result.sampleCount, good.count)
        XCTAssertEqual(result.agreeingCount, good.count)
        XCTAssertEqual(result.ignoredSampleCount, bad.count * 2)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testASampleCountsAsVerticalWithin30DegreesOfHorizontal() {
        func sample(tiltDegrees: Float) -> ScanAlignmentSample {
            let tilt = tiltDegrees * .pi / 180
            return ScanAlignmentSample(position: SIMD3(0, 1, 0), normal: SIMD3(cos(tilt), sin(tilt), 0) * 3)
        }
        XCTAssertEqual(sample(tiltDegrees: 0).isOnVerticalSurface, true)
        XCTAssertEqual(sample(tiltDegrees: 29).isOnVerticalSurface, true)
        XCTAssertEqual(sample(tiltDegrees: -29).isOnVerticalSurface, true)
        XCTAssertEqual(sample(tiltDegrees: 31).isOnVerticalSurface, false)
        XCTAssertEqual(sample(tiltDegrees: 90).isOnVerticalSurface, false)
        XCTAssertNil(ScanAlignmentSample(position: SIMD3(0, 1, 0), normal: nil).isOnVerticalSurface)
    }

    // MARK: - Threshold

    private func verdict(agreeing: Int, of total: Int) -> ScanAlignmentVerdict {
        let geometry = demoGeometry()
        let samples = samplesOnWallsTakingTurns(geometry, count: agreeing) + inTheAir(geometry, count: total - agreeing)
        let result = ScanAlignmentCheck.evaluate(samples: samples + samplesOnFloor(), geometry: geometry)
        XCTAssertEqual(result.sampleCount, total)
        XCTAssertEqual(result.agreeingCount, agreeing)
        return result.verdict
    }

    func testTheOwnersScansThatLinedUpAreAligned() {
        // The owner's walked scans that lined up: 58 to 72 percent of the wall samples agreed.
        XCTAssertEqual(verdict(agreeing: 58, of: 100), .aligned)
        XCTAssertEqual(verdict(agreeing: 66, of: 100), .aligned)
        XCTAssertEqual(verdict(agreeing: 121, of: 167), .aligned)
        // Scans whose model was turned: none of 55 to 57 agreed.
        XCTAssertEqual(verdict(agreeing: 0, of: 56), .suspect)
    }

    func testWhatTheFirstTestDeviceMeasuredInGoodScansIsSuspectByTheRuleOfToday() {
        // Known cost of the stricter rule. On the first test device, with an iPad that stood
        // still and samples from raycasts, 24 to 40 percent agreed in scans that lined up.
        // With one half required, those would be called suspect. The share with samples from
        // depth, and with furniture of the room model left out, has to be measured.
        XCTAssertEqual(verdict(agreeing: 20, of: 82), .suspect)
        XCTAssertEqual(verdict(agreeing: 21, of: 73), .suspect)
        XCTAssertEqual(verdict(agreeing: 23, of: 57), .suspect)
    }

    func testJustMoreThanHalfAgreeingIsAligned() {
        XCTAssertEqual(verdict(agreeing: 31, of: 60), .aligned)
    }

    func testExactlyHalfAgreeingIsSuspectBecauseOfTheMedian() {
        // The sample in the middle is the first one that is far from its wall.
        XCTAssertEqual(verdict(agreeing: 30, of: 60), .suspect)
    }

    func testLessThanHalfAgreeingIsSuspect() {
        XCTAssertEqual(verdict(agreeing: 28, of: 60), .suspect)
    }

    func testAFewAgreeingSamplesAreNotEnoughEvenWhenTheirShareIsLarge() {
        // 4 of 8 is half, but four samples can agree by chance.
        XCTAssertEqual(verdict(agreeing: 4, of: 8), .suspect)
        XCTAssertEqual(verdict(agreeing: 5, of: 8), .aligned)
    }

    func testASampleJustInsideTheToleranceAgreesAndJustOutsideDoesNot() {
        let geometry = demoGeometry()
        let wall = geometry.surfaces.first { $0.kind == .wall }
        let normal = wall?.worldNormal ?? SIMD3(0, 0, 1)
        let onWall = (wall?.transform.position ?? .zero)
        let inside = Array(repeating: ScanAlignmentSample(position: onWall + normal * 0.09, normal: normal), count: 8)
        let outside = Array(repeating: ScanAlignmentSample(position: onWall + normal * 0.11, normal: normal), count: 8)

        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: inside, geometry: geometry).agreeingCount, 8)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: outside, geometry: geometry).agreeingCount, 0)
    }

    func testConstantsHaveTheRuledValues() {
        XCTAssertEqual(ScanAlignmentConstants.toleranceMeters, 0.10)
        XCTAssertEqual(ScanAlignmentConstants.minimumSampleCount, 8)
        XCTAssertEqual(ScanAlignmentConstants.minimumAgreeingFraction, 0.1)
        XCTAssertEqual(ScanAlignmentConstants.minimumAgreeingFractionPerDirection, 0.5)
        XCTAssertEqual(ScanAlignmentConstants.minimumAgreeingCount, 5)
        XCTAssertEqual(ScanAlignmentConstants.verticalNormalLimitDegrees, 30)
        // 200 while samples came from raycasts. See the constant for why it is more now.
        XCTAssertEqual(ScanAlignmentConstants.maximumSamplesDuringCapture, 12_000)
        XCTAssertEqual(ScanAlignmentConstants.secondsBetweenSamplesDuringCapture, 2)
    }

    // MARK: - Collecting samples during a capture

    func testTheCollectorKeepsAtMostTheMaximum() {
        var collector = ScanAlignmentSampleCollector()
        let batch = Array(repeating: ScanAlignmentSample(position: SIMD3(1, 1, 1), normal: SIMD3(1, 0, 0)), count: 400)
        for round in 0..<90 {
            collector.add(batch, at: Double(round) * ScanAlignmentConstants.secondsBetweenSamplesDuringCapture)
            XCTAssertLessThanOrEqual(collector.samples.count, ScanAlignmentConstants.maximumSamplesDuringCapture + ScanAlignmentConstants.thinningSlack + batch.count)
        }
        XCTAssertGreaterThan(collector.samples.count, ScanAlignmentConstants.maximumSamplesDuringCapture / 2)
    }

    func testTheCollectorSaysWhenTheNextSamplesAreDue() {
        var collector = ScanAlignmentSampleCollector()
        XCTAssertTrue(collector.isDue(at: 100))
        collector.add([], at: 100)
        XCTAssertFalse(collector.isDue(at: 101.9))
        XCTAssertTrue(collector.isDue(at: 102))
    }

    func testAFullCollectorMakesRoomAndKeepsTakingSamplesEveryTwoSeconds() {
        var collector = ScanAlignmentSampleCollector()
        let batch = Array(repeating: ScanAlignmentSample(position: SIMD3(1, 1, 1), normal: SIMD3(1, 0, 0)), count: 1000)
        let interval = ScanAlignmentConstants.secondsBetweenSamplesDuringCapture
        for round in 0..<50 {
            collector.add(batch, at: Double(round) * interval)
            XCTAssertLessThanOrEqual(collector.samples.count, ScanAlignmentConstants.maximumSamplesDuringCapture + ScanAlignmentConstants.thinningSlack + batch.count)
        }
        // However long the capture runs, the next samples are due after two seconds, so the
        // warnings of the capture screen keep reacting.
        XCTAssertFalse(collector.isDue(at: 49 * interval + interval - 0.1))
        XCTAssertTrue(collector.isDue(at: 49 * interval + interval))
    }

    // MARK: - Document

    func testDocumentRoundTripsWithSchemaVersion() throws {
        let roomID = UUID()
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 3, ignoredSampleCount: 7, medianDistanceMeters: 1.25, verdict: .suspect)
        let document = ScanAlignmentDocument(roomID: roomID, checkedAt: now, result: result)

        let data = try JSONCoding.encoder().encode(document)
        let decoded = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(decoded, document)
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        XCTAssertEqual(Set(json.keys), ["schemaVersion", "roomID", "checkedAt", "result", "userOverride", "acknowledgedUnchecked"])
        XCTAssertEqual((json["result"] as? [String: Any])?["verdict"] as? String, "suspect")
        XCTAssertEqual(json["userOverride"] as? Bool, false)
        XCTAssertEqual(json["acknowledgedUnchecked"] as? Bool, false)
    }

    func testDocumentRecordsTheChoicesOfTheUser() throws {
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 3, ignoredSampleCount: 0, medianDistanceMeters: 1.25, verdict: .suspect)
        var document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result, userOverride: true)
        document.acknowledgedUnchecked = true

        let data = try JSONCoding.encoder().encode(document)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["userOverride"] as? Bool, true)
        XCTAssertEqual(json["acknowledgedUnchecked"] as? Bool, true)
        XCTAssertEqual(try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data), document)
    }

    func testADocumentForAScanThatCouldNotBeCheckedSaysWhy() throws {
        let document = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)

        let data = try JSONCoding.encoder().encode(document)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["notChecked"] as? String, "frameNotHeld")
        XCTAssertEqual(document.result.verdict, .insufficientData)
        XCTAssertEqual(document.result.sampleCount, 0)
        XCTAssertTrue(document.needsCheck)
        XCTAssertEqual(try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data), document)
    }

    func testADocumentFromAnEarlierVersionDecodes() throws {
        // Written by the first version of the check: no override fields, no ignored count.
        let json = """
        {"schemaVersion":1,"roomID":"\(UUID().uuidString)","checkedAt":"2026-09-27T12:00:00Z",
         "result":{"sampleCount":9,"agreeingCount":9,"medianDistanceMeters":0.01,"verdict":"aligned"}}
        """
        let document = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: Data(json.utf8))
        XCTAssertFalse(document.userOverride)
        XCTAssertFalse(document.acknowledgedUnchecked)
        XCTAssertNil(document.notChecked)
        XCTAssertEqual(document.result.ignoredSampleCount, 0)
        XCTAssertFalse(document.needsCheck)
    }

    func testScanAlignmentArtifactFileName() {
        XCTAssertEqual(RoomArtifact.scanAlignment.fileName, "scan-alignment.json")
    }
}
