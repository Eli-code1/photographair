import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 122: a replay of the guide's route in a room folder read from disk (`IAM_REPLAY_ROOM`, a folder holding
/// room-geometry.json), from starts all over its floor. Nothing of any room is in the repository: without the
/// variable the test is skipped. It checks the general rules only (no wall crossed, no furniture passed through).
final class GuideRoomReplayTests: XCTestCase {
    private func geometry() throws -> RoomGeometry {
        let url = ProcessInfo.processInfo.environment["IAM_REPLAY_ROOM"].map { URL(fileURLWithPath: $0).appendingPathComponent("room-geometry.json") }
        guard let url, FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("no room folder in IAM_REPLAY_ROOM") }
        return try JSONCoding.decoder().decode(RoomGeometry.self, from: Data(contentsOf: url))
    }

    func testReplayTheRouteFromEveryStart() throws {
        let geometry = try geometry()
        let floorY = try XCTUnwrap(geometry.floorY)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let targets = MonitorPlacementTarget.targets(of: spots)
        print("replay floorY=\(floorY) patches=\(spots.patches.count) fallback=\(spots.fallback != nil) targets=\(targets.count)")
        // Task 128: the replay itself is shared with the frozen room checks (`GuideRouteReplay`).
        let replay = try XCTUnwrap(GuideRouteReplay(geometry: geometry))
        for piece in replay.pieces { print(String(format: "replay wallPiece (%.2f,%.2f)-(%.2f,%.2f)", piece.0.x, piece.0.y, piece.1.x, piece.1.y)) }
        for target in targets {
            print(String(format: "replay target (%.2f,%.2f,%.2f)", target.position.x, target.position.y, target.position.z))
            let result = try XCTUnwrap(replay.replay(to: target))
            for example in result.examples { print("replay \(example)") }
            print("replay starts=\(result.starts) faults=\(result.faults)")
            print("replay of them from outside the walls: starts=\(result.startsOutside) faults=\(result.faultsOutside)")
            // Review of task 122: from every start, no wall crossed and no chevron on a wall or on furniture.
            XCTAssertGreaterThan(result.starts, 0)
            for fault in GuideRouteReplay.failingFaults {
                XCTAssertEqual(result.count(of: fault), 0, fault)
            }
        }
    }

    /// Task 133: the model the camera screens use for this room (`CameraRoomModel`), read with the room's
    /// scan-alignment.json. A room without a scan frame offset gets its saved model to the bit, and the same green.
    func testTheCameraModelOfTheRoom() throws {
        let geometry = try geometry()
        let folder = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["IAM_REPLAY_ROOM"]))
        let data = try? Data(contentsOf: folder.appendingPathComponent(RoomArtifact.scanAlignment.fileName))
        // The room's id is in its own file; the alignment file must name the same room.
        let roomID = (try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("room.json"))) as? [String: Any])
            .flatMap { $0?["id"] as? String }.flatMap(UUID.init(uuidString:))
        let alignment = roomID.flatMap { CameraRoomModel.alignment(from: data, roomID: $0) }
        let camera = try XCTUnwrap(CameraRoomModel.inTheScanFrame(geometry, alignment: alignment))
        let offset = alignment?.scanFrameOffset
        print("replay camera model: alignmentFile=\(data != nil) readable=\(alignment != nil) measured=\(alignment?.scanFrameMeasured?.rawValue ?? "none") "
            + (offset.map { String(format: "offset turn=%.2f shift=(%.3f, %.3f)", $0.turnDegrees, $0.shiftXMeters, $0.shiftZMeters) } ?? "offset=none"))
        guard offset == nil else { return }
        XCTAssertEqual(camera, geometry)
        XCTAssertEqual(try JSONCoding.encoder().encode(camera), try JSONCoding.encoder().encode(geometry))
        XCTAssertEqual(MonitorPlacementSpots.find(geometry: camera, vents: []), MonitorPlacementSpots.find(geometry: geometry, vents: []))
        print("replay camera model: unchanged")
    }

    /// Every top the zone rule looks at: its grid points' checks, so it shows why no patch passed.
    func testReplayTheTops() throws {
        let geometry = try geometry()
        let floorY = try XCTUnwrap(geometry.floorY)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        for object in geometry.objects {
            let size = simd_abs(object.dimensions.simd)
            let top = object.transform.position.y + size.y / 2 - floorY
            let points = MonitorPlacementSpots.gridPoints(on: object)
            var verdicts: [String: Int] = [:]
            var bestSeat = Double.infinity, bestOpening = Double.infinity
            for point in points {
                let check = MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: [])
                switch check.verdict {
                case .fine: verdicts["fine", default: 0] += 1
                case .advice(let advice): verdicts[advice.map(\.rawValue).joined(separator: "+"), default: 0] += 1
                default: verdicts["other", default: 0] += 1
                }
                bestSeat = min(bestSeat, check.nearestSeatOrBedMeters ?? .infinity)
                bestOpening = min(bestOpening, check.nearestWindowOrDoorMeters ?? .infinity)
            }
            print(String(format: "replay top %@ size %.2f x %.2f top=%.2f isTop=%@ points=%d farthestFromSeats<=%.2f farthestFromOpenings<=%.2f",
                         MonitorPlacementCheck.seatCategory(of: object), size.x, size.z, top, MonitorPlacementSpots.isTop(object) ? "yes" : "no",
                         points.count, points.isEmpty ? 0 : bestSeat, points.isEmpty ? 0 : bestOpening) + " verdicts=\(verdicts)")
            if !points.isEmpty {
                let far = points.map { point -> (Double, Double) in
                    let check = MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: [])
                    return (check.nearestSeatOrBedMeters ?? .infinity, check.nearestWindowOrDoorMeters ?? .infinity)
                }
                print(String(format: "replay top   most room from seats %.2f m, from openings %.2f m", far.map(\.0).max() ?? 0, far.map(\.1).max() ?? 0))
            }
        }
        if let marked = spots.fallback {
            let on = geometry.objects.first { $0.id == marked.objectID }.map { MonitorPlacementCheck.seatCategory(of: $0) } ?? "floor"
            print(String(format: "replay fallback on %@ at %.2f above the floor, verdict ", on, marked.position.y - floorY) + "\(marked.check.verdict)")
        }
        print("replay patches=\(spots.patches.count)")
    }
}
