import XCTest
import simd
@testable import IndoorAirMapperCore

/// The samples of a capture are kept by what they show: the floor, and walls by the way they
/// face. When there are too many, samples go from what is seen most. What was seen briefly
/// stays: a look at the floor, a second side of the room.
final class ScanSampleCollectorTests: XCTestCase {
    private let interval = ScanAlignmentConstants.secondsBetweenSamplesDuringCapture
    private let up = SIMD3<Float>(0, 1, 0)

    private func wall(facingDegrees: Float, count: Int, tag: Float = 0) -> [ScanAlignmentSample] {
        let normal = SIMD3<Float>(cos(facingDegrees * .pi / 180), 0, sin(facingDegrees * .pi / 180))
        return (0..<count).map { ScanAlignmentSample(position: SIMD3(tag, 1.2, Float($0) * 0.1), normal: normal) }
    }

    private func floor(count: Int) -> [ScanAlignmentSample] {
        (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.1, -1.3, 0), normal: up) }
    }

    func testABriefLookAtTheFloorIsKeptThroughALongCapture() {
        var collector = ScanAlignmentSampleCollector()
        collector.add(floor(count: 30), at: 0)
        // Five minutes of one wall.
        for round in 1...150 {
            collector.add(wall(facingDegrees: 0, count: 108), at: Double(round) * interval)
        }
        let coverage = ScanCoverage.of(collector.samples)
        XCTAssertGreaterThanOrEqual(coverage.floorSampleCount, 28, "the floor was seen once and must not thin away")
        XCTAssertLessThanOrEqual(collector.samples.count, ScanAlignmentConstants.maximumSamplesDuringCapture + ScanAlignmentConstants.thinningSlack + 108)
    }

    func testABriefLookAtASecondSideIsKept() {
        var collector = ScanAlignmentSampleCollector()
        collector.add(wall(facingDegrees: 90, count: 12), at: 0)
        for round in 1...150 {
            collector.add(wall(facingDegrees: 0, count: 108), at: Double(round) * interval)
        }
        XCTAssertEqual(collector.samples.filter { abs(($0.normal ?? .zero).z) > 0.9 }.count, 12)
        XCTAssertEqual(ScanCoverage.of(collector.samples).wallDirectionCount, 2)
    }

    func testWallsThatFaceOppositeWaysAreKeptApart() {
        // Normals count with their sign, so the wall opposite is a bucket of its own.
        var collector = ScanAlignmentSampleCollector()
        collector.add(wall(facingDegrees: 180, count: 10), at: 0)
        for round in 1...100 {
            collector.add(wall(facingDegrees: 0, count: 108), at: Double(round) * interval)
        }
        XCTAssertEqual(collector.samples.filter { ($0.normal ?? .zero).x < -0.9 }.count, 10)
    }

    func testAllKindsAreThinnedAlike() {
        // 60, 40, and 8 of 108 in every batch. The kept samples have the same shares.
        var collector = ScanAlignmentSampleCollector()
        for round in 0..<300 {
            collector.add(wall(facingDegrees: 0, count: 60) + wall(facingDegrees: 90, count: 40) + floor(count: 8), at: Double(round) * interval)
        }
        let all = Double(collector.samples.count)
        XCTAssertLessThan(collector.samples.count, 300 * 108)
        let first = Double(collector.samples.filter { ($0.normal ?? .zero).x > 0.9 }.count)
        let second = Double(collector.samples.filter { ($0.normal ?? .zero).z > 0.9 }.count)
        let onFloor = Double(collector.samples.filter { ($0.normal ?? .zero).y > 0.9 }.count)
        XCTAssertEqual(first / all, 60.0 / 108, accuracy: 0.02)
        XCTAssertEqual(second / all, 40.0 / 108, accuracy: 0.02)
        XCTAssertEqual(onFloor / all, 8.0 / 108, accuracy: 0.01)
    }

    func testAKindThatWasSeenLittleKeepsItsMinimum() {
        var collector = ScanAlignmentSampleCollector()
        collector.add(floor(count: 40), at: 0)
        for round in 1...300 {
            collector.add(wall(facingDegrees: 0, count: 108), at: Double(round) * interval)
        }
        let onFloor = collector.samples.filter { ($0.normal ?? .zero).y > 0.9 }.count
        XCTAssertGreaterThanOrEqual(onFloor, ScanAlignmentConstants.keptMinimumFloorSamples)
        XCTAssertLessThanOrEqual(onFloor, 40)
    }

    func testTheSamplesOfABucketStaySpreadOverTheCapture() {
        // Every round has its own tag. After thinning, early and late rounds are both there.
        var collector = ScanAlignmentSampleCollector()
        for round in 0..<500 {
            collector.add(wall(facingDegrees: 0, count: 50, tag: Float(round)), at: Double(round) * interval)
        }
        XCTAssertLessThan(collector.samples.count, 500 * 50)
        let tags = Set(collector.samples.map(\.position.x))
        XCTAssertTrue(tags.contains { $0 < 10 })
        XCTAssertTrue(tags.contains { $0 > 490 })
        // Every tenth of the capture is there with about a tenth of the kept samples.
        for tenth in 0..<10 {
            let inIt = collector.samples.filter { Int($0.position.x) / 50 == tenth }.count
            XCTAssertEqual(Double(inIt) / Double(collector.samples.count), 0.1, accuracy: 0.02, "tenth \(tenth)")
        }
    }

    func testTheIntervalNeverGrows() {
        var collector = ScanAlignmentSampleCollector()
        var time = 0.0
        var batches = 0
        while time < 600 {
            if collector.isDue(at: time) {
                collector.add(wall(facingDegrees: 0, count: 108), at: time)
                batches += 1
            }
            time += 0.25
        }
        XCTAssertEqual(batches, Int(600 / interval))
        XCTAssertEqual(ScanAlignmentConstants.longestSecondsBetweenSamples, 2)
    }

    func testTheBuckets() {
        XCTAssertEqual(ScanSampleBucket.of(floor(count: 1)[0]), .floor)
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: 0, count: 1)[0]), .wall(step: 0))
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: 14, count: 1)[0]), .wall(step: 0))
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: 16, count: 1)[0]), .wall(step: 1))
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: 90, count: 1)[0]), .wall(step: 3))
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: 180, count: 1)[0]), .wall(step: 6))
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: -90, count: 1)[0]), .wall(step: 9))
        XCTAssertEqual(ScanSampleBucket.of(wall(facingDegrees: 359, count: 1)[0]), .wall(step: 0))
        XCTAssertEqual(ScanSampleBucket.of(ScanAlignmentSample(position: .zero, normal: SIMD3(0, -1, 0))), .other)
        XCTAssertEqual(ScanSampleBucket.of(ScanAlignmentSample(position: .zero, normal: nil)), .other)
    }
}
