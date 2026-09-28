import XCTest
import simd
@testable import IndoorAirMapperCore

/// What goes into `ARSession.setWorldOrigin(relativeTransform:)`, as a pure function.
///
/// The session of these tests does what Apple documents: the new origin is put at the pose
/// that is handed in, given in the frame of now. So a point with coordinates p in the frame of
/// now has the coordinates inverse(M) * p afterwards. Whether ARKit really does that with a
/// turn in it is measured with the device self test. It cannot be shown here.
final class WorldOriginChangeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    /// Keeps where things are in the frame of the session, the way ARKit does.
    private struct FakeSession {
        /// From the frame of the scan to the frame the session reports in.
        var reportedFromScan: simd_float4x4

        func reported(_ pointInTheRoom: SIMD3<Float>) -> SIMD3<Float> {
            let moved = reportedFromScan * SIMD4<Float>(pointInTheRoom, 1)
            return SIMD3(moved.x, moved.y, moved.z)
        }

        mutating func setWorldOrigin(relativeTransform: simd_float4x4) {
            reportedFromScan = relativeTransform.inverse * reportedFromScan
        }
    }

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    /// Points on the walls and the floor of the room, where they really are.
    private func pointsInTheRoom(_ model: RoomGeometry) -> [(position: SIMD3<Float>, normal: SIMD3<Float>)] {
        let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)
        var points: [(SIMD3<Float>, SIMD3<Float>)] = []
        for wall in model.surfaces.filter({ $0.kind == .wall }) {
            var inward = wall.worldNormal
            if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
            for index in 0..<40 {
                let along = (Float(index % 10) + 0.5) / 10 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 10) * 0.3 - 0.4, 0, 1)
                points.append((SIMD3(world.x, world.y, world.z), inward))
            }
        }
        for index in 0..<40 {
            let angle = Float(index) / 40 * 2 * .pi
            points.append((SIMD3(cos(angle) * 1.2, model.floorY ?? 0, sin(angle) * 1.2), up))
        }
        return points
    }

    private func frame(turnedDegrees: Float, shiftedBy shift: SIMD3<Float>) -> simd_float4x4 {
        var matrix = simd_float4x4(simd_quatf(angle: turnedDegrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(shift, 1)
        return matrix
    }

    /// What the depth sensor gives: the room as the session reports it.
    private func samples(of session: FakeSession, _ model: RoomGeometry) -> [ScanAlignmentSample] {
        let rotation = simd_float3x3(
            SIMD3(session.reportedFromScan.columns.0.x, session.reportedFromScan.columns.0.y, session.reportedFromScan.columns.0.z),
            SIMD3(session.reportedFromScan.columns.1.x, session.reportedFromScan.columns.1.y, session.reportedFromScan.columns.1.z),
            SIMD3(session.reportedFromScan.columns.2.x, session.reportedFromScan.columns.2.y, session.reportedFromScan.columns.2.z)
        )
        return pointsInTheRoom(model).map {
            ScanAlignmentSample(position: session.reported($0.position), normal: rotation * $0.normal, source: .depth, viewpoint: session.reported(SIMD3(0.3, 1.3, -0.2)))
        }
    }

    private func largestError(of session: FakeSession, _ model: RoomGeometry) -> Float {
        pointsInTheRoom(model).map { simd_distance(session.reported($0.position), $0.position) }.max() ?? .infinity
    }

    private func correct(_ session: inout FakeSession, _ model: RoomGeometry, file: StaticString = #filePath, line: UInt = #line) throws -> FrameCorrection {
        guard case .correction(let correction) = FrameCorrectionEstimator.estimate(samples: samples(of: session, model), geometry: model) else {
            XCTFail("no correction", file: file, line: line)
            throw XCTSkip("no correction")
        }
        session.setWorldOrigin(relativeTransform: WorldOriginChange.applying(correction))
        return correction
    }

    // MARK: - A shift, a turn, and both

    func testAfterAShiftTheRoomIsReportedWhereItIs() throws {
        let model = classroom()
        var session = FakeSession(reportedFromScan: frame(turnedDegrees: 0, shiftedBy: SIMD3(0.3, 0, -0.2)))
        XCTAssertGreaterThan(largestError(of: session, model), 0.3)
        _ = try correct(&session, model)
        XCTAssertLessThan(largestError(of: session, model), 0.02)
    }

    func testAfterATurnTheRoomIsReportedWhereItIs() throws {
        let model = classroom()
        var session = FakeSession(reportedFromScan: frame(turnedDegrees: 5, shiftedBy: .zero))
        XCTAssertGreaterThan(largestError(of: session, model), 0.3)
        _ = try correct(&session, model)
        XCTAssertLessThan(largestError(of: session, model), 0.03)
    }

    func testAfterATurnAndAShiftTheRoomIsReportedWhereItIs() throws {
        let model = classroom()
        var session = FakeSession(reportedFromScan: frame(turnedDegrees: -8, shiftedBy: SIMD3(0.25, 0.1, 0.3)))
        _ = try correct(&session, model)
        XCTAssertLessThan(largestError(of: session, model), 0.03)
    }

    func testTheWrongDirectionWouldDoubleTheError() throws {
        // What the test above would show if the transform went in the wrong way round.
        let model = classroom()
        var session = FakeSession(reportedFromScan: frame(turnedDegrees: 0, shiftedBy: SIMD3(0.3, 0, 0)))
        guard case .correction(let correction) = FrameCorrectionEstimator.estimate(samples: samples(of: session, model), geometry: model) else {
            return XCTFail("no correction")
        }
        session.setWorldOrigin(relativeTransform: WorldOriginChange.applying(correction).inverse)
        XCTAssertEqual(largestError(of: session, model), 0.6, accuracy: 0.03)
    }

    // MARK: - Taking a correction back

    func testTakingACorrectionBackPutsTheOriginWhereItWas() throws {
        let model = classroom()
        let before = frame(turnedDegrees: 6, shiftedBy: SIMD3(0.2, 0.05, -0.3))
        var session = FakeSession(reportedFromScan: before)
        let correction = try correct(&session, model)
        session.setWorldOrigin(relativeTransform: WorldOriginChange.takingBack(correction))
        for column in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(session.reportedFromScan[column][row], before[column][row], accuracy: 1e-4)
            }
        }
    }

    func testTheOriginTheMonitorPutsBackIsTheMarker() {
        // The monitor hands in where the marker is. Afterwards the marker is on the origin.
        let marker = frame(turnedDegrees: 0, shiftedBy: SIMD3(0.9, 0, 0.4))
        var session = FakeSession(reportedFromScan: marker)
        XCTAssertEqual(simd_length(session.reported(.zero)), simd_length(SIMD3<Float>(0.9, 0, 0.4)), accuracy: 1e-5)
        session.setWorldOrigin(relativeTransform: WorldOriginChange.ontoTheMarker(at: marker))
        XCTAssertEqual(simd_length(session.reported(.zero)), 0, accuracy: 1e-5)
    }

    func testAChangeThatIsNotANumberIsNotHandedIn() {
        var broken = FrameCorrection(
            transform: matrix_identity_float4x4, yawDegrees: 0, shift: .zero,
            matchedWallSamples: 50, residualMeters: 0.01, shareWithinResidualLimit: 0.9
        )
        broken.transform.columns.3.x = .nan
        XCTAssertNil(WorldOriginChange.checked(WorldOriginChange.applying(broken)))
        XCTAssertNotNil(WorldOriginChange.checked(matrix_identity_float4x4))
        // A matrix that cannot be turned round.
        XCTAssertNil(WorldOriginChange.checked(simd_float4x4(0)))
    }
}
