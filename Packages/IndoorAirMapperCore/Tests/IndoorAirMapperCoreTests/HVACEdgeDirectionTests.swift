import XCTest
import Foundation
import simd
@testable import IndoorAirMapperCore

/// The detector measures the four corners of a vent, so it knows which way the vent is turned in
/// its plane. That must reach the saved annotation. Without it every ceiling vent found by the
/// camera is drawn square to the world axes, whatever the ceiling grid really looks like.
final class HVACEdgeDirectionTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private let down = SIMD3<Float>(0, -1, 0)

    /// A unit vector in the ceiling plane, turned by `degrees` from world +X toward world +Z.
    private func ceilingDirection(degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        return SIMD3<Float>(cos(angle), 0, sin(angle))
    }

    /// Corners topLeft, topRight, bottomRight, bottomLeft of a rectangle on a plane.
    private func corners(center: SIMD3<Float>, widthDirection: SIMD3<Float>, heightDirection: SIMD3<Float>, width: Float, height: Float) -> [SIMD3<Float>] {
        let halfWidth = widthDirection * width / 2
        let halfHeight = heightDirection * height / 2
        return [center - halfWidth + halfHeight, center + halfWidth + halfHeight, center + halfWidth - halfHeight, center - halfWidth - halfHeight]
    }

    private func observation(
        center: SIMD3<Float> = SIMD3(1, 3, 1),
        normal: SIMD3<Float> = SIMD3(0, -1, 0),
        width: Float = 0.6,
        height: Float = 0.6,
        widthDirection: SIMD3<Float>?,
        timestamp: TimeInterval = 0
    ) -> HVACWorldObservation {
        HVACWorldObservation(
            center: center, normal: normal, widthMeters: width, heightMeters: height,
            planeFitErrorMeters: 0.005, visionConfidence: 0.9, grilleScore: nil, timestamp: timestamp,
            widthDirection: widthDirection
        )
    }

    private func candidate(widthDirection: SIMD3<Float>?, normal: SIMD3<Float> = SIMD3(0, -1, 0), width: Float = 0.61, height: Float = 0.31) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 1, y: 2.98, z: 1), normal: CodableVector3(normal),
            widthMeters: width, heightMeters: height, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable,
            widthDirection: widthDirection.map(CodableVector3.init)
        )
    }

    private func axes(of transform: SpatialTransform) -> (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) {
        let columns = transform.simdMatrix.columns
        return (
            SIMD3(columns.0.x, columns.0.y, columns.0.z),
            SIMD3(columns.1.x, columns.1.y, columns.1.z),
            SIMD3(columns.2.x, columns.2.y, columns.2.z)
        )
    }

    private func assertParallel(_ a: SIMD3<Float>, _ b: SIMD3<Float>, accuracy: Float = 1e-3, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(abs(simd_dot(simd_normalize(a), simd_normalize(b))), 1, accuracy: accuracy, message, file: file, line: line)
    }

    // MARK: Estimator

    func testEstimatorReportsTheDirectionOfTheWidthEdge() throws {
        let width = ceilingDirection(degrees: 30)
        let height = simd_cross(down, width)
        let result = try XCTUnwrap(WorldRectangleEstimator.estimate(
            corners: corners(center: SIMD3(1, 3, 1), widthDirection: width, heightDirection: height, width: 0.6, height: 0.3),
            cameraPosition: SIMD3(1, 1.5, 1), visionConfidence: 0.9, grilleScore: nil, timestamp: 0
        ))

        let direction = try XCTUnwrap(result.widthDirection)
        XCTAssertEqual(simd_distance(direction, width), 0, accuracy: 1e-4)
        XCTAssertEqual(result.widthMeters, 0.6, accuracy: 1e-4)
    }

    func testEstimatorDirectionIsAUnitVectorInThePlaneEvenForNoisyCorners() throws {
        let width = ceilingDirection(degrees: 70)
        var noisy = corners(center: SIMD3(1, 3, 1), widthDirection: width, heightDirection: simd_cross(down, width), width: 0.6, height: 0.6)
        noisy[0].y += 0.02
        noisy[2].y -= 0.015
        let result = try XCTUnwrap(WorldRectangleEstimator.estimate(corners: noisy, cameraPosition: SIMD3(1, 1.5, 1), visionConfidence: 0.9, grilleScore: nil, timestamp: 0))

        let direction = try XCTUnwrap(result.widthDirection)
        XCTAssertEqual(simd_length(direction), 1, accuracy: 1e-4)
        XCTAssertEqual(simd_dot(direction, result.normal), 0, accuracy: 1e-4)
        assertParallel(direction, width, accuracy: 0.01)
    }

    // MARK: Tracker

    func testCandidateCarriesTheMeanDirection() throws {
        var tracker = HVACCandidateTracker()
        for (index, degrees) in [28, 30, 32, 29, 31].enumerated() {
            tracker.ingest(observation(widthDirection: ceilingDirection(degrees: Float(degrees)), timestamp: Double(index)))
        }

        let direction = try XCTUnwrap(tracker.candidates.first?.widthDirection?.simd)
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(simd_length(direction), 1, accuracy: 1e-4)
        assertParallel(direction, ceilingDirection(degrees: 30))
    }

    func testOppositeDirectionsOfTheSameEdgeDoNotCancel() throws {
        // Seen from the other side of the room, the image's left and right are exchanged.
        var tracker = HVACCandidateTracker()
        for index in 0..<6 {
            let direction = ceilingDirection(degrees: 30) * (index.isMultiple(of: 2) ? 1 : -1)
            tracker.ingest(observation(widthDirection: direction, timestamp: Double(index)))
        }

        let direction = try XCTUnwrap(tracker.candidates.first?.widthDirection?.simd)
        assertParallel(direction, ceilingDirection(degrees: 30))
    }

    func testQuarterTurnOfTheImageKeepsTheDirectionAndTheSides() throws {
        // Seen from the side, what the image calls the width is the vent's other edge. The sizes
        // come exchanged too, and both must be put back before they are averaged.
        var tracker = HVACCandidateTracker()
        let long = ceilingDirection(degrees: 30)
        let short = simd_cross(down, long)
        for index in 0..<8 {
            if index.isMultiple(of: 2) {
                tracker.ingest(observation(width: 0.6, height: 0.4, widthDirection: long, timestamp: Double(index)))
            } else {
                tracker.ingest(observation(width: 0.4, height: 0.6, widthDirection: short, timestamp: Double(index)))
            }
        }

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        assertParallel(try XCTUnwrap(candidate.widthDirection?.simd), long)
        XCTAssertEqual(candidate.widthMeters, 0.6, accuracy: 1e-3)
        XCTAssertEqual(candidate.heightMeters, 0.4, accuracy: 1e-3)
    }

    // MARK: Tracker, the same vent seen a quarter turn apart

    /// Feeds the two views of one vent in turn: as the image sees it from one side, and from a side a quarter turn away.
    private func trackQuarterTurnedViews(long: Float, short: Float, degrees: Float, withDirections: Bool, count: Int = 8) -> HVACCandidateTracker {
        var tracker = HVACCandidateTracker()
        let alongLong = ceilingDirection(degrees: degrees)
        let alongShort = simd_cross(down, alongLong)
        for index in 0..<count {
            if index.isMultiple(of: 2) {
                tracker.ingest(observation(width: long, height: short, widthDirection: withDirections ? alongLong : nil, timestamp: Double(index)))
            } else {
                tracker.ingest(observation(width: short, height: long, widthDirection: withDirections ? alongShort : nil, timestamp: Double(index)))
            }
        }
        return tracker
    }

    func testTwoToOneVentSeenAQuarterTurnApartStaysOneCandidate() throws {
        // A 24 x 12 inch return. Its sides are at the size limit for merging, so compared as the
        // image names them, every second view would start a new candidate at the same spot.
        let tracker = trackQuarterTurnedViews(long: 0.6, short: 0.3, degrees: 30, withDirections: true)

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(candidate.observationCount, 8)
        XCTAssertEqual(candidate.widthMeters, 0.6, accuracy: 1e-3)
        XCTAssertEqual(candidate.heightMeters, 0.3, accuracy: 1e-3)
        assertParallel(try XCTUnwrap(candidate.widthDirection?.simd), ceilingDirection(degrees: 30))
    }

    func testLongVentSeenAQuarterTurnApartStaysOneCandidate() throws {
        // 3 to 1 is beyond the size limit as the image names the sides. The direction says it is the same vent.
        let tracker = trackQuarterTurnedViews(long: 0.9, short: 0.3, degrees: 120, withDirections: true)

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(candidate.widthMeters, 0.9, accuracy: 1e-3)
        XCTAssertEqual(candidate.heightMeters, 0.3, accuracy: 1e-3)
    }

    func testVentOfAnotherSizeAtTheSameSpotIsStillADifferentCandidate() {
        var tracker = HVACCandidateTracker()
        let direction = ceilingDirection(degrees: 30)
        for index in 0..<4 {
            tracker.ingest(observation(width: 0.3, height: 0.3, widthDirection: direction, timestamp: Double(index)))
        }
        tracker.ingest(observation(width: 1.2, height: 1.2, widthDirection: direction, timestamp: 5))
        tracker.ingest(observation(width: 1.2, height: 1.2, widthDirection: simd_cross(down, direction), timestamp: 6))

        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testWithoutDirectionsTheSidesAreComparedAndAveragedAsTheyCome() throws {
        // Observations without a direction say nothing about how they are turned, so nothing is exchanged.
        let blended = trackQuarterTurnedViews(long: 0.6, short: 0.4, degrees: 30, withDirections: false)
        XCTAssertEqual(blended.candidates.count, 1)
        let candidate = try XCTUnwrap(blended.candidates.first)
        XCTAssertEqual(candidate.widthMeters, 0.5, accuracy: 1e-3)
        XCTAssertEqual(candidate.heightMeters, 0.5, accuracy: 1e-3)
        XCTAssertNil(candidate.widthDirection)

        let split = trackQuarterTurnedViews(long: 0.9, short: 0.3, degrees: 30, withDirections: false)
        XCTAssertEqual(split.candidates.count, 2)
    }

    func testSquareVentWhoseDirectionJumpsByAQuarterTurnKeepsOneEdge() throws {
        let tracker = trackQuarterTurnedViews(long: 0.61, short: 0.61, degrees: 20, withDirections: true)

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        assertParallel(try XCTUnwrap(candidate.widthDirection?.simd), ceilingDirection(degrees: 20))
        XCTAssertEqual(candidate.widthMeters, 0.61, accuracy: 1e-3)
        XCTAssertEqual(candidate.heightMeters, 0.61, accuracy: 1e-3)
    }

    func testDirectionsJustEitherSideOfAQuarterTurnAverageToTheEdgeBetweenThem() throws {
        // 1 and 89 degrees are 2 degrees apart as edges of a rectangle, not 88. Their mean is the
        // edge at 0 degrees, not the diagonal at 45.
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(widthDirection: ceilingDirection(degrees: 1), timestamp: 0))
        tracker.ingest(observation(widthDirection: ceilingDirection(degrees: 89), timestamp: 1))

        let direction = try XCTUnwrap(tracker.candidates.first?.widthDirection?.simd)
        XCTAssertEqual(tracker.candidates.count, 1)
        assertParallel(direction, ceilingDirection(degrees: 0))
    }

    func testDirectionsEitherSideOfTheDiagonalAverageToTheDiagonal() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(widthDirection: ceilingDirection(degrees: 44), timestamp: 0))
        tracker.ingest(observation(widthDirection: ceilingDirection(degrees: 46), timestamp: 1))

        let direction = try XCTUnwrap(tracker.candidates.first?.widthDirection?.simd)
        assertParallel(direction, ceilingDirection(degrees: 45))
    }

    func testCandidateHasNoDirectionWhenNoObservationHadOne() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<4 {
            tracker.ingest(observation(widthDirection: nil, timestamp: Double(index)))
        }
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertNil(candidate.widthDirection)
        XCTAssertEqual(candidate.observationCount, 4)
    }

    func testUnusableDirectionIsLeftOutButTheObservationCounts() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(widthDirection: ceilingDirection(degrees: 30), timestamp: 0))
        tracker.ingest(observation(widthDirection: SIMD3(Float.nan, 0, 0), timestamp: 1))
        tracker.ingest(observation(widthDirection: SIMD3(0, 0, 0), timestamp: 2))
        // Along the normal: it has no direction in the plane.
        tracker.ingest(observation(widthDirection: SIMD3(0, 1, 0), timestamp: 3))

        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(candidate.observationCount, 4)
        XCTAssertEqual(candidate.widthMeters, 0.6, accuracy: 1e-4)
        assertParallel(try XCTUnwrap(candidate.widthDirection?.simd), ceilingDirection(degrees: 30))
    }

    func testDirectionLiesInThePlaneOfTheMeanNormal() throws {
        var tracker = HVACCandidateTracker()
        let tilted = simd_normalize(SIMD3<Float>(0.05, -1, 0))
        for index in 0..<4 {
            tracker.ingest(observation(normal: index.isMultiple(of: 2) ? down : tilted, widthDirection: ceilingDirection(degrees: 10), timestamp: Double(index)))
        }
        let candidate = try XCTUnwrap(tracker.candidates.first)
        let direction = try XCTUnwrap(candidate.widthDirection?.simd)
        XCTAssertEqual(simd_dot(direction, candidate.normal.simd), 0, accuracy: 1e-4)
        XCTAssertEqual(simd_length(direction), 1, accuracy: 1e-4)
    }

    // MARK: Files

    func testCandidateFromAnOlderFileDecodesWithoutADirection() throws {
        let json = """
        {"id":"B3D13A10-0000-4000-8000-000000000050","center":{"x":1,"y":3,"z":1},"normal":{"x":0,"y":-1,"z":0},
        "widthMeters":0.61,"heightMeters":0.31,"observationCount":4,"positionSpreadMeters":0.01,
        "meanPlaneFitErrorMeters":0.005,"meanGrilleScore":0.8,"firstSeen":0,"lastSeen":2,"status":"stable"}
        """
        let decoded = try JSONCoding.decoder().decode(HVACCandidate.self, from: Data(json.utf8))
        XCTAssertNil(decoded.widthDirection)
        XCTAssertEqual(decoded.widthMeters, 0.61)
    }

    func testDirectionSurvivesSavingAndLoading() throws {
        let original = candidate(widthDirection: ceilingDirection(degrees: 30))
        let data = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: UUID(), candidates: [original]))
        let decoded = try HVACCandidatesDocument.decode(from: data)
        XCTAssertEqual(decoded.candidates, [original])
    }

    func testCandidateWithoutADirectionWritesNoKeyForIt() throws {
        let data = try JSONCoding.encoder().encode(candidate(widthDirection: nil))
        XCTAssertFalse(try XCTUnwrap(String(data: data, encoding: .utf8)).contains("widthDirection"))
    }

    // MARK: Pose

    func testPoseHasItsLocalXAlongTheMeasuredDirection() throws {
        let direction = ceilingDirection(degrees: 30)
        let pose = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: direction)

        let (x, y, z) = axes(of: pose)
        assertParallel(x, direction)
        XCTAssertEqual(simd_distance(z, down), 0, accuracy: 1e-5)
        XCTAssertEqual(simd_dot(simd_cross(x, y), z), 1, accuracy: 1e-4, "right handed, no mirror")
        XCTAssertEqual(pose.position, SIMD3(1, 3, 1))
    }

    func testPoseWithoutADirectionIsTheConventionalOne() throws {
        let conventional = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down)
        XCTAssertEqual(try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: nil), conventional)
    }

    func testUnusableDirectionFallsBackToTheConventionalPose() throws {
        let conventional = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down)
        for unusable in [SIMD3<Float>(0, 0, 0), SIMD3(Float.nan, 0, 0), SIMD3(.infinity, 0, 0), SIMD3(0, -2, 0)] {
            XCTAssertEqual(try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: unusable), conventional, "\(unusable)")
        }
    }

    func testDirectionThatLeansAlmostFullyIntoTheNormalGivesTheConventionalPose() throws {
        // What is left of such a direction in the plane is mostly noise. A pose turned by noise
        // would look measured and mean nothing.
        let conventional = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down)
        let share = HVACDetectionConstants.minimumInPlaneDirectionShare
        func leaning(inPlaneShare: Float) -> SIMD3<Float> {
            ceilingDirection(degrees: 30) * inPlaneShare + down * (1 - inPlaneShare * inPlaneShare).squareRoot()
        }

        let below = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: leaning(inPlaneShare: share * 0.9))
        XCTAssertEqual(below, conventional)

        let above = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: leaning(inPlaneShare: share * 1.1))
        assertParallel(axes(of: above).x, ceilingDirection(degrees: 30))
        XCTAssertEqual(share, 0.1)
    }

    func testDirectionOutOfThePlaneIsProjectedOntoIt() throws {
        let leaning = simd_normalize(ceilingDirection(degrees: 30) + SIMD3(0, 0.3, 0))
        let pose = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: leaning)
        let (x, _, z) = axes(of: pose)
        assertParallel(x, ceilingDirection(degrees: 30))
        XCTAssertEqual(simd_dot(x, z), 0, accuracy: 1e-5)
    }

    func testBothSignsOfTheDirectionGiveTheSamePose() throws {
        // An edge has no front and back. The pose must not turn by half a turn with the side it was seen from.
        let direction = ceilingDirection(degrees: 30)
        let one = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: direction)
        let other = try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: down, widthDirection: -direction)
        let (x1, y1, _) = axes(of: one)
        let (x2, y2, _) = axes(of: other)
        XCTAssertEqual(simd_distance(x1, x2), 0, accuracy: 1e-5)
        XCTAssertEqual(simd_distance(y1, y2), 0, accuracy: 1e-5)
    }

    func testWallVentWithALevelEdgeKeepsItsHeightUpright() throws {
        let wallNormal = SIMD3<Float>(-1, 0, 0)
        let conventional = try SpatialTransform.planeAligned(center: SIMD3(4, 2.4, 0), normal: wallNormal)
        for level in [SIMD3<Float>(0, 0, 1), SIMD3(0, 0, -1)] {
            let pose = try SpatialTransform.planeAligned(center: SIMD3(4, 2.4, 0), normal: wallNormal, widthDirection: level)
            let (x, y, _) = axes(of: pose)
            let (conventionalX, conventionalY, _) = axes(of: conventional)
            XCTAssertEqual(simd_distance(x, conventionalX), 0, accuracy: 1e-5)
            XCTAssertEqual(simd_distance(y, conventionalY), 0, accuracy: 1e-5)
            XCTAssertEqual(y.y, 1, accuracy: 1e-5)
        }
    }

    func testInvalidCenterOrNormalStillThrows() {
        XCTAssertThrowsError(try SpatialTransform.planeAligned(center: SIMD3(Float.nan, 0, 0), normal: down, widthDirection: ceilingDirection(degrees: 30)))
        XCTAssertThrowsError(try SpatialTransform.planeAligned(center: SIMD3(1, 3, 1), normal: SIMD3(0, 0, 0), widthDirection: ceilingDirection(degrees: 30)))
    }

    // MARK: Confirming

    func testConfirmedVentIsTurnedLikeTheMeasuredEdge() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let direction = ceilingDirection(degrees: 30)

        let hvac = try await editor.confirmCandidate(
            candidate(widthDirection: direction),
            score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling),
            type: .supply, now: Support.date
        )

        assertParallel(axes(of: hvac.transform).x, direction)
        XCTAssertEqual(try XCTUnwrap(hvac.widthMeters), 0.61, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(hvac.heightMeters), 0.31, accuracy: 1e-6)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.hvac.map(\.transform), [hvac.transform])
    }

    func testConfirmedVentWithoutADirectionIsPosedAsBefore() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)

        let hvac = try await editor.confirmCandidate(
            candidate(widthDirection: nil),
            score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling),
            type: .supply, now: Support.date
        )

        XCTAssertEqual(hvac.transform, try SpatialTransform.planeAligned(center: SIMD3(1, 2.98, 1), normal: down))
    }
}
