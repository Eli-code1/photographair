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
        let pieces = SensorSpotGuide.wallPieces(in: geometry)
        for piece in pieces { print(String(format: "replay wallPiece (%.2f,%.2f)-(%.2f,%.2f)", piece.0.x, piece.0.y, piece.1.x, piece.1.y)) }
        for target in targets {
            let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: target.position, targetObjectID: target.objectID))
            let others = SensorSpotGuide.footprints(in: geometry, floorY: floorY, except: target.objectID)
            print(String(format: "replay target (%.2f,%.2f,%.2f)", target.position.x, target.position.y, target.position.z))
            var counts: [String: Int] = [:]
            var starts = 0
            // Review of task 122: the starts cover the room's own walls, every 20 cm.
            let corners = pieces.flatMap { [$0.0, $0.1] }
            let low = corners.reduce(SIMD2<Float>(repeating: .infinity)) { simd_min($0, $1) }
            let high = corners.reduce(SIMD2<Float>(repeating: -.infinity)) { simd_max($0, $1) }
            for x in stride(from: low.x, through: high.x, by: 0.2) {
                for z in stride(from: low.y, through: high.y, by: 0.2) {
                    let person = SIMD3<Float>(x, floorY + 1.3, z)
                    guard let way = guide.way(from: person) else { continue }
                    starts += 1
                    let strip = guide.stripPoints(for: way)
                    let rounded = GuideRibbon.rounded(strip)
                    func crossings(_ points: [SIMD3<Float>]) -> [Int] {
                        zip(points, points.dropFirst()).enumerated().compactMap { index, pair in
                            pieces.contains { SensorSpotGuide.segmentsCross(SIMD2(pair.0.x, pair.0.z), SIMD2(pair.1.x, pair.1.z), $0.0, $0.1) } ? index : nil
                        }
                    }
                    func throughFurniture(_ points: [SIMD3<Float>]) -> Bool {
                        zip(points, points.dropFirst()).contains { a, b in
                            (0...20).contains { step in
                                let p = a + (b - a) * (Float(step) / 20)
                                return others.contains { $0.distance(to: SIMD2(p.x, p.z)) <= 0 }
                            }
                        }
                    }
                    var why: [String] = []
                    let wayCross = crossings(way.points)
                    if !wayCross.isEmpty { why.append("wayCrossesWall@\(wayCross)") }
                    if crossings(strip).count > wayCross.count { why.append("stepCrossesWall") }
                    if crossings(rounded).count > 0, wayCross.isEmpty { why.append("roundedCrossesWall") }
                    if throughFurniture(way.points) { why.append("wayThroughFurniture") }
                    if throughFurniture(strip), !throughFurniture(way.points) { why.append("stepThroughFurniture") }
                    if throughFurniture(rounded), !throughFurniture(strip) { why.append("roundedThroughFurniture") }
                    // What is drawn: the whole chevrons from just ahead of the feet, none on a blocked part.
                    let trail = GuideChevronTrail(points: strip, blocked: guide.chevronBlockedMeters(along: strip))
                    let drawn = SensorSpotWay(points: trail.points, chevrons: [])
                    let from = GuideRibbon.startMeters(progressMeters: drawn.progress(of: person).meters, totalMeters: drawn.lengthMeters)
                    var nearFurniture = false, nearWall = false
                    for seconds in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5] {
                        for chevron in trail.chevrons(fromMeters: from, toMeters: trail.totalMeters, atSeconds: seconds) {
                            let along = SIMD2(chevron.heading.x, chevron.heading.z), across = SIMD2(-along.y, along.x)
                            let middle = SIMD2(chevron.center.x, chevron.center.z)
                            for a: Float in [-1, -0.5, 0, 0.5, 1] {
                                for b: Float in [-1, -0.5, 0, 0.5, 1] {
                                    let p = middle + along * (a * GuideChevronTrail.lengthMeters / 2) + across * (b * GuideChevronTrail.widthMeters / 2)
                                    if others.contains(where: { $0.distance(to: p) <= 0 }) { nearFurniture = true }
                                    if pieces.contains(where: { SensorSpotGuide.distance(p, toSegment: $0) < 0.005 }) { nearWall = true }
                                }
                            }
                        }
                    }
                    if way.isStraightLine { why.append("straightLine") }
                    if let end = way.points.last, simd_distance(SIMD2(end.x, end.z), SIMD2(target.position.x, target.position.z)) > 1.2 {
                        why.append("endsFarFromTheSpot")
                    }
                    if nearFurniture { why.append("drawnOverFurniture") }
                    if nearWall { why.append("drawnOverAWall") }
                    for reason in why { counts[reason, default: 0] += 1 }
                    if !why.isEmpty, (counts[why[0]] ?? 0) <= 4 {
                        let line = way.points.map { String(format: "(%.2f,%.2f)", $0.x, $0.z) }.joined(separator: " ")
                        print("replay start (\(String(format: "%.1f,%.1f", x, z))) \(why) door=\(way.startsAtADoor) way: \(line)")
                    }
                }
            }
            print("replay starts=\(starts) faults=\(counts)")
            // Review of task 122: from every start, no wall crossed and no chevron on a wall or on furniture.
            XCTAssertGreaterThan(starts, 0)
            for fault in ["wayCrossesWall", "stepCrossesWall", "roundedCrossesWall", "drawnOverFurniture", "drawnOverAWall"] {
                XCTAssertEqual(counts.filter { $0.key.hasPrefix(fault) }.values.reduce(0, +), 0, fault)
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
