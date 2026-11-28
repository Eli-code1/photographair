import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 127 (A2): the visit's offline numbers on a room folder read from disk (`IAM_REPLAY_ROOM`, a folder holding
/// room-geometry.json) and what a position check measured on a visit (`IAM_REPLAY_CHECK`, "shiftX,shiftY,shiftZ;turn
/// degrees;middleX,middleY,middleZ" as the recorder's "position check estimate" line has them). Nothing of any room
/// is in the repository: without both variables the test is skipped. It prints the error left at the spot, and how
/// much of the green would still lie on its top if the measured turn was real, either way round.
final class CO2GuideMeasuresReplayTests: XCTestCase {
    private func inputs() throws -> (RoomGeometry, shift: SIMD3<Float>, turn: Float, middle: SIMD3<Float>) {
        let environment = ProcessInfo.processInfo.environment
        let url = environment["IAM_REPLAY_ROOM"].map { URL(fileURLWithPath: $0).appendingPathComponent("room-geometry.json") }
        guard let url, FileManager.default.fileExists(atPath: url.path), let check = environment["IAM_REPLAY_CHECK"] else {
            throw XCTSkip("no room folder in IAM_REPLAY_ROOM or no check numbers in IAM_REPLAY_CHECK")
        }
        let parts = check.split(separator: ";").map { $0.split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) } }
        guard parts.count == 3, parts[0].count == 3, parts[1].count == 1, parts[2].count == 3 else {
            XCTFail("IAM_REPLAY_CHECK is not shiftX,shiftY,shiftZ;turn;middleX,middleY,middleZ")
            throw CocoaError(.formatting)
        }
        let geometry = try JSONCoding.decoder().decode(RoomGeometry.self, from: Data(contentsOf: url))
        return (geometry, SIMD3(parts[0][0], parts[0][1], parts[0][2]), parts[1][0], SIMD3(parts[2][0], parts[2][1], parts[2][2]))
    }

    func testTheVisitsNumbersOnAFrozenRoom() throws {
        let (geometry, shift, turn, middle) = try inputs()
        let floorY = try XCTUnwrap(geometry.floorY)
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        let targets = MonitorPlacementTarget.targets(of: zones.spots)
        let target = try XCTUnwrap(targets.first, "the room has a spot")
        let index = try XCTUnwrap(target.patchIndex, "the spot is on a patch")
        let patch = zones.spots.patches[index]
        let top = try XCTUnwrap(geometry.objects.first { $0.id == target.objectID })
        let footprint = try XCTUnwrap(SensorSpotGuide.footprint(of: top))
        let size = simd_abs(top.dimensions.simd)
        print(String(format: "replay127 target on %@ %.2f x %.2f m, %.2f m up, patch area %.2f m2, room round the spot %.3f m, spot (%.2f, %.2f, %.2f)",
                     MonitorPlacementCheck.seatCategory(of: top), size.x, size.z, target.position.y - floorY, patch.areaSquareMeters,
                     target.roomMeters, target.position.x, target.position.y, target.position.z))

        var correction = FrameCorrection(transform: matrix_identity_float4x4, yawDegrees: 0, shift: shift, matchedWallSamples: 0,
                                         residualMeters: 0, shareWithinResidualLimit: 1)
        correction.turnLeftOut = true
        correction.measuredTurnDegrees = turn
        correction.middle = middle
        let error = try XCTUnwrap(SpotErrorAtTheSpot.at(target.position, estimate: .correction(correction), samplesMiddle: nil))
        print("replay127 " + error.recordLine)

        // The green as drawn, and where the real top would lie under it if the turn (and the shift) were real: each grid
        // point moved by the turn about the check's middle and by the shift, then probed on the scan's box of the top.
        let points = GreenSupport.gridPoints(of: patch.rectangles)
        XCTAssertFalse(points.isEmpty)
        for sign: Float in [1, -1] {
            let rotation = simd_quatf(angle: sign * turn * .pi / 180, axis: SIMD3(0, 1, 0))
            let hits: [SIMD3<Float>?] = points.map { point in
                let moved = rotation.act(point - middle) + middle + sign * shift
                return footprint.distance(to: SIMD2(moved.x, moved.z)) <= 1e-4 ? SIMD3(point.x, point.y, point.z) : SIMD3(point.x, floorY, point.z)
            }
            let result = GreenSupport.judge(points: points, hits: hits)
            let movedSpot = rotation.act(target.position - middle) + middle + sign * shift - target.position
            print(String(format: "replay127 the spot would move %.3f m along the top's width and %.3f m along its depth",
                         simd_dot(movedSpot, simd_normalize(footprint.axisX3)), simd_dot(movedSpot, simd_normalize(footprint.axisZ3))))
            print(String(format: "replay127 if the turn of %+.2f degrees was real: greenSupport=%.2f (%d of %d) overhang=%@",
                         sign * turn, result.share, result.supported, result.probed,
                         result.overhangMeters.map { String(format: "%.2fm", $0) } ?? "all"))
        }
        let unmoved = GreenSupport.judge(points: points, hits: points.map { point in
            footprint.distance(to: SIMD2(point.x, point.z)) <= 1e-4 ? point : SIMD3(point.x, floorY, point.z)
        })
        XCTAssertEqual(unmoved.share, 1, "with no error the green lies on its box")
        for rectangle in patch.rectangles {
            print(String(format: "replay127 green rectangle %.2f wide (along the top) x %.2f deep", rectangle.width, rectangle.depth))
        }
    }
}

private extension SensorSpotGuide.Footprint {
    var axisX3: SIMD3<Float> { SIMD3(axisX.x, 0, axisX.y) }
    var axisZ3: SIMD3<Float> { SIMD3(axisZ.x, 0, axisZ.y) }
}
