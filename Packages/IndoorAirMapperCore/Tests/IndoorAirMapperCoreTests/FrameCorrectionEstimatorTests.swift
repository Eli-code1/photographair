import XCTest
import simd
@testable import IndoorAirMapperCore

/// Putting the frame back. When the position check fails, the live samples often still show
/// the room clearly, only in the wrong place. Then the turn and the shift that bring them onto
/// the saved room model can be worked out.
///
/// From the field: the camera pose jumped by 0.23 m between two frames. The floor still matched
/// to 6 mm, of the wall samples 0 or 1 of hundreds did. Three checks failed, and nothing more
/// could be placed in that room.
final class FrameCorrectionEstimatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    // MARK: - Rooms and samples

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        // Furniture is left out here. It has tests of its own below.
        geometry.objects = []
        return geometry
    }

    private func wall(at center: SIMD3<Float>, facingDegrees: Float, width: Float, height: Float = 3) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: facingDegrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(center, 1)
        return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    private func floor(width: Float, length: Float) throws -> RoomSurface {
        let matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: length, z: 0))
    }

    /// A room of `side` by `side` meters around the origin.
    private func squareRoom(side: Float = 4) throws -> RoomGeometry {
        let half = side / 2
        return RoomGeometry(source: .roomPlan, surfaces: [
            try wall(at: SIMD3(0, 1.5, -half), facingDegrees: 0, width: side),
            try wall(at: SIMD3(0, 1.5, half), facingDegrees: 180, width: side),
            try wall(at: SIMD3(half, 1.5, 0), facingDegrees: -90, width: side),
            try wall(at: SIMD3(-half, 1.5, 0), facingDegrees: 90, width: side),
            try floor(width: side, length: side),
        ], capturedAt: now)
    }

    /// A generator that gives the same numbers in every run.
    private struct Noise {
        var state: UInt64 = 0x9E3779B97F4A7C15
        mutating func next() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24) * 2 - 1
        }
    }

    /// Points on the walls and the floor of the model, as the depth sensor of a camera in the
    /// middle of the room would give them: normals point into the room.
    private func samplesOnModel(_ geometry: RoomGeometry, walls: [RoomSurface]? = nil, perWall: Int = 40, floorCount: Int = 40, noiseMeters: Float = 0) -> [ScanAlignmentSample] {
        var noise = Noise()
        var samples: [ScanAlignmentSample] = []
        let floorY = geometry.floorY ?? 0
        let viewpoint = SIMD3<Float>(0.3, floorY + 1.3, -0.2)
        for surface in walls ?? geometry.surfaces.filter({ $0.kind == .wall }) {
            let matrix = surface.transform.simdMatrix
            for index in 0..<perWall {
                let along = (Float(index % 10) + 0.5) / 10 - 0.5
                let upward = (Float(index / 10) + 0.5) / Float(max(perWall / 10, 1)) - 0.5
                let local = SIMD4<Float>(along * surface.dimensions.x * 0.9, upward * surface.dimensions.y * 0.6, 0, 1)
                let world = matrix * local
                var position = SIMD3<Float>(world.x, world.y, world.z)
                var normal = surface.worldNormal
                if simd_dot(normal, viewpoint - position) < 0 { normal = -normal }
                position += normal * noise.next() * noiseMeters
                samples.append(ScanAlignmentSample(position: position, normal: normal, source: .depth, viewpoint: viewpoint))
            }
        }
        for index in 0..<floorCount {
            let angle = Float(index) / Float(max(floorCount, 1)) * 2 * .pi
            let position = SIMD3<Float>(cos(angle) * 1.2, floorY + noise.next() * noiseMeters, sin(angle) * 1.2)
            samples.append(ScanAlignmentSample(position: position, normal: up, source: .depth, viewpoint: viewpoint))
        }
        return samples
    }

    /// What the camera reports when ARKit's frame is off: `offset` is where the frame went.
    /// The correction that puts it back is the opposite.
    private func seenInAFrame(turnedDegrees: Float = 0, about pivot: SIMD3<Float> = .zero, shiftedBy shift: SIMD3<Float> = .zero, _ samples: [ScanAlignmentSample]) -> [ScanAlignmentSample] {
        let rotation = simd_quatf(angle: turnedDegrees * .pi / 180, axis: up)
        func moved(_ point: SIMD3<Float>) -> SIMD3<Float> { rotation.act(point - pivot) + pivot + shift }
        return samples.map {
            ScanAlignmentSample(position: moved($0.position), normal: $0.normal.map { rotation.act($0) }, source: $0.source, viewpoint: $0.viewpoint.map(moved))
        }
    }

    private func correction(_ estimate: FrameCorrectionEstimate, file: StaticString = #filePath, line: UInt = #line) throws -> FrameCorrection {
        guard case .correction(let found) = estimate else {
            XCTFail("expected a correction, got \(estimate)", file: file, line: line)
            throw XCTSkip("no correction")
        }
        return found
    }

    /// The largest distance between where the correction puts the samples and where they belong.
    private func largestError(of correction: FrameCorrection, live: [ScanAlignmentSample], truth: [ScanAlignmentSample]) -> Float {
        zip(live, truth).map { pair in
            let put = correction.transform * SIMD4<Float>(pair.0.position, 1)
            return simd_distance(SIMD3(put.x, put.y, put.z), pair.1.position)
        }.max() ?? .infinity
    }

    // MARK: - Shifts and turns

    func testTheShiftFromTheFieldIsFound() throws {
        let model = classroom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(shiftedBy: SIMD3(0.23, 0, 0), truth)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.shift.x, -0.23, accuracy: 0.02)
        XCTAssertEqual(found.shift.z, 0, accuracy: 0.02)
        XCTAssertEqual(found.yawDegrees, 0, accuracy: 0.3)
        XCTAssertEqual(found.movedMeters, 0.23, accuracy: 0.02)
        XCTAssertLessThan(largestError(of: found, live: live, truth: truth), 0.02)
        XCTAssertGreaterThanOrEqual(found.matchedWallSamples, FrameCorrectionConstants.minimumMatchedWallSamples)
    }

    func testAShiftInBothDirectionsAndInHeightIsFound() throws {
        let model = classroom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(shiftedBy: SIMD3(0.4, -0.15, -0.3), truth)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.shift.x, -0.4, accuracy: 0.02)
        XCTAssertEqual(found.shift.y, 0.15, accuracy: 0.02)
        XCTAssertEqual(found.shift.z, 0.3, accuracy: 0.02)
        XCTAssertLessThan(largestError(of: found, live: live, truth: truth), 0.03)
    }

    // MARK: - The height comes from the floor itself

    /// Level samples at `height` above the floor of the model, like a table top.
    private func top(at height: Float, count: Int, _ geometry: RoomGeometry) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let position = SIMD3<Float>(0.4 + Float(index % 8) * 0.1, (geometry.floorY ?? 0) + height, 0.3 + Float(index / 8) * 0.1)
            return ScanAlignmentSample(position: position, normal: up, source: .depth, viewpoint: SIMD3(0.3, 1.3, -0.2))
        }
    }

    func testACoffeeTableWithTheFloorHardlySeenGivesNoShift() {
        // The frame is right. The user looks at the walls over a coffee table of 0.45 m, the
        // floor in front is hidden by the table and the sofa. Two samples reach the floor.
        let model = classroom()
        let seen = samplesOnModel(model, floorCount: 2) + top(at: 0.45, count: 60, model)

        let estimate = FrameCorrectionEstimator.estimate(samples: seen, geometry: model)

        XCTAssertEqual(estimate, .cannotTell(.floorNotSeen))
    }

    func testACoffeeTableWithoutAnyFloorGivesNoShift() {
        let model = classroom()
        let seen = samplesOnModel(model, floorCount: 0) + top(at: 0.45, count: 60, model)
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: seen, geometry: model), .cannotTell(.floorNotSeen))
    }

    func testTheTableDoesNotCountWhileTheFloorIsSeenUnderIt() throws {
        // Enough of the floor is seen. The table top lies above a lower group, so it is furniture.
        let model = classroom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(shiftedBy: SIMD3(0.2, 0.1, 0), truth + top(at: 0.45, count: 200, model))

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.shift.y, -0.1, accuracy: 0.02)
        XCTAssertEqual(found.shift.x, -0.2, accuracy: 0.02)
    }

    func testFewerThanTwentyFloorSamplesGiveNoCorrection() {
        let model = classroom()
        let live = seenInAFrame(shiftedBy: SIMD3(0.2, 0, 0), samplesOnModel(model, floorCount: 19))
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.floorNotSeen))
        XCTAssertEqual(FrameCorrectionConstants.minimumFloorSamples, 20)
    }

    func testAHeightShiftOverTwentyCentimetersIsNotMade() {
        // ARKit keeps gravity and the height well. A floor that seems to lie a table's height
        // off is far more likely a table than a frame that sank.
        let model = classroom()
        for height: Float in [0.21, -0.3, 0.46] {
            let live = seenInAFrame(shiftedBy: SIMD3(0.1, height, 0), samplesOnModel(model))
            XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.floorNotSeen), "\(height)")
        }
        XCTAssertEqual(FrameCorrectionConstants.largestHeightShiftMeters, 0.2)
    }

    func testTheTextForAFloorThatWasNotSeen() {
        XCTAssertEqual(
            WorldFrameTexts.verifyingMessage(asking: .forTheFloor),
            "Point the iPad at the floor"
        )
        XCTAssertEqual(WorldFrameTexts.verifyingMessage(asking: nil), WorldFrameTexts.verifyingMessage)
        XCTAssertEqual(FrameCorrectionEstimate.cannotTell(.floorNotSeen).request, .forTheFloor)
        XCTAssertNil(FrameCorrectionEstimate.cannotTell(.tooFarOff).request)
    }

    func testATurnOf5DegreesAboutAPoint3MetersAwayIsFound() throws {
        let model = classroom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(turnedDegrees: 5, about: SIMD3(3, 0, 0), truth)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.yawDegrees, -5, accuracy: 0.3)
        XCTAssertLessThan(largestError(of: found, live: live, truth: truth), 0.03)
    }

    func testATurnAndAShiftTogether() throws {
        let model = classroom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(turnedDegrees: -8, about: SIMD3(0.3, 0, -0.2), shiftedBy: SIMD3(-0.2, 0, 0.25), truth)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.yawDegrees, 8, accuracy: 0.3)
        XCTAssertLessThan(largestError(of: found, live: live, truth: truth), 0.03)
    }

    func testNoiseOfTwoCentimeters() throws {
        let model = classroom()
        let truth = samplesOnModel(model)
        let noisy = samplesOnModel(model, noiseMeters: 0.02)
        let live = seenInAFrame(shiftedBy: SIMD3(0.23, 0, 0.1), noisy)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.shift.x, -0.23, accuracy: 0.02)
        XCTAssertEqual(found.shift.z, -0.1, accuracy: 0.02)
        XCTAssertEqual(found.yawDegrees, 0, accuracy: 0.5)
        XCTAssertLessThan(largestError(of: found, live: seenInAFrame(shiftedBy: SIMD3(0.23, 0, 0.1), truth), truth: truth), 0.04)
    }

    func testAFrameThatIsInPlaceNeedsNoCorrection() {
        let model = classroom()
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: samplesOnModel(model), geometry: model), .notNeeded)
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: samplesOnModel(model, noiseMeters: 0.005), geometry: model), .notNeeded)
    }

    // MARK: - Cannot tell

    func testAShiftLargerThanTheSearchDistanceIsNotAttempted() {
        let model = classroom()
        for shift in [SIMD3<Float>(1.16, 0, 0), SIMD3(0, 0, -0.9), SIMD3(0.6, 0, 0.6)] {
            let live = seenInAFrame(shiftedBy: shift, samplesOnModel(model))
            guard case .cannotTell = FrameCorrectionEstimator.estimate(samples: live, geometry: model) else {
                return XCTFail("a shift of \(shift) must not be corrected")
            }
        }
    }

    func testATurnLargerThanTheLimitIsNotAttempted() {
        let model = classroom()
        for degrees: Float in [25, 45, 78] {
            let live = seenInAFrame(turnedDegrees: degrees, samplesOnModel(model))
            guard case .cannotTell = FrameCorrectionEstimator.estimate(samples: live, geometry: model) else {
                return XCTFail("a turn of \(degrees) degrees must not be corrected")
            }
        }
    }

    func testAHalfTurnAboutTheMiddleOfARectangularRoomIsNeverProposed() {
        // The room lies on itself after a half turn about its middle, so the walls cannot show
        // it. The estimate says "in place". What matters is that it proposes nothing.
        let model = classroom()
        let live = seenInAFrame(turnedDegrees: 180, samplesOnModel(model))
        if case .correction(let found) = FrameCorrectionEstimator.estimate(samples: live, geometry: model) {
            XCTFail("a correction of \(found.yawDegrees) degrees was proposed")
        }
    }

    func testWallsOfOneDirectionOnlyCannotTell() {
        let model = classroom()
        let walls = model.surfaces.filter { $0.kind == .wall }
        let onePair = walls.filter { abs(simd_dot($0.worldNormal, walls[0].worldNormal)) > 0.9 }
        let live = seenInAFrame(shiftedBy: SIMD3(0.1, 0, 0.1), samplesOnModel(model, walls: onePair, perWall: 60))
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.wallsOfOneDirectionOnly))
    }

    func testTooFewWallSamplesCannotTell() {
        let model = classroom()
        let live = seenInAFrame(shiftedBy: SIMD3(0.2, 0, 0), samplesOnModel(model, perWall: 5))
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.tooFewWallSamples))
    }

    func testWithoutTheFloorTheAnswerIsCannotTell() {
        let model = classroom()
        let live = seenInAFrame(shiftedBy: SIMD3(0.2, 0, 0), samplesOnModel(model, floorCount: 0))
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.floorNotSeen))
    }

    func testSamplesFromAnchorsAreNotUsed() {
        let model = classroom()
        let live = seenInAFrame(shiftedBy: SIMD3(0.2, 0, 0), samplesOnModel(model)).map {
            ScanAlignmentSample(position: $0.position, normal: $0.normal, source: .anchor, viewpoint: $0.viewpoint)
        }
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.tooFewWallSamples))
    }

    func testASquareRoomTurnedBy90DegreesIsNeverCorrectedWrongly() throws {
        // The room lies on itself after a quarter turn. Nothing in the walls can show it.
        let model = try squareRoom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(turnedDegrees: 90, truth)
        switch FrameCorrectionEstimator.estimate(samples: live, geometry: model) {
        case .notNeeded, .cannotTell:
            break
        case .correction(let found):
            // Within the limits a correction may only be next to nothing.
            XCTAssertLessThan(abs(found.yawDegrees), 0.5)
            XCTAssertLessThan(found.movedMeters, 0.02)
        }
    }

    func testASquareRoomTurnedBy85DegreesIsNotTurnedOntoItselfTheWrongWay() throws {
        // 5 degrees short of a quarter turn. The nearest fit is a turn by 5 degrees the wrong
        // way, onto the room as it lies after a quarter turn. That cannot be told from the
        // walls, and it is one of the cases the position check cannot see either. What must not
        // happen is a correction that the samples do not bear out.
        let model = try squareRoom()
        let truth = samplesOnModel(model)
        let live = seenInAFrame(turnedDegrees: 85, truth)
        if case .correction(let found) = FrameCorrectionEstimator.estimate(samples: live, geometry: model) {
            XCTAssertLessThanOrEqual(abs(found.yawDegrees), FrameCorrectionConstants.largestTurnDegrees)
            XCTAssertGreaterThanOrEqual(found.shareWithinResidualLimit, FrameCorrectionConstants.minimumShareWithinResidual)
        }
    }

    // MARK: - Furniture

    func testACabinetInFrontOfAWallDoesNotPullTheFrameOntoItself() throws {
        // A third of the samples of one wall lie on the front of a cabinet, 0.6 m into the room.
        let model = classroom()
        let truth = samplesOnModel(model)
        let walls = model.surfaces.filter { $0.kind == .wall }
        let cabinet = samplesOnModel(model, walls: [walls[0]], perWall: 20, floorCount: 0).map {
            ScanAlignmentSample(position: $0.position + (($0.normal ?? .zero) * 0.6), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        let live = seenInAFrame(shiftedBy: SIMD3(0.15, 0, 0.2), truth + cabinet)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))

        XCTAssertEqual(found.shift.x, -0.15, accuracy: 0.02)
        XCTAssertEqual(found.shift.z, -0.2, accuracy: 0.02)
    }

    func testWhenMostOfWhatIsSeenIsNotTheWallsCannotTell() {
        // Far more samples on furniture than on the wall behind it, in one direction.
        let model = classroom()
        let walls = model.surfaces.filter { $0.kind == .wall }
        let others = walls.filter { abs(simd_dot($0.worldNormal, walls[0].worldNormal)) < 0.5 }
        let few = samplesOnModel(model, walls: [walls[0]], perWall: 20, floorCount: 0)
        let cabinet = samplesOnModel(model, walls: [walls[0]], perWall: 40, floorCount: 0).map {
            ScanAlignmentSample(position: $0.position + (($0.normal ?? .zero) * 0.5), normal: $0.normal, source: .depth, viewpoint: $0.viewpoint)
        }
        let rest = samplesOnModel(model, walls: others, perWall: 20)
        let estimate = FrameCorrectionEstimator.estimate(samples: few + cabinet + rest, geometry: model)
        if case .correction(let found) = estimate {
            XCTFail("the frame is in place, but a correction of \(found.movedMeters) m was proposed")
        }
    }

    // MARK: - The transform

    func testTheTransformIsATurnAboutTheVerticalAndAShift() throws {
        let model = classroom()
        let live = seenInAFrame(turnedDegrees: 4, shiftedBy: SIMD3(0.1, 0.05, 0), samplesOnModel(model))
        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))
        let matrix = found.transform
        // The vertical axis stays vertical.
        XCTAssertEqual(matrix.columns.1.x, 0, accuracy: 1e-5)
        XCTAssertEqual(matrix.columns.1.y, 1, accuracy: 1e-5)
        XCTAssertEqual(matrix.columns.1.z, 0, accuracy: 1e-5)
        XCTAssertEqual(matrix.columns.3.w, 1)
        // What `setWorldOrigin` needs is the way from the frame of now to the frame wanted.
        let product = found.worldOriginChange * found.transform
        for column in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(product[column][row], column == row ? 1 : 0, accuracy: 1e-4)
            }
        }
    }

    func testTheLineForTheRecording() throws {
        let model = classroom()
        let live = seenInAFrame(shiftedBy: SIMD3(0.231, 0, 0), samplesOnModel(model))
        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))
        XCTAssertTrue(found.recordLine.hasPrefix("frame put back: shifted 0.23"), found.recordLine)
        XCTAssertTrue(found.recordLine.contains("wall samples"), found.recordLine)
        XCTAssertTrue(found.recordLine.contains("residual"), found.recordLine)
    }

    func testTheLimits() {
        XCTAssertEqual(FrameCorrectionConstants.searchDistanceMeters, 0.75)
        XCTAssertEqual(FrameCorrectionConstants.largestTurnDegrees, 20)
        XCTAssertEqual(FrameCorrectionConstants.minimumMatchedWallSamples, 40)
        XCTAssertEqual(FrameCorrectionConstants.residualLimitMeters, 0.05)
        XCTAssertEqual(FrameCorrectionConstants.minimumShareWithinResidual, 0.8)
        XCTAssertEqual(FrameCorrectionConstants.largestConditionNumber, 10)
    }
}

/// Task 110, fault 4 of review 5 and the height of the scan: the estimate compares with what the
/// scan's own check found, as the position check does, in made-up rooms.
extension FrameCorrectionEstimatorTests {
    /// Samples of a room with things in front of its walls: `clutterShare` of the wall samples lie
    /// 0.2 to 0.7 m in front of their wall, facing the same way (shelves, a sofa back).
    private func clutteredSamples(_ model: RoomGeometry, clutterShare: Float) -> [ScanAlignmentSample] {
        var noise = Noise(state: 0x2545F4914F6CDD1D)
        return samplesOnModel(model, perWall: 60, floorCount: 60).map { sample in
            guard sample.isOnVerticalSurface == true, let normal = sample.normal,
                  (noise.next() + 1) / 2 < clutterShare else { return sample }
            let inFront = 0.2 + (noise.next() + 1) / 2 * 0.5
            return ScanAlignmentSample(position: sample.position + normal * inFront, normal: normal, source: .depth, viewpoint: sample.viewpoint)
        }
    }

    /// The scan's own check of a room: its samples in the frame of the scan.
    private func scanCheck(of samples: [ScanAlignmentSample], model: RoomGeometry) -> ScanAlignmentResult {
        ScanAlignmentCheck.evaluate(samples: samples, geometry: model)
    }

    func testACorrectionInAClutteredRoomComparesWithTheShareOfTheScan() throws {
        // Fault 4: 80 percent within 5 cm, asked of every room, can't be reached where the scan
        // itself had about half of its wall samples on its walls.
        let model = classroom()
        let truth = clutteredSamples(model, clutterShare: 0.45)
        let scan = scanCheck(of: truth, model: model)
        let scanShare = Double(scan.agreeingCount) / Double(scan.sampleCount)
        XCTAssertLessThan(scanShare, 0.7, "the made-up room is cluttered")
        let live = seenInAFrame(shiftedBy: SIMD3(0.12, 0, -0.08), truth)

        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model), .cannotTell(.samplesDoNotAgree),
                       "without the scan's numbers the fixed strict share stays")
        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model, scan: scan))
        XCTAssertEqual(found.shift.x, -0.12, accuracy: 0.02)
        XCTAssertEqual(found.shift.z, 0.08, accuracy: 0.02)
        XCTAssertEqual(found.yawDegrees, 0, accuracy: 0.3)
    }

    func testAFrameOffInAClutteredRoomStillDoesNotPassWithTheScansShare() {
        // Comparing with the scan is not a free pass: a fit that leaves far less on the walls
        // than the scan had is refused.
        let model = classroom()
        let truth = clutteredSamples(model, clutterShare: 0.45)
        let scan = scanCheck(of: truth, model: model)
        // A scan that had nearly everything on its walls.
        var clean = scan
        clean.agreeingCount = clean.sampleCount
        clean.directions = clean.directions.map { var direction = $0; direction.agreeingCount = direction.sampleCount; return direction }
        let live = seenInAFrame(shiftedBy: SIMD3(0.12, 0, -0.08), truth)
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: model, scan: clean), .cannotTell(.samplesDoNotAgree))
    }

    func testTheShareAskedAfterACorrection() {
        XCTAssertEqual(FrameCorrectionConstants.requiredShare(whereTheScanHad: nil), 0.8, accuracy: 1e-6)
        XCTAssertEqual(FrameCorrectionConstants.requiredShare(whereTheScanHad: 1), 0.8, accuracy: 1e-6)
        XCTAssertEqual(FrameCorrectionConstants.requiredShare(whereTheScanHad: 0.55), 0.44, accuracy: 1e-6)
        XCTAssertEqual(FrameCorrectionConstants.requiredShare(whereTheScanHad: 0.2), 0.25, accuracy: 1e-6, "never less than a quarter")
    }

    func testTheHeightGoesToTheFloorOfTheScanNotTheFloorOfTheModel() throws {
        // The scan's check found the floor 4 cm above the floor of the room model (a glossy
        // floor reads further off still), and everything placed at the scan sits on that floor. A frame that is only
        // shifted sideways must keep its height.
        let model = classroom()
        let floorY = model.floorY ?? 0
        let truth = samplesOnModel(model).map { sample -> ScanAlignmentSample in
            guard sample.isOnUpFacingSurface == true, abs(sample.position.y - floorY) < 0.01 else { return sample }
            return ScanAlignmentSample(position: sample.position + SIMD3(0, 0.04, 0), normal: sample.normal, source: .depth, viewpoint: sample.viewpoint)
        }
        let scan = scanCheck(of: truth, model: model)
        XCTAssertEqual(scan.floorFoundMeters ?? 0, 0.04, accuracy: 0.01)
        let live = seenInAFrame(shiftedBy: SIMD3(0.2, 0, 0), truth)

        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model, scan: scan))
        XCTAssertEqual(found.shift.y, 0, accuracy: 0.005, "today it is lowered by 4 cm onto the model's floor")
        XCTAssertEqual(found.shift.x, -0.2, accuracy: 0.02)
    }

    func testTheSamplesTheEstimateUsedAreNamed() throws {
        // Fault 3 needs to know which samples the estimate rested on.
        let model = classroom()
        let truth = samplesOnModel(model)
        let anchors = (0..<10).map { _ in ScanAlignmentSample(position: SIMD3(0, 1, 0), normal: SIMD3(1, 0, 0), source: .anchor) }
        let live = anchors + seenInAFrame(shiftedBy: SIMD3(0.23, 0, 0), truth)
        let found = try correction(FrameCorrectionEstimator.estimate(samples: live, geometry: model))
        XCTAssertFalse(found.usedSampleIndices.isEmpty)
        XCTAssertTrue(found.usedSampleIndices.allSatisfy { $0 >= anchors.count && $0 < live.count })
        XCTAssertTrue(found.usedSampleIndices.allSatisfy { live[$0].isOnVerticalSurface == true })
    }
}
