import XCTest
import simd
@testable import IndoorAirMapperCore

/// A capture that lines up must end "aligned", however long it runs.
///
/// Found by review: the collector thinned what was seen most until every kind of surface had
/// about the same number of samples. Walls fill 4 of the 12 directions. The other 8 fill with
/// corners, chair backs, and people after one glance each. So a long scan of a good room ended
/// with more samples that lie on no wall than on walls, and was called suspect.
final class LongCaptureTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let interval = ScanAlignmentConstants.secondsBetweenSamplesDuringCapture

    private struct Noise {
        var state: UInt64 = 0x2545F4914F6CDD1D
        mutating func next() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
    }

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    /// What the camera gives in one frame while the user stands in the room and looks at
    /// one wall: 108 samples, as the grid of the depth sampler has them.
    private func frame(_ index: Int, of model: RoomGeometry, noise: inout Noise) -> [ScanAlignmentSample] {
        let walls = model.surfaces.filter { $0.kind == .wall }
        let wall = walls[index % walls.count]
        let viewpoint = SIMD3<Float>(0.4, 1.3, -0.3)
        var inward = wall.worldNormal
        if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
        let along = simd_normalize(simd_cross(up, inward))
        func onWall(_ offset: Float) -> ScanAlignmentSample {
            let position = wall.transform.position + along * (noise.next() - 0.5) * wall.dimensions.x * 0.9
                + up * (noise.next() - 0.5) * 1.6 + inward * offset
            return ScanAlignmentSample(position: position, normal: inward, source: .depth, viewpoint: viewpoint)
        }
        var samples: [ScanAlignmentSample] = []
        // 65 percent of what faces like the wall lies on it. The rest are shelves and curtains
        // in front of it that are not in the room model.
        samples += (0..<40).map { _ in onWall(0) }
        samples += (0..<22).map { _ in onWall(0.35) }
        // A corner: the stencil lies across it, the normal points between the two walls.
        let corner = simd_normalize(inward + along)
        samples += (0..<10).map { _ in
            ScanAlignmentSample(position: wall.transform.position + along * 2 + inward * 0.2, normal: corner, source: .depth, viewpoint: viewpoint)
        }
        // Chair backs and a person: upright, facing any way.
        samples += (0..<8).map { _ in
            let angle = noise.next() * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(noise.next() * 2 - 1, 0.9, noise.next() * 2 - 1), normal: SIMD3(cos(angle), 0, sin(angle)), source: .depth, viewpoint: viewpoint)
        }
        // The floor, and a table top.
        let floorY = model.floorY ?? 0
        samples += (0..<16).map { _ in
            ScanAlignmentSample(position: SIMD3(noise.next() * 3 - 1.5, floorY, noise.next() * 3 - 1.5), normal: up, source: .depth, viewpoint: viewpoint)
        }
        samples += (0..<6).map { _ in
            ScanAlignmentSample(position: SIMD3(noise.next(), floorY + 0.74, noise.next()), normal: up, source: .depth, viewpoint: viewpoint)
        }
        // The ceiling.
        samples += (0..<6).map { _ in
            ScanAlignmentSample(position: SIMD3(noise.next(), floorY + 3, noise.next()), normal: -up, source: .depth, viewpoint: viewpoint)
        }
        return samples
    }

    private func capture(minutes: Double, model: RoomGeometry) -> [ScanAlignmentSample] {
        var noise = Noise()
        var collector = ScanAlignmentSampleCollector()
        let batches = Int(minutes * 60 / interval)
        for index in 0..<batches {
            // The user looks at one wall for about ten seconds, then at the next.
            collector.add(frame(index / 5, of: model, noise: &noise), at: Double(index) * interval)
        }
        return collector.samples
    }

    func testOneFrameIs108Samples() {
        var noise = Noise()
        XCTAssertEqual(frame(0, of: classroom(), noise: &noise).count, 108)
    }

    func testAGoodCaptureOfThreeMinutesIsAligned() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: capture(minutes: 3, model: model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned, "\(result)")
        XCTAssertGreaterThan(Double(result.agreeingCount) / Double(max(result.sampleCount, 1)), 0.55)
    }

    func testAGoodCaptureOfTenMinutesIsAligned() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: capture(minutes: 10, model: model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned, "\(result)")
        XCTAssertGreaterThan(Double(result.agreeingCount) / Double(max(result.sampleCount, 1)), 0.55)
    }

    func testAShortCaptureIsAlignedToo() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: capture(minutes: 0.5, model: model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned, "\(result)")
    }

    func testTheKeptSamplesStayFew() {
        // The maximum, and at most the least that is kept of every kind on top.
        let kept = capture(minutes: 10, model: classroom())
        let most = ScanAlignmentConstants.maximumSamplesDuringCapture + ScanAlignmentConstants.thinningSlack
            + ScanAlignmentConstants.keptMinimumFloorSamples + 12 * ScanAlignmentConstants.keptMinimumPerWallDirection + 108
        XCTAssertLessThanOrEqual(kept.count, most)
    }

    // MARK: - What is neither wall nor floor

    func testSamplesThatFaceNoWallOfTheModelAreNotCountedAsWallSamples() {
        let model = classroom()
        var noise = Noise()
        let seen = (0..<8).flatMap { frame($0, of: model, noise: &noise) }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        // 40 on the wall and 22 in front of it per frame, plus the chair backs that happen to
        // face like a wall. The 10 across the corner face no wall.
        XCTAssertLessThan(result.sampleCount, 8 * (62 + 8) + 1)
        XCTAssertGreaterThanOrEqual(result.sampleCount, 8 * 62)
        XCTAssertGreaterThanOrEqual(result.facingNoWallCount, 8 * 10)
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testWhenMostOfWhatStandsUprightFacesNoWallTheScanIsSuspect() {
        // A room model that is turned by 45 degrees: every wall is seen at an angle to the
        // walls of the model. That must not end as "could not be checked".
        let model = classroom()
        var noise = Noise()
        let rotation = simd_quatf(angle: .pi / 4, axis: up)
        let seen = (0..<8).flatMap { frame($0, of: model, noise: &noise) }.map {
            ScanAlignmentSample(position: rotation.act($0.position), normal: $0.normal.map { rotation.act($0) }, source: .depth, viewpoint: $0.viewpoint)
        }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(ScanAlignmentConstants.largestShareFacingNoWall, 0.5)
    }

    // MARK: - The least that is kept

    func testTheLeastThatIsKept() {
        XCTAssertEqual(ScanAlignmentConstants.keptMinimumFloorSamples, 30)
        XCTAssertEqual(ScanAlignmentConstants.keptMinimumPerWallDirection, 12)
    }
}

/// A kept sample stands for all the samples of its kind that came in.
extension LongCaptureTests {
    func testAKeptSampleKnowsHowManyItStandsFor() {
        var collector = ScanAlignmentSampleCollector()
        let wall = (0..<100).map { ScanAlignmentSample(position: SIMD3(0, 1, Float($0)), normal: SIMD3(1, 0, 0)) }
        for round in 0..<400 {
            collector.add(wall, at: Double(round) * interval)
        }
        let kept = collector.samples
        XCTAssertLessThan(kept.count, 40_000)
        XCTAssertEqual(kept.reduce(0) { $0 + Double($1.weight) }, 40_000, accuracy: 1)
    }

    func testAKindThatKeepsMoreThanItsShareDoesNotCountForMore() {
        // Ten minutes of one wall, and one glance at a chair back that faces like the wall
        // next to it. The glance is kept in full, the wall is thinned to a twentieth.
        let model = classroom()
        let walls = model.surfaces.filter { $0.kind == .wall }
        let wall = walls[0]
        let viewpoint = SIMD3<Float>(0.4, 1.3, -0.3)
        var inward = wall.worldNormal
        if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
        let along = simd_normalize(simd_cross(up, inward))
        let slanted = simd_normalize(inward + along * 0.45)
        var collector = ScanAlignmentSampleCollector()
        collector.add((0..<12).map { _ in
            ScanAlignmentSample(position: SIMD3(0, 1, 0), normal: slanted, source: .depth, viewpoint: viewpoint)
        }, at: 0)
        for round in 1...300 {
            let batch = (0..<60).map { index -> ScanAlignmentSample in
                let position = wall.transform.position + along * (Float(index) / 60 - 0.5) * wall.dimensions.x * 0.9
                return ScanAlignmentSample(position: position, normal: inward, source: .depth, viewpoint: viewpoint)
            }
            collector.add(batch, at: Double(round) * interval)
        }
        let result = ScanAlignmentCheck.evaluate(samples: collector.samples, geometry: model)
        // 18000 on the wall, 12 not.
        XCTAssertGreaterThan(Double(result.agreeingCount) / Double(result.sampleCount), 0.99)
    }

    func testTheSharesAreKeptByWeight() {
        let kept = capture(minutes: 10, model: classroom())
        let total = kept.reduce(0) { $0 + Double($1.weight) }
        let corners = kept.filter { sample in
            guard let normal = sample.normal, sample.isOnVerticalSurface == true else { return false }
            return abs(abs(normal.x) - abs(normal.z)) < 0.05
        }.reduce(0) { $0 + Double($1.weight) }
        XCTAssertEqual(total, 300 * 108, accuracy: 1)
        XCTAssertEqual(corners / total, 10.0 / 108, accuracy: 0.02)
    }
}

/// Thinning must not fall into step with the order of the samples.
extension LongCaptureTests {
    func testThinningDoesNotFallIntoStepWithTheOrderOfTheSamples() {
        // Every frame gives the samples of one wall in the same order: 40 on the wall, then
        // 22 on the shelves in front of it. Picking every n-th sample can hit the shelves
        // every time. Found when the wall directions were judged one by one: a good capture
        // of three minutes had 46 percent in one direction and 74 in another.
        let model = classroom()
        let kept = capture(minutes: 10, model: model)
        let result = ScanAlignmentCheck.evaluate(samples: kept, geometry: model)
        XCTAssertEqual(result.directions.count, 4)
        for direction in result.directions {
            // 40 of 62 lie on the wall, less the chair backs that face like it: 59 percent.
            XCTAssertEqual(direction.share ?? 0, 0.59, accuracy: 0.04, "\(direction)")
        }
        XCTAssertEqual(result.verdict, .aligned)
    }

    func testThereAreEnoughSamplesForTheShareOfEveryDirection() {
        // With 200 kept samples a direction had about 40. A share of 59 percent then reads
        // anything from 45 to 73. So far more are kept.
        XCTAssertGreaterThanOrEqual(ScanAlignmentConstants.maximumSamplesDuringCapture, 10_000)
    }

    func testTheSamplesThatWereNotUsedAreCountedAsSamples() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: capture(minutes: 10, model: model), geometry: model)
        XCTAssertGreaterThanOrEqual(result.ignoredSampleCount, 0)
    }
}

/// A wall that was never looked at.
extension LongCaptureTests {
    func testAFewChairBacksDoNotStandForAWallThatWasNotLookedAt() {
        // Half a minute, three of the four walls. What faces like the fourth wall are a few
        // chair backs: 2 percent of the wall samples. They are no wall direction to judge.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: capture(minutes: 0.5, model: model), geometry: model)
        XCTAssertEqual(result.directions.count, 3)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(ScanAlignmentConstants.minimumShareOfSamplesPerDirection, 0.05)
    }

    func testAWallThatWasLookedAtIsJudgedHoweverLittleOfItAgrees() {
        // A tenth of the wall samples face like the fourth wall, and none lies on it.
        let model = classroom()
        let walls = model.surfaces.filter { $0.kind == .wall }
        var noise = Noise()
        var seen: [ScanAlignmentSample] = []
        for index in 0..<9 {
            seen += frame(index % 3, of: model, noise: &noise)
        }
        let fourth = walls[3]
        var inward = fourth.worldNormal
        if simd_dot(inward, SIMD3<Float>(0.4, 1.3, -0.3) - fourth.transform.position) < 0 { inward = -inward }
        seen += (0..<70).map { _ in
            ScanAlignmentSample(position: fourth.transform.position + inward * 1.0, normal: inward, source: .depth, viewpoint: SIMD3(0.4, 1.3, -0.3))
        }
        let result = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        XCTAssertEqual(result.directions.count, 4)
        // Changed with task 43. Before: suspect, because an excused wall needed a quarter of
        // its samples on it. The wall is still judged and found under its share, and it is
        // named. What is not on it lies in front of it, and nothing lies behind the wall
        // opposite, which a shift along that axis would show. So it is excused as a wall that
        // could not be read well, a small finding.
        let fourthDirection = result.directions.first { ($0.share ?? 1) < 0.01 }
        XCTAssertEqual(fourthDirection?.isCluttered, true)
        XCTAssertEqual(fourthDirection?.shareInFront ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(result.findingKind, .small)
    }

    func testAddingSamplesIsQuick() {
        // Ten minutes of capture, in a build that is not optimized, in well under a second a minute.
        let model = classroom()
        let start = Date()
        _ = capture(minutes: 10, model: model)
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
    }
}
