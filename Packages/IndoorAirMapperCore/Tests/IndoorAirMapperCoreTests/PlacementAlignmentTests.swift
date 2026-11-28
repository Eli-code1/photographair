import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 118, the two audits of placing (audit-placement-alignment.md, audit-placement-flow.md):
/// - the estimate measures its turn's error and leaves an unsure turn out (S3), and doesn't give up because one wall
///   has things in front of it (S4); its lines give the full transform and the signed median per wall direction (m4);
/// - the scan's own samples are measured against the room model at the end of the scan, and a come back lines the
///   room up with the frame the stored positions were taken in, not with the model (M4);
/// - every check estimates, a strong estimate is applied, a weak one is not, and nothing is skipped because the check
///   would pass anyway (M1 to M3);
/// - each placed position says how the frame was lined up (flow M2); the floor shift is the median of the visit's
///   readings (S6); the room counts as found once ARKit has held it for a moment (S7).
///
/// The rooms and the noise are made up. Nothing is tuned to the owner's rooms.
final class PlacementAlignmentTests: XCTestCase {
    struct SeededNoise {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }

        mutating func uniform(_ low: Float, _ high: Float) -> Float {
            low + (high - low) * Float(next() >> 40) / Float(1 << 24)
        }

        mutating func normal(_ sigma: Float) -> Float {
            let a = max(uniform(0, 1), 1e-7)
            let b = uniform(0, 1)
            return sigma * (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
        }
    }

    private let room = MadeUpRooms.rectangle()
    private let up = SIMD3<Float>(0, 1, 0)

    private enum Wall { case west, east, south, north }

    /// Samples on a wall of the 5 by 3.5 m room (west x = 0, east x = 5, south z = 0, north z = 3.5), in the numbers of
    /// the scan's model, `inFront` meters into the room (furniture the model doesn't have), along `span` of it.
    private func onWall(_ wall: Wall, count: Int, sigma: Float, noise: inout SeededNoise, span: ClosedRange<Float>? = nil,
                        inFront: Float = 0) -> [ScanAlignmentSample] {
        (0..<count).map { _ in
            let height = noise.uniform(0.4, 2.2)
            let off = noise.normal(sigma) + inFront
            switch wall {
            case .west:
                let z = noise.uniform(span?.lowerBound ?? 0.3, span?.upperBound ?? 3.2)
                return ScanAlignmentSample(position: SIMD3(off, height, z), normal: SIMD3(1, 0, 0), source: .depth)
            case .east:
                let z = noise.uniform(span?.lowerBound ?? 0.3, span?.upperBound ?? 3.2)
                return ScanAlignmentSample(position: SIMD3(5 - off, height, z), normal: SIMD3(-1, 0, 0), source: .depth)
            case .south:
                let x = noise.uniform(span?.lowerBound ?? 0.3, span?.upperBound ?? 4.7)
                return ScanAlignmentSample(position: SIMD3(x, height, off), normal: SIMD3(0, 0, 1), source: .depth)
            case .north:
                let x = noise.uniform(span?.lowerBound ?? 0.3, span?.upperBound ?? 4.7)
                return ScanAlignmentSample(position: SIMD3(x, height, 3.5 - off), normal: SIMD3(0, 0, -1), source: .depth)
            }
        }
    }

    private func onTheFloor(count: Int, sigma: Float, noise: inout SeededNoise) -> [ScanAlignmentSample] {
        (0..<count).map { _ in
            ScanAlignmentSample(position: SIMD3(noise.uniform(0.6, 4.4), noise.normal(sigma), noise.uniform(0.5, 3.0)), normal: up, source: .depth)
        }
    }

    private func wholeRoom(perWall: Int = 50, floor: Int = 80, sigma: Float = 0.01, seed: UInt64 = 1) -> [ScanAlignmentSample] {
        var noise = SeededNoise(state: seed)
        return [Wall.west, .east, .south, .north].flatMap { onWall($0, count: perWall, sigma: sigma, noise: &noise) }
            + onTheFloor(count: floor, sigma: sigma, noise: &noise)
    }

    /// p -> turn(p - middle) + middle + shift, about the vertical axis.
    private func offset(turnDegrees: Float, shift: SIMD3<Float>, about middle: SIMD3<Float> = SIMD3(2.5, 1, 1.75)) -> simd_float4x4 {
        var matrix = simd_float4x4(simd_quatf(angle: turnDegrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(middle + shift - simd_make_float3(matrix * SIMD4(middle, 0)), 1)
        return matrix
    }

    private func moved(_ samples: [ScanAlignmentSample], by matrix: simd_float4x4) -> [ScanAlignmentSample] {
        samples.map { sample in
            var moved = sample
            moved.position = simd_make_float3(matrix * SIMD4(sample.position, 1))
            moved.normal = sample.normal.map { simd_make_float3(matrix * SIMD4($0, 0)) }
            return moved
        }
    }

    private func largestDistance(_ a: [ScanAlignmentSample], _ b: [ScanAlignmentSample]) -> Float {
        zip(a, b).map { simd_distance($0.position, $1.position) }.max() ?? .infinity
    }

    // MARK: - The estimate (S3, S4, m4)

    func testTheTurnsErrorIsMeasuredAndASureTurnIsApplied() throws {
        let truth = wholeRoom()
        let live = moved(truth, by: offset(turnDegrees: 1, shift: SIMD3(0.05, 0, 0.03)))
        let correction = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: live, geometry: room).proposedCorrection)
        let error = try XCTUnwrap(correction.turnErrorDegrees)
        XCTAssertLessThan(error, FrameCorrectionConstants.largestTurnErrorDegrees)
        XCTAssertFalse(correction.turnLeftOut)
        XCTAssertEqual(correction.yawDegrees, -1, accuracy: 0.15)
        XCTAssertLessThan(largestDistance(correction.moving(live), truth), 0.02)
    }

    /// S3: two short pieces of wall hold the shift well but the turn badly (1 cm over 0.3 m is 1.9 degrees). The turn
    /// is left out and only the shift is applied.
    func testATurnFromShortPiecesOfWallIsLeftOut() throws {
        var noise = SeededNoise(state: 4)
        let truth = onWall(.east, count: 60, sigma: 0.02, noise: &noise, span: 2.0...2.5)
            + onWall(.north, count: 60, sigma: 0.02, noise: &noise, span: 4.2...4.7)
            + onTheFloor(count: 60, sigma: 0.01, noise: &noise)
        let live = moved(truth, by: offset(turnDegrees: 0.5, shift: SIMD3(0.06, 0, 0.0), about: SIMD3(4.5, 1, 2.8)))
        let correction = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: live, geometry: room).proposedCorrection)
        XCTAssertGreaterThan(try XCTUnwrap(correction.turnErrorDegrees), FrameCorrectionConstants.largestTurnErrorDegrees)
        XCTAssertTrue(correction.turnLeftOut)
        XCTAssertEqual(correction.yawDegrees, 0)
        XCTAssertNotNil(correction.measuredTurnDegrees)
        XCTAssertEqual(correction.shift.x, -0.06, accuracy: 0.015)
        XCTAssertTrue(correction.fullLine.contains("turn left out"), correction.fullLine)
    }

    /// Task 129, review 3: the estimator says when its answer came from the fit with the turn held at 0, in both shapes
    /// (a correction with the turn left out, and "not needed" of the shift alone); `estimate` gives what it gave before.
    func testTheEstimatorSaysWhenTheTurnWasHeldAtZero() throws {
        var noise = SeededNoise(state: 4)
        let truth = onWall(.east, count: 60, sigma: 0.02, noise: &noise, span: 2.0...2.5)
            + onWall(.north, count: 60, sigma: 0.02, noise: &noise, span: 4.2...4.7)
            + onTheFloor(count: 60, sigma: 0.01, noise: &noise)
        let shifted = moved(truth, by: offset(turnDegrees: 0.5, shift: SIMD3(0.06, 0, 0.0), about: SIMD3(4.5, 1, 2.8)))
        let saying = FrameCorrectionEstimator.estimateSayingTheTurn(samples: shifted, geometry: room)
        XCTAssertTrue(saying.turnHeldAtZero)
        XCTAssertEqual(saying.estimate, FrameCorrectionEstimator.estimate(samples: shifted, geometry: room))
        XCTAssertTrue(try XCTUnwrap(saying.estimate.proposedCorrection).turnLeftOut)

        // Only turned, about a point that leaves each short piece of wall where it was on average (the middle of the north
        // piece along x, of the east piece along z), so the shift alone is small: "not needed" of the turn-held fit.
        // A few turns are tried, as the free fit's error must come out over its limit; every one gives what `estimate` gives.
        var notNeededOfTheShiftAlone = false
        for degrees: Float in [0.6, 1, 1.5, 2] {
            for pivot in [SIMD3<Float>(4.45, 1, 2.25), SIMD3<Float>(4.5, 1, 2.8)] {
                let turnedOnly = moved(truth, by: offset(turnDegrees: degrees, shift: .zero, about: pivot))
                let shiftAlone = FrameCorrectionEstimator.estimateSayingTheTurn(samples: turnedOnly, geometry: room)
                XCTAssertEqual(shiftAlone.estimate, FrameCorrectionEstimator.estimate(samples: turnedOnly, geometry: room))
                if shiftAlone.turnHeldAtZero, shiftAlone.estimate == .notNeeded { notNeededOfTheShiftAlone = true }
            }
        }
        XCTAssertTrue(notNeededOfTheShiftAlone, "a turn the fit couldn't tell, with the shift alone small, says turnHeldAtZero with not needed")

        let sure = moved(wholeRoom(), by: offset(turnDegrees: 1, shift: SIMD3(0.05, 0, 0.03)))
        XCTAssertFalse(FrameCorrectionEstimator.estimateSayingTheTurn(samples: sure, geometry: room).turnHeldAtZero)
    }

    /// Task 129, review 4: a "not needed" of the free fit says how sure its turn is, so short pieces of two walls that
    /// land the turn under 0.3 degrees, though it is barely known, count as no estimate for the level points. The whole
    /// room unmoved says "not needed" with its turn known.
    func testANotNeededOfTheFreeFitSaysHowSureItsTurnIs() throws {
        let sure = FrameCorrectionEstimator.estimateSayingTheTurn(samples: wholeRoom(), geometry: room)
        XCTAssertEqual(sure.estimate, .notNeeded)
        XCTAssertFalse(sure.turnHeldAtZero)
        XCTAssertLessThanOrEqual(try XCTUnwrap(sure.turnErrorDegrees), FrameCorrectionConstants.largestTurnErrorDegrees)
        XCTAssertTrue(sure.turnIsKnown)

        // Short pieces of wall, not moved at all, with the noise of a few seeds: some say "not needed" from the free fit
        // with a turn error over 0.15 degrees, the case review 3's fix didn't reach.
        var unsureNotNeeded = 0
        for seed in UInt64(1)...UInt64(12) {
            var noise = SeededNoise(state: seed)
            let pieces = onWall(.east, count: 60, sigma: 0.02, noise: &noise, span: 2.0...2.5)
                + onWall(.north, count: 60, sigma: 0.02, noise: &noise, span: 4.2...4.7)
                + onTheFloor(count: 60, sigma: 0.01, noise: &noise)
            let saying = FrameCorrectionEstimator.estimateSayingTheTurn(samples: pieces, geometry: room)
            XCTAssertEqual(saying.estimate, FrameCorrectionEstimator.estimate(samples: pieces, geometry: room), "estimate is unchanged")
            guard saying.estimate == .notNeeded, !saying.turnHeldAtZero else { continue }
            let error = try XCTUnwrap(saying.turnErrorDegrees, "a not needed of the free fit carries its turn error")
            guard error > FrameCorrectionConstants.largestTurnErrorDegrees else { continue }
            unsureNotNeeded += 1
            XCTAssertFalse(saying.turnIsKnown)
            var checks = PassedChecksSinceTheScan()
            checks.passed(floorChangeMeters: 0)
            checks.measured(saying)
            XCTAssertFalse(checks.leftTheFrameAsTheScans, "seed \(seed): counts as no estimate")
        }
        XCTAssertGreaterThan(unsureNotNeeded, 0, "at least one seed lands the unsure turn under 0.3 degrees")
    }

    /// S4: shelves along part of a wall (15 of its 50 samples 25 cm in front of it) no longer stop the estimate: what
    /// lies well in front of a wall after the fit is taken for furniture and left out of the judgment, as long as most of
    /// the wall is seen on it.
    func testShelvesAlongPartOfAWallNoLongerStopTheEstimate() throws {
        var noise = SeededNoise(state: 9)
        let truth = onWall(.west, count: 35, sigma: 0.01, noise: &noise) + onWall(.west, count: 15, sigma: 0.01, noise: &noise, inFront: 0.25)
            + [Wall.south, .north].flatMap { onWall($0, count: 50, sigma: 0.01, noise: &noise) }
            + onTheFloor(count: 80, sigma: 0.01, noise: &noise)
        let live = moved(truth, by: offset(turnDegrees: 0, shift: SIMD3(0.06, 0, 0.04)))
        let correction = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: live, geometry: room).proposedCorrection)
        XCTAssertEqual(correction.shift.x, -0.06, accuracy: 0.01)
        XCTAssertEqual(correction.shift.z, -0.04, accuracy: 0.01)
        XCTAssertEqual(correction.samplesInFrontLeftOut, 15)
        XCTAssertEqual(correction.wallSamplesPerDirection.sorted(), [35, 100])
        XCTAssertEqual(correction.matchedWallSamples, 135)
    }

    /// Review M1: with both walls of one axis in view and one of them covered (a wardrobe along it), the estimate can't
    /// tell which wall carries the furniture, so it says so.
    func testOneOfTwoOppositeWallsCoveredCannotTell() {
        var noise = SeededNoise(state: 12)
        let truth = onWall(.west, count: 50, sigma: 0.01, noise: &noise, inFront: 0.25)
            + [Wall.east, .south, .north].flatMap { onWall($0, count: 50, sigma: 0.01, noise: &noise) }
            + onTheFloor(count: 80, sigma: 0.01, noise: &noise)
        let live = moved(truth, by: offset(turnDegrees: 0, shift: SIMD3(0.06, 0, 0.04)))
        XCTAssertEqual(FrameCorrectionEstimator.estimate(samples: live, geometry: room), .cannotTell(.samplesDoNotAgree))
    }

    func testBothWallsOfOneAxisDisagreeingStillCannotTell() {
        var noise = SeededNoise(state: 10)
        let truth = onWall(.west, count: 50, sigma: 0.01, noise: &noise, inFront: 0.25)
            + onWall(.east, count: 50, sigma: 0.01, noise: &noise, inFront: 0.25)
            + [Wall.south, .north].flatMap { onWall($0, count: 50, sigma: 0.01, noise: &noise) }
            + onTheFloor(count: 80, sigma: 0.01, noise: &noise)
        let estimate = FrameCorrectionEstimator.estimate(samples: truth, geometry: room)
        XCTAssertNil(estimate.proposedCorrection)
    }

    func testTheFullLineGivesTheTransformItsTurnErrorAndTheMiddle() throws {
        let live = moved(wholeRoom(), by: offset(turnDegrees: 1, shift: SIMD3(0.05, 0, 0.03)))
        let line = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: live, geometry: room).proposedCorrection).fullLine
        for part in ["turn=", "turnError=", "origin=(", "middle=(", "shiftAtMiddle=(", "residual=", "perDirection="] {
            XCTAssertTrue(line.contains(part), "\(part) missing: \(line)")
        }
        XCTAssertFalse(line.contains("\u{2014}"))
    }

    /// m4: for a shift along one axis the two walls that face each other read +d and -d.
    func testTheSignedMedianPerWallDirectionShowsAShift() {
        let live = moved(wholeRoom(), by: offset(turnDegrees: 0, shift: SIMD3(0.07, 0, 0)))
        let line = FrameEstimateLines.signedMedians(samples: live, geometry: room)
        func median(facing: Int) -> Float? {
            guard let part = line.components(separatedBy: "; ").first(where: { $0.hasPrefix("facing=\(facing) ") }),
                  let value = part.components(separatedBy: "signedMedian=").last?.components(separatedBy: " ").first else { return nil }
            return Float(value)
        }
        // The noise of the made-up sensor is 1 cm; the median of 50 samples is good to a few millimeters.
        XCTAssertEqual(try XCTUnwrap(median(facing: 0), line), 0.07, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(median(facing: 180), line), -0.07, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(median(facing: 90), line), 0, accuracy: 0.005)
    }

    // MARK: - The scan's frame against the room model (M4)

    /// RoomPlan's model lies 8 cm and 0.5 degrees off the frame the scan's own samples (and every raycast) are in.
    private let scanToModel = SIMD3<Float>(0.08, 0, -0.02)

    private func scanSamples() -> (inTheScan: [ScanAlignmentSample], onTheModel: [ScanAlignmentSample], modelFromScan: simd_float4x4) {
        let onTheModel = wholeRoom(perWall: 80, floor: 120, sigma: 0.01, seed: 21)
        let modelFromScan = offset(turnDegrees: 0.5, shift: scanToModel)
        return (moved(onTheModel, by: modelFromScan.inverse), onTheModel, modelFromScan)
    }

    func testTheEndOfTheScanMeasuresTheScansFrameAgainstTheModel() throws {
        let scan = scanSamples()
        let measured = ScanFrameOffset.measure(samples: scan.inTheScan, geometry: room, scan: nil)
        XCTAssertEqual(measured.outcome, .strong)
        let found = try XCTUnwrap(measured.offset, measured.line)
        XCTAssertTrue(measured.line.hasPrefix("scan frame against the room model: "), measured.line)
        XCTAssertTrue(measured.line.contains("turnError="), measured.line)
        XCTAssertTrue(measured.line.contains("evidence=strong"), measured.line)
        // Sideways and turn only: the height is reconciled by the floor of the scan already.
        XCTAssertEqual(found.modelFromScan.columns.3.y, 0)
        let onTheModel = moved(scan.inTheScan, by: found.modelFromScan)
        XCTAssertLessThan(largestDistance(onTheModel, scan.onTheModel), 0.015)
    }

    func testAScanThatLinesUpWithItsModelIsMeasuredWithinTwoCentimeters() {
        let measured = ScanFrameOffset.measure(samples: wholeRoom(perWall: 80, floor: 120, seed: 22), geometry: room, scan: nil)
        XCTAssertNil(measured.offset)
        XCTAssertEqual(measured.outcome, .withinTwoCentimeters)
        XCTAssertTrue(measured.line.contains("notNeeded"), measured.line)
    }

    /// Review M2: how the measurement came out is always stored, so "the model is the scan's frame" and "nobody knows"
    /// are told apart. Only a measured frame (strong or within 2 cm) lets a strong correction stay on its own evidence.
    func testEveryOutcomeOfTheMeasurementIsStoredAndOnlyAMeasuredFrameCounts() {
        XCTAssertEqual(ScanFrameOffset.measure(samples: [], geometry: room, scan: nil).outcome, .notMeasured)
        var noise = SeededNoise(state: 23)
        let noisy = [Wall.west, .east, .south, .north].flatMap { onWall($0, count: 80, sigma: 0.035, noise: &noise) }
            + onTheFloor(count: 120, sigma: 0.01, noise: &noise)
        let weak = ScanFrameOffset.measure(samples: moved(noisy, by: offset(turnDegrees: 0, shift: SIMD3(0.08, 0, 0))), geometry: room, scan: nil)
        XCTAssertEqual(weak.outcome, .weak, weak.line)
        var document = ScanAlignmentDocument.notChecked(roomID: UUID(), at: Date(timeIntervalSince1970: 1_800_000_000), reason: .frameNotHeld)
        XCTAssertFalse(document.scanFrameIsKnown, "a file from before this build")
        for (outcome, known) in [(ScanFrameMeasured.strong, true), (.withinTwoCentimeters, true), (.weak, false), (.notMeasured, false)] {
            document.scanFrameMeasured = outcome
            XCTAssertEqual(document.scanFrameIsKnown, known, outcome.rawValue)
        }
    }

    /// Review m3: an offset beyond the come back's own limits (30 cm, 5 degrees) is not believed: not measured.
    func testAnOffsetBeyondTheCorrectionLimitsIsNotMeasured() {
        let onTheModel = wholeRoom(perWall: 80, floor: 120, sigma: 0.01, seed: 24)
        let far = ScanFrameOffset.measure(samples: moved(onTheModel, by: offset(turnDegrees: 0, shift: SIMD3(0.40, 0, 0))), geometry: room, scan: nil)
        XCTAssertNil(far.offset)
        XCTAssertEqual(far.outcome, .notMeasured, far.line)
        XCTAssertTrue(far.line.contains("outside the limits"), far.line)
    }

    func testTheModelIsMovedIntoTheScansFrame() throws {
        let scan = scanSamples()
        let found = try XCTUnwrap(ScanFrameOffset.measure(samples: scan.inTheScan, geometry: room, scan: nil).offset)
        let strict = ScanAlignmentRule.afterACorrection(after: nil)
        XCTAssertNotEqual(ScanAlignmentCheck.evaluate(samples: scan.inTheScan, geometry: room, rule: strict).verdict, .aligned)
        let inTheScan = room.inTheFrameOfTheScan(found)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: scan.inTheScan, geometry: inTheScan, rule: strict).verdict, .aligned)
        XCTAssertEqual(room.inTheFrameOfTheScan(nil), room)
    }

    /// A come back lines the live room up with the frame the stored positions were taken in. Against the model alone it
    /// would move every raycast-placed thing by the model's 8 cm.
    func testAComeBackLinesUpWithTheScansFrameNotTheModel() throws {
        let scan = scanSamples()
        let found = try XCTUnwrap(ScanFrameOffset.measure(samples: scan.inTheScan, geometry: room, scan: nil).offset)
        let live = moved(scan.inTheScan, by: offset(turnDegrees: 0, shift: SIMD3(0.05, 0, 0.03)))
        let target = room.inTheFrameOfTheScan(found)
        let toTheScan = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: live, geometry: target).proposedCorrection)
        XCTAssertLessThan(largestDistance(toTheScan.moving(live), scan.inTheScan), 0.02)
        let toTheModel = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: live, geometry: room).proposedCorrection)
        XCTAssertGreaterThan(largestDistance(toTheModel.moving(live), scan.inTheScan), 0.06)
    }

    func testTheDocumentKeepsTheOffsetAndOlderFilesStillRead() throws {
        let scan = scanSamples()
        let found = try XCTUnwrap(ScanFrameOffset.measure(samples: scan.inTheScan, geometry: room, scan: nil).offset)
        var document = ScanAlignmentDocument.notChecked(roomID: UUID(), at: Date(timeIntervalSince1970: 1_800_000_000), reason: .frameNotHeld)
        document.scanFrameOffset = found
        document.scanFrameMeasured = .strong
        let data = try JSONEncoder().encode(document)
        let read = try JSONDecoder().decode(ScanAlignmentDocument.self, from: data)
        XCTAssertEqual(read.scanFrameOffset, found)
        XCTAssertEqual(read.scanFrameMeasured, .strong)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["scanFrameOffset"] = nil
        json["scanFrameMeasured"] = nil
        let older = try JSONDecoder().decode(ScanAlignmentDocument.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(older.scanFrameOffset)
        XCTAssertNil(older.scanFrameMeasured)
        XCTAssertFalse(older.scanFrameIsKnown)
    }

    // MARK: - Every check estimates (M1 to M3)

    private func strong(_ meters: Float) -> FrameCorrection {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(meters, 0, 0, 1)
        return FrameCorrection(transform: transform, yawDegrees: 0, shift: SIMD3(meters, 0, 0), matchedWallSamples: 200, residualMeters: 0.008,
                               shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100])
    }

    /// Review M2 and S4: which checks correct. With the room's scan frame measured, every check of a visit; without it
    /// (rooms scanned before this build), build 100's rule: a come back's checks before the visit's first pass, never
    /// a check in the scan's own session.
    func testWhichChecksCorrect() {
        XCTAssertTrue(ComeBackCorrection.correctsTheCheck(isEnabled: true, scanFrameIsKnown: true, isComeBackCheck: false))
        XCTAssertTrue(ComeBackCorrection.correctsTheCheck(isEnabled: true, scanFrameIsKnown: false, isComeBackCheck: true))
        XCTAssertFalse(ComeBackCorrection.correctsTheCheck(isEnabled: true, scanFrameIsKnown: false, isComeBackCheck: false))
        XCTAssertFalse(ComeBackCorrection.correctsTheCheck(isEnabled: false, scanFrameIsKnown: true, isComeBackCheck: true))
    }

    /// Review M2: an unmeasured room keeps build 100's behaviour: decided once at the settle, a small correction skipped
    /// when the check passes without it, and whatever its evidence a correction needs a view 30 degrees away.
    func testAnUnmeasuredRoomKeepsBuild100sDecision() throws {
        let live = moved(wholeRoom(sigma: 0.03), by: offset(turnDegrees: 0, shift: SIMD3(0.08, 0, 0.03)))
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(DepthSampleBatch(status: .sampled, samples: live, cameraForward: SIMD3(1, 0, 0)), at: 0.5, stamp: stamp)
        // An old room waits for the check's shortest time of samples (third review m4).
        let proposal = try XCTUnwrap(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: true, sampledWhileSettling: true,
                                                               at: 1.5, scanFrameIsKnown: false, isComeBackCheck: true, passesWithoutIt: false))
        XCTAssertNotNil(proposal.decision.correction, proposal.recordLine)
        XCTAssertFalse(proposal.keptOnItsOwnEvidence)
        XCTAssertTrue(proposal.recordLine.contains("scan frame not measured"), proposal.recordLine)
        XCTAssertNil(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: true, sampledWhileSettling: true,
                                               at: 2, scanFrameIsKnown: false, isComeBackCheck: true, passesWithoutIt: false), "once per check")
        var small = FrameVerificationAttempt(at: 0, stamp: stamp)
        small.add(DepthSampleBatch(status: .sampled, samples: moved(wholeRoom(), by: offset(turnDegrees: 0, shift: SIMD3(0.03, 0, 0))),
                                   cameraForward: SIMD3(1, 0, 0)), at: 0.5, stamp: stamp)
        let skipped = try XCTUnwrap(small.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: true, sampledWhileSettling: true,
                                                            at: 2, scanFrameIsKnown: false, isComeBackCheck: true, passesWithoutIt: true))
        XCTAssertEqual(skipped.decision, .none(.passesWithoutIt, detail: ComeBackCorrection.sizeText(try XCTUnwrap(skipped.estimate.proposedCorrection))))
    }

    func testAWeakEstimateIsNotAppliedSoNothingWaitsForIt() {
        let weak = ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (residual 0.021 m over 0.015 m)")
        let decision = ComeBackCorrection.decision(estimate: .correction(strong(0.077)), isComeBack: true, isEnabled: true, correctionsSoFar: 0, evidence: weak)
        XCTAssertEqual(decision, .none(.weakEvidence, detail: ComeBackCorrection.sizeText(strong(0.077)) + " evidence=weak (residual 0.021 m over 0.015 m)"))
    }

    /// Audit M2: nothing is skipped any more because the loose check would pass without it.
    func testASmallStrongCorrectionIsApplied() {
        let strongEvidence = ComeBackCorrection.Evidence(isStrong: true, text: "evidence=strong")
        let small = strong(0.025)
        XCTAssertEqual(ComeBackCorrection.decision(estimate: .correction(small), isComeBack: true, isEnabled: true, correctionsSoFar: 0, evidence: strongEvidence),
                       .apply(small))
    }

    private let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 1)

    func testEveryLookEstimatesOnceThePoseHasSettledUntilTheCheckCorrects() throws {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        let live = moved(wholeRoom(), by: offset(turnDegrees: 0, shift: SIMD3(0.06, 0, 0.03)))
        attempt.add(DepthSampleBatch(status: .sampled, samples: live, cameraForward: SIMD3(1, 0, 0)), at: 0.5, stamp: stamp)
        XCTAssertNil(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: false, sampledWhileSettling: true, at: 0.5))
        XCTAssertNil(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: false, poseSettled: true, sampledWhileSettling: true, at: 1))
        let proposal = try XCTUnwrap(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: true, sampledWhileSettling: true, at: 1))
        let correction = try XCTUnwrap(proposal.decision.correction, proposal.recordLine)
        XCTAssertEqual(proposal.evidence?.isStrong, true)
        XCTAssertTrue(proposal.keptOnItsOwnEvidence)
        XCTAssertFalse(attempt.strongEstimateHoldsBackAPass, "only a refusal of the session holds a pass back (review S3)")
        attempt.correctionWasApplied(correction, at: 1, stamp: stamp, keptOnItsOwnEvidence: true)
        XCTAssertNil(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: true, sampledWhileSettling: true, at: 2),
                     "one correction per check")
    }

    /// Review S3: an estimate over the come back's limits (a wardrobe 40 to 70 cm deep is inside the estimator's
    /// search) never holds anything back; the ordinary rule decides.
    func testAnEstimateOutsideTheLimitsHoldsNothingBack() throws {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(DepthSampleBatch(status: .sampled, samples: moved(wholeRoom(), by: offset(turnDegrees: 0, shift: SIMD3(0.40, 0, 0))),
                                     cameraForward: SIMD3(1, 0, 0)), at: 0.5, stamp: stamp)
        let proposal = try XCTUnwrap(attempt.estimateTheOffset(geometry: room, scan: nil, isEnabled: true, poseSettled: true, sampledWhileSettling: true, at: 1))
        guard case .none(.outsideTheLimits, _) = proposal.decision else { return XCTFail(proposal.recordLine) }
        XCTAssertFalse(attempt.strongEstimateHoldsBackAPass)
    }

    /// Audit M1 and review S3: the frame as it is doesn't pass while the session refused a strong correction within the
    /// limits (it is tried again on the next look).
    func testAStrongEstimateThatWasNotAppliedHoldsBackAPass() {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(DepthSampleBatch(status: .sampled, samples: wholeRoom(), cameraForward: SIMD3(1, 0, 0)), at: 0.5, stamp: stamp)
        let aligned = ScanAlignmentResult(sampleCount: 200, agreeingCount: 190, ignoredSampleCount: 0, medianDistanceMeters: 0.02,
                                          verdict: .aligned, floorSampleCount: 80, floorOffsetMeters: 0.01, wallDirectionCount: 2)
        attempt.estimateSays(strongAndOff: true)
        XCTAssertTrue(attempt.holdsBackAPass(vote: nil))
        XCTAssertNil(attempt.outcome(of: aligned, at: 3))
        attempt.estimateSays(strongAndOff: false)
        XCTAssertEqual(attempt.outcome(of: aligned, at: 3), .passed)
    }

    func testTheEstimateLinesSayWhatEveryCheckMeasured() throws {
        let live = moved(wholeRoom(), by: offset(turnDegrees: 0, shift: SIMD3(0.07, 0, 0)))
        let estimate = FrameCorrectionEstimator.estimate(samples: live, geometry: room)
        let line = FrameEstimateLines.checkLine(estimate, samples: live, geometry: room)
        XCTAssertTrue(line.hasPrefix("position check estimate: "), line)
        XCTAssertTrue(line.contains("turnError="), line)
        XCTAssertTrue(line.contains("signedMedian="), line)
        let unmeasured = FrameEstimateLines.checkLine(.cannotTell(.tooFewWallSamples), samples: [], geometry: room)
        XCTAssertTrue(unmeasured.contains("unmeasured (tooFewWallSamples)"), unmeasured)
    }

    // MARK: - Each placed position says how the frame was lined up (flow M2)

    func testTheRecordOfTheFrame() throws {
        let kept = FrameAlignmentRecord.correction(strong(0.077), kept: true, evidence: .init(isStrong: true, text: "evidence=strong"))
        XCTAssertEqual(kept.correction, .appliedAndKept)
        XCTAssertEqual(try XCTUnwrap(kept.shiftMeters), 0.077, accuracy: 0.0005)
        XCTAssertEqual(kept.evidence, .strong)
        let takenBack = FrameAlignmentRecord.correction(strong(0.077), kept: false, evidence: .init(isStrong: true, text: "evidence=strong"))
        XCTAssertEqual(takenBack.correction, .appliedAndTakenBack)
        let none = FrameAlignmentRecord.none(reason: "weakEvidence", measured: strong(0.03))
        XCTAssertEqual(none.correction, .none)
        XCTAssertEqual(none.reason, "weakEvidence")
        XCTAssertEqual(try XCTUnwrap(none.shiftMeters), 0.03, accuracy: 0.0005, "what was measured and not applied")
        let data = try JSONEncoder().encode(kept)
        XCTAssertEqual(try JSONDecoder().decode(FrameAlignmentRecord.self, from: data), kept)
    }

    /// Review m2: after a kept correction, a later check that finds the frame within 2 cm leaves the record of the kept
    /// correction, saying what the later check found.
    func testAKeptCorrectionStaysInTheRecordForTheRestOfTheVisit() {
        let kept = FrameAlignmentRecord.correction(strong(0.077), kept: true, evidence: .init(isStrong: true, text: "evidence=strong"), reason: "keptOnItsOwnEvidence")
        let later = FrameAlignmentRecord.none(reason: "notNeeded")
        let visit = FrameAlignmentRecord.forTheVisit(later, previous: kept, correctionInForce: true)
        XCTAssertEqual(visit.correction, .appliedAndKept)
        XCTAssertEqual(visit.shiftMeters, kept.shiftMeters)
        XCTAssertEqual(visit.reason, "keptOnItsOwnEvidence; a later check: notNeeded")
        XCTAssertEqual(FrameAlignmentRecord.forTheVisit(later, previous: kept, correctionInForce: false), later, "a new frame since")
        let newer = FrameAlignmentRecord.correction(strong(0.03), kept: true, evidence: nil)
        XCTAssertEqual(FrameAlignmentRecord.forTheVisit(newer, previous: kept, correctionInForce: true), newer)
    }

    /// Review m5: what one look costs (the estimate, its evidence and the vote on 1,200 samples), on the machine the tests
    /// run on. The app runs it off the main thread whatever it costs; the number is for the report.
    func testTheCostOfOneLook() throws {
        var noise = SeededNoise(state: 40)
        var samples: [ScanAlignmentSample] = []
        while samples.count < 1_200 {
            samples += [Wall.west, .east, .south, .north].flatMap { onWall($0, count: 40, sigma: 0.012, noise: &noise) }
                + onTheFloor(count: 60, sigma: 0.012, noise: &noise)
        }
        let live = moved(Array(samples.prefix(1_200)), by: offset(turnDegrees: 0.3, shift: SIMD3(0.05, 0, 0.03)))
        let started = Date()
        let rounds = 5
        for _ in 0..<rounds {
            let proposal = ComeBackCorrection.propose(samples: live, geometry: room, scan: nil, isEnabled: true, correctionsSoFar: 0, scanFrameIsKnown: true)
            let correction = try XCTUnwrap(proposal.decision.correction)
            _ = ComeBackCorrection.vote(samples: correction.moving(live), correction: correction, samplesAreInTheCorrectedFrame: true, geometry: room)
        }
        let milliseconds = Date().timeIntervalSince(started) * 1000 / Double(rounds)
        print("task 118 cost of one look: \(String(format: "%.1f", milliseconds)) ms for 1,200 samples")
        XCTAssertLessThan(milliseconds, 2_000)
    }

    func testAPositionPlacedWithTheCameraKeepsTheRecordOfTheFrame() async throws {
        let store = InMemoryProjectStore()
        let editor = AnnotationEditor(store: store, projectID: UUID(), roomID: UUID())
        let record = FrameAlignmentRecord.correction(strong(0.077), kept: true, evidence: .init(isStrong: true, text: "evidence=strong"))
        await editor.setFrameAlignment(record)
        let raycast = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let marked = await editor.markedForTheVisit(raycast)
        XCTAssertEqual(marked.frameAlignment, record)
        let tapped = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let notMarked = await editor.markedForTheVisit(tapped)
        XCTAssertNil(notMarked.frameAlignment, "a tap on the room model was not placed in the camera's frame")
    }

    func testTheCO2SensorsPlaceKeepsTheRecordOfTheFrame() throws {
        let record = FrameAlignmentRecord.none(reason: "weakEvidence", measured: strong(0.077), evidence: .init(isStrong: false, text: "evidence=weak"))
        let placement = CO2SensorPlacement(position: CodableVector3(x: 1, y: 0.9, z: -2), heightMeters: 0.9, frameAlignment: record)
        XCTAssertEqual(try JSONDecoder().decode(CO2SensorPlacement.self, from: JSONEncoder().encode(placement)), placement)
        XCTAssertNil(CO2SensorPlacement(position: nil, heightMeters: nil, frameAlignment: record).frameAlignment, "nothing placed, nothing lined up")
        let older = try JSONDecoder().decode(CO2SensorPlacement.self, from: Data(#"{"position":{"x":1,"y":0.9,"z":-2}}"#.utf8))
        XCTAssertNil(older.frameAlignment)
    }

    func testOlderProvenanceStillReads() throws {
        let json = #"{"placementMethod":"lidarRaycast","classificationMethod":"userEntered","detectionMethod":"manual","estimated":false,"trackingQualityAtPlacement":"normal"}"#
        let provenance = try JSONDecoder().decode(AnnotationProvenance.self, from: Data(json.utf8))
        XCTAssertNil(provenance.frameAlignment)
    }

    func testTheReadmeSaysHowWellLaterVisitsLineUp() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        XCTAssertTrue(text.contains("frameAlignment"), text)
        XCTAssertTrue(text.contains("later visit"), text)
        XCTAssertFalse(text.contains("The app never moves the frame to fit the room model."), text)
        XCTAssertTrue(text.contains("scanFrameOffset"), "review m4")
        XCTAssertTrue(ExportReadme.text(projectName: "Test", appVersion: "1.0-test", exportedAt: Date(timeIntervalSince1970: 1_790_000_000)).contains("frameAlignment"))
    }

    // MARK: - The floor of the visit (S6) and the moment the room is found (S7)

    func testTheFloorShiftIsTheMedianOfTheVisitsReadings() {
        var readings = FloorReadings()
        XCTAssertNil(readings.median)
        readings.add(0.032)
        readings.add(0.013)
        readings.add(0.020)
        readings.add(.nan)
        XCTAssertEqual(readings.median, 0.020)
        XCTAssertEqual(readings.shift, 0.020)
        var small = FloorReadings()
        small.add(0.012)
        XCTAssertEqual(small.shift, 0, "under 1.5 cm the floor agrees, give or take the sensor")
        var large = FloorReadings()
        large.add(0.15)
        XCTAssertEqual(large.shift, 0, "over 10 cm the change is not trusted")
        XCTAssertEqual(TrueFloorShift.smallestOfTheMedianMeters, 0.015)
    }

    func testTheRoomIsFoundOnceARKitHasHeldItForAMoment() {
        var settle = RoomMatchSettling()
        XCTAssertFalse(settle.observe(isMatched: true, cameraJumped: false, at: 10))
        XCTAssertFalse(settle.observe(isMatched: true, cameraJumped: false, at: 10.3))
        // ARKit's own jump while it lines up with its map starts the moment over.
        XCTAssertFalse(settle.observe(isMatched: true, cameraJumped: true, at: 10.35))
        XCTAssertFalse(settle.observe(isMatched: true, cameraJumped: false, at: 10.8))
        XCTAssertTrue(settle.observe(isMatched: true, cameraJumped: false, at: 10.35 + RoomMatchSettling.heldSeconds))
        var lost = RoomMatchSettling()
        XCTAssertFalse(lost.observe(isMatched: true, cameraJumped: false, at: 1))
        XCTAssertFalse(lost.observe(isMatched: false, cameraJumped: false, at: 1.3))
        XCTAssertFalse(lost.observe(isMatched: true, cameraJumped: false, at: 1.6))
        XCTAssertTrue(lost.observe(isMatched: true, cameraJumped: false, at: 1.6 + RoomMatchSettling.heldSeconds))
    }
}
