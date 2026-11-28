import Foundation
import simd
@testable import IndoorAirMapperCore

/// Task 128: the offline checks C1 to C5 of the AR testing plan (section 6), run on frozen copies of rooms for every
/// build, so the placement can be compared with numbers from build to build. `FrozenRoomChecksTests` runs them on a
/// folder of room folders (`IAM_FROZEN_ROOMS`); `FrozenRoomCheckRulesTests` tests them on made-up rooms. Nothing of
/// any real room is in the repository, and printed lines name rooms by letter only (Room A, B and on, by folder name).
enum FrozenRoomChecks {
    // MARK: - The rooms

    struct Room {
        var folderName: String
        var label: String
        var geometry: RoomGeometry?
        /// Why the room is not checked; nil when it is.
        var skipReason: String?
        /// RoomPlan's confidence per box, from captured-room.json; nil without that file.
        var confidences: [UUID: String]?
        /// The measured points of level surfaces (level-points.json, task 129); nil without that file.
        var levelPoints: [SIMD3<Float>]?
        /// Review 2, m3: the grid the points were written on (`gridMeters`), when the file says.
        var levelPointsGridMeters: Float?
        var hasLevelPointsFile = false
        /// Review 1 of task 128, I2: why level-points.json couldn't be read; C5 fails on it.
        var levelPointsError: String?
        /// The scan's own frame against its room model, from scan-alignment.json (task 118); nil when the two agree,
        /// the measurement was weak, or the file is older.
        var scanFrameOffset: ScanFrameOffset?
    }

    /// The rooms of `folder`, one per sub folder, in the order of their names.
    static func rooms(in folder: URL) throws -> [Room] {
        let manager = FileManager.default
        let names = try manager.contentsOfDirectory(atPath: folder.path).filter { name in
            var isFolder: ObjCBool = false
            return !name.hasPrefix(".") && manager.fileExists(atPath: folder.appendingPathComponent(name).path, isDirectory: &isFolder) && isFolder.boolValue
        }.sorted()
        return names.enumerated().map { index, name in
            let roomFolder = folder.appendingPathComponent(name)
            func data(_ file: String) -> Data? { try? Data(contentsOf: roomFolder.appendingPathComponent(file)) }
            var room = Room(folderName: name, label: label(index))
            if let geometryData = data("room-geometry.json") {
                if let geometry = try? JSONCoding.decoder().decode(RoomGeometry.self, from: geometryData) {
                    room.geometry = geometry
                    room.skipReason = skipReason(geometry)
                } else {
                    room.skipReason = "room-geometry.json unreadable"
                }
            } else {
                room.skipReason = skipReason(nil)
            }
            room.confidences = data("captured-room.json").flatMap { try? confidences(fromCapturedRoom: $0) }
            room.scanFrameOffset = data("scan-alignment.json")
                .flatMap { try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: $0) }?.scanFrameOffset
            if let points = data("level-points.json") {
                room.hasLevelPointsFile = true
                do {
                    let file = try levelPointsFile(from: points)
                    room.levelPoints = file.points
                    room.levelPointsGridMeters = file.gridMeters
                } catch let error as LevelPointsError {
                    room.levelPointsError = error.words
                } catch {
                    room.levelPointsError = "level-points.json isn't the agreed JSON"
                }
            }
            return room
        }
    }

    /// "Room A" for the first folder, "Room Z" for the 26th, then "Room AA".
    static func label(_ index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var name = ""
        var rest = index
        repeat {
            name = String(letters[rest % 26]) + name
            rest = rest / 26 - 1
        } while rest >= 0
        return "Room " + name
    }

    /// The brief: a room with fewer than 4 walls or no floor (the tiny self test stubs) is not checked.
    static func skipReason(_ geometry: RoomGeometry?) -> String? {
        guard let geometry else { return "no room-geometry.json" }
        let walls = geometry.surfaces.filter { $0.kind == .wall }.count
        if walls < 4 { return walls == 1 ? "1 wall" : "\(walls) walls" }
        if !geometry.surfaces.contains(where: { $0.kind == .floor }) || geometry.floorY == nil { return "no floor" }
        return nil
    }

    /// RoomPlan's confidence per object in Apple's captured-room.json (`"confidence":{"low":{}}`).
    static func confidences(fromCapturedRoom data: Data) throws -> [UUID: String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let objects = root["objects"] as? [[String: Any]] else { return [:] }
        var result: [UUID: String] = [:]
        for object in objects {
            guard let id = (object["identifier"] as? String).flatMap(UUID.init(uuidString:)),
                  let confidence = (object["confidence"] as? [String: Any])?.keys.first else { continue }
            result[id] = confidence
        }
        return result
    }

    // MARK: - The chosen spot

    struct Choice {
        var spots: MonitorPlacementSpots
        var targets: [MonitorPlacementTarget]
        /// Where the guide leads first: the best patch, or the marked spot.
        var target: MonitorPlacementTarget? { targets.first }
    }

    static func choice(in geometry: RoomGeometry) -> Choice {
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        return Choice(spots: spots, targets: MonitorPlacementTarget.targets(of: spots))
    }

    /// The green the target lies on: its patch's rectangles, or the marked spot's square. Empty on the floor.
    static func green(of target: MonitorPlacementTarget, in spots: MonitorPlacementSpots) -> [MonitorPlacementPatch.Rectangle] {
        if let index = target.patchIndex {
            return spots.patches.indices.contains(index) ? spots.patches[index].rectangles : []
        }
        guard let fallback = spots.fallback, !fallback.isOnTheFloor else { return [] }
        return [fallback.rectangle]
    }

    static func category(of id: UUID?, in geometry: RoomGeometry) -> String {
        guard let id, let object = geometry.objects.first(where: { $0.id == id }) else { return "floor" }
        return MonitorPlacementCheck.seatCategory(of: object)
    }

    // MARK: - C1, the arrows replay

    struct SpotArrows {
        /// The spot's place in the guide's order, from 1.
        var number: Int
        /// Nil when the guide can't be made for this spot.
        var result: GuideRouteReplay.Result?
    }

    struct Arrows {
        var spots: [SpotArrows]

        /// Review 1 of task 128, I3: what fails C1, spot by spot: a guide that can't be made, a spot no start reaches,
        /// and a wall crossed or a chevron on a wall or furniture.
        var failures: [String] {
            spots.flatMap { spot -> [String] in
                guard let result = spot.result else { return ["spot \(spot.number): the guide can't be made"] }
                var lines: [String] = []
                if result.starts == 0 { lines.append("spot \(spot.number): no start reaches it") }
                if result.failingCount > 0 { lines.append("spot \(spot.number): \(result.failingCount) starts with a wall crossed or a chevron on a wall or furniture") }
                return lines
            }
        }
    }

    /// The arrows replay to every spot of the room, in the guide's order.
    static func arrows(in geometry: RoomGeometry, choice: Choice) -> Arrows {
        let replay = GuideRouteReplay(geometry: geometry)
        return Arrows(spots: choice.targets.enumerated().map { index, target in
            SpotArrows(number: index + 1, result: replay?.replay(to: target))
        })
    }

    // MARK: - C2, the spot's error budget

    /// What the come back can add on a later visit: the saved map can land about 10 cm off (AR-SESSION-RULES.md).
    static let comeBackMeters: Float = 0.10

    /// The scan's own limit at that distance from where the scan began ("Position accuracy": 3 cm plus the distance
    /// times the tangent of 0.5 degrees) plus the come back.
    static func budgetMeters(distanceFromOriginMeters distance: Float) -> Float {
        WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: distance) + comeBackMeters
    }

    enum Verdict: String, Comparable {
        /// The green's middle, moved by the whole budget, still lies on the green.
        case onTheGreen
        /// It leaves the green but stays on the top.
        case offTheGreen
        /// It leaves the top: the sensor stood where the green shows would fall off.
        case offTheTop

        private var rank: Int { self == .onTheGreen ? 0 : self == .offTheGreen ? 1 : 2 }
        static func < (lhs: Verdict, rhs: Verdict) -> Bool { lhs.rank < rhs.rank }

        var words: String {
            switch self {
            case .onTheGreen: return "on the green"
            case .offTheGreen: return "off the green but on the top"
            case .offTheTop: return "OFF THE TOP"
            }
        }
    }

    struct Budget {
        /// Seen from above, from where the scan began (the origin of the scan's frame).
        var distanceFromOriginMeters: Float
        /// The green through the spot along the top's two sides: the narrower way is its depth.
        var greenDepthMeters: Float
        var greenWidthMeters: Float
        /// From the spot to the green's nearest edge, and to the top's nearest edge, square along the top.
        var greenRoomMeters: Float
        var topRoomMeters: Float
        var budgetMeters: Float
        var confidence: String
        var verdict: Verdict { budgetMeters <= greenRoomMeters ? .onTheGreen : budgetMeters <= topRoomMeters ? .offTheGreen : .offTheTop }
    }

    /// The budget of a spot on a top; nil for a spot on the floor.
    static func budget(of target: MonitorPlacementTarget, in spots: MonitorPlacementSpots, geometry: RoomGeometry,
                       confidences: [UUID: String]? = nil) -> Budget? {
        let rectangles = green(of: target, in: spots)
        guard let id = target.objectID, !rectangles.isEmpty, let top = geometry.objects.first(where: { $0.id == id }) else { return nil }
        let matrix = top.transform.simdMatrix
        guard abs(matrix.determinant) > 1e-9 else { return nil }
        let alongX = MonitorPlacementTarget.level(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z))
        let alongZ = MonitorPlacementTarget.level(SIMD3(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z))
        let spot = target.position
        func onGreen(_ point: SIMD3<Float>) -> Bool { rectangles.contains { $0.contains(point) } }
        /// How far the green reaches from the spot in `direction`, to the millimetre.
        func reach(_ direction: SIMD3<Float>) -> Float {
            guard onGreen(spot) else { return 0 }
            var inside: Float = 0
            var step: Float = 0.005
            while step > 0.0005 {
                if inside + step < 20, onGreen(spot + direction * (inside + step)) { inside += step } else { step /= 2 }
            }
            return inside
        }
        let reaches = [reach(alongX), reach(-alongX), reach(alongZ), reach(-alongZ)]
        let spanX = reaches[0] + reaches[1], spanZ = reaches[2] + reaches[3]
        // Review 1, M1: the room to the green's edge in every direction, from the green's own edges, so a notch or a hole
        // the four rays run past still counts. The rays give the depth and the width.
        let edges = greenEdges(of: target, in: spots)
        let flat = SIMD2(spot.x, spot.z)
        let greenRoom = edges.isEmpty ? (reaches.min() ?? 0)
            : edges.map { SensorSpotGuide.distance(flat, toSegment: $0) }.min() ?? 0
        let local = matrix.inverse * SIMD4<Float>(spot, 1)
        let half = simd_abs(top.dimensions.simd) / 2
        let distance = simd_length(SIMD2(spot.x, spot.z))
        return Budget(distanceFromOriginMeters: distance, greenDepthMeters: min(spanX, spanZ), greenWidthMeters: max(spanX, spanZ),
                      greenRoomMeters: onGreen(spot) ? greenRoom : 0, topRoomMeters: max(0, min(half.x - abs(local.x), half.z - abs(local.z))),
                      budgetMeters: budgetMeters(distanceFromOriginMeters: distance),
                      confidence: confidences?[id] ?? top.confidence.rawValue)
    }

    /// The green's edges seen from above: its patch's outline (cut at the edge margin), or the marked spot's square.
    static func greenEdges(of target: MonitorPlacementTarget, in spots: MonitorPlacementSpots) -> [(SIMD2<Float>, SIMD2<Float>)] {
        var loops: [[SIMD3<Float>]] = []
        if let index = target.patchIndex, spots.patches.indices.contains(index) {
            loops = spots.patches[index].outline
        } else if let fallback = spots.fallback, !fallback.isOnTheFloor {
            let rectangle = fallback.rectangle, matrix = rectangle.transform.simdMatrix
            loops = [[(-1, -1), (-1, 1), (1, 1), (1, -1)].map { a, b in
                let world = matrix * SIMD4<Float>(Float(a) * rectangle.width / 2, 0, Float(b) * rectangle.depth / 2, 1)
                return SIMD3(world.x, world.y, world.z)
            }]
        }
        return loops.filter { $0.count >= 2 }.flatMap { loop in
            loop.indices.map { (SIMD2(loop[$0].x, loop[$0].z), SIMD2(loop[($0 + 1) % loop.count].x, loop[($0 + 1) % loop.count].z)) }
        }
    }

    struct BetterTop {
        var target: MonitorPlacementTarget
        var budget: Budget
        var isNearer: Bool
        var isWider: Bool
    }

    /// When the chosen spot's green doesn't hold the budget: another top's spot, nearer the scan's start or with a
    /// deeper green, that holds it better. The one with the most to spare; nil when there is none.
    static func betterTop(than chosen: MonitorPlacementTarget, choice: Choice, geometry: RoomGeometry,
                          confidences: [UUID: String]? = nil) -> BetterTop? {
        guard let own = budget(of: chosen, in: choice.spots, geometry: geometry, confidences: confidences), own.verdict != .onTheGreen else { return nil }
        let options: [BetterTop] = choice.targets.compactMap { other in
            guard other.objectID != chosen.objectID,
                  let budget = budget(of: other, in: choice.spots, geometry: geometry, confidences: confidences),
                  budget.verdict < own.verdict else { return nil }
            let nearer = budget.distanceFromOriginMeters < own.distanceFromOriginMeters
            let wider = budget.greenDepthMeters > own.greenDepthMeters
            guard nearer || wider else { return nil }
            return BetterTop(target: other, budget: budget, isNearer: nearer, isWider: wider)
        }
        return options.max { ($0.budget.greenRoomMeters - $0.budget.budgetMeters) < ($1.budget.greenRoomMeters - $1.budget.budgetMeters) }
    }

    // MARK: - C3, robustness against box error

    /// One way every box could be off: moved and turned about its own middle (positive turns go counter-clockwise
    /// seen from above).
    struct Variant: Equatable {
        var shift: SIMD3<Float>
        var turnDegrees: Float

        var name: String {
            var parts: [String] = []
            for (axis, value) in [("x", shift.x), ("y", shift.y), ("z", shift.z)] where value != 0 {
                parts.append(String(format: "%@%@%.0f cm", axis, value > 0 ? "+" : "-", abs(value) * 100))
            }
            if turnDegrees != 0 { parts.append(String(format: "turn %@%.0f deg", turnDegrees > 0 ? "+" : "-", abs(turnDegrees))) }
            return parts.joined(separator: " ")
        }
    }

    static let boxShiftMeters: Float = 0.05
    /// A move that leaves less than this share of the green over its moved top is reported.
    static let greenShareToReport = 0.95
    static let boxTurnDegrees: Float = 2

    /// Every box 5 cm along each of the six directions, with no turn and with either 2 degree turn, and either turn
    /// alone: 20 ways.
    static let variants: [Variant] = {
        let s = boxShiftMeters, t = boxTurnDegrees
        let shifts: [SIMD3<Float>] = [SIMD3(s, 0, 0), SIMD3(-s, 0, 0), SIMD3(0, 0, s), SIMD3(0, 0, -s), SIMD3(0, s, 0), SIMD3(0, -s, 0)]
        return shifts.flatMap { shift in [0, t, -t].map { Variant(shift: shift, turnDegrees: $0) } }
            + [Variant(shift: .zero, turnDegrees: t), Variant(shift: .zero, turnDegrees: -t)]
    }()

    /// The room with every box moved, or only the box `only` (review 1, M5: RoomPlan's error is one per box); walls,
    /// doors, windows and the floor stay.
    static func moved(_ geometry: RoomGeometry, by variant: Variant, only: UUID? = nil) -> RoomGeometry {
        var moved = geometry
        moved.objects = geometry.objects.map { object in
            guard only == nil || object.id == only else { return object }
            var object = object
            var matrix = object.transform.rotatedAboutWorldY(radians: variant.turnDegrees * .pi / 180).simdMatrix
            matrix.columns.3 += SIMD4(variant.shift, 0)
            if let transform = try? SpatialTransform(validating: matrix) { object.transform = transform }
            return object
        }
        return moved
    }

    struct Robustness {
        var variant: Variant
        /// Only the chosen top moved, the rest of the room as scanned; else every box moved together.
        var alone = false
        /// The spot choice on the moved boxes picks the same top.
        var sameTop: Bool
        var chosenTopID: UUID?
        /// The share of the green drawn on the boxes as scanned that lies over its moved top, seen from above.
        var greenShareOnTheMovedTop: Double
        /// The sensor stood at the spot as scanned still stands wholly on the moved top.
        var sensorOnTheMovedTop: Bool
    }

    /// Every variant's answer for the chosen spot, every box moved together and then the chosen top alone; empty when
    /// the spot is on the floor or there is none.
    static func robustness(geometry: RoomGeometry, choice: Choice) -> [Robustness] {
        guard let target = choice.target, let id = target.objectID else { return [] }
        let rectangles = green(of: target, in: choice.spots)
        return [false, true].flatMap { alone in variants.compactMap { variant -> Robustness? in
            let room = moved(geometry, by: variant, only: alone ? id : nil)
            guard let top = room.objects.first(where: { $0.id == id }) else { return nil }
            let again = self.choice(in: room).target
            let sensor = SensorGhost.corners(at: target.position, alongX: target.alongX)
            return Robustness(variant: variant, alone: alone, sameTop: again?.objectID == id, chosenTopID: again?.objectID,
                              greenShareOnTheMovedTop: share(of: rectangles, over: top),
                              sensorOnTheMovedTop: sensor.allSatisfy { isOver(top, $0) })
        } }
    }

    /// Seen from above, the point lies over the box.
    static func isOver(_ object: RoomObject, _ point: SIMD3<Float>) -> Bool {
        let matrix = object.transform.simdMatrix
        guard abs(matrix.determinant) > 1e-9 else { return false }
        let local = matrix.inverse * SIMD4<Float>(point.x, object.transform.position.y, point.z, 1)
        let half = simd_abs(object.dimensions.simd) / 2 + SIMD3(repeating: 1e-5)
        return abs(local.x) <= half.x && abs(local.z) <= half.z
    }

    /// The share of the rectangles' area over the box, from 1 cm cells.
    static func share(of rectangles: [MonitorPlacementPatch.Rectangle], over object: RoomObject) -> Double {
        var inside = 0.0, all = 0.0
        for rectangle in rectangles {
            forEachCell(of: rectangle, spacing: 0.01) { middle, area in
                all += area
                if isOver(object, middle) { inside += area }
            }
        }
        return all > 0 ? inside / all : 0
    }

    /// The middles and areas of equal cells no wider than `spacing` that tile the rectangle.
    static func forEachCell(of rectangle: MonitorPlacementPatch.Rectangle, spacing: Float, _ body: (SIMD3<Float>, Double) -> Void) {
        let matrix = rectangle.transform.simdMatrix
        let xs = MonitorPlacementSpots.cellMiddles(across: rectangle.width, spacing: spacing)
        let zs = MonitorPlacementSpots.cellMiddles(across: rectangle.depth, spacing: spacing)
        guard !xs.isEmpty, !zs.isEmpty else { return }
        let area = Double(rectangle.width / Float(xs.count)) * Double(rectangle.depth / Float(zs.count))
        for x in xs {
            for z in zs {
                let world = matrix * SIMD4<Float>(x, 0, z, 1)
                body(SIMD3(world.x, world.y, world.z), area)
            }
        }
    }

    // MARK: - C4, the same answer as last build

    struct RoomResult: Codable, Equatable {
        /// The chosen spot's top (its RoomPlan identifier) and category; nil and "floor" on the floor.
        var spotTop: String?
        var spotCategory: String?
        var spotX: Float
        var spotY: Float
        var spotZ: Float
        /// The guide's route from where the scan began (the iPad 1.3 m up); nil when it gives none from there.
        var routeFromOriginMeters: Float?
        /// The route's mean length from the replay's starts all over the room.
        var meanRouteMeters: Float?
        var chosenPatchAreaSquareMeters: Double
        var greenAreaSquareMeters: Double
        var patches: Int
    }

    struct ResultsFile: Codable, Equatable {
        var version = 1
        var savedAt: String
        /// What was checked, for example the commit.
        var label: String
        /// By room folder name (the file stays in the owner's folder, outside the repository).
        var rooms: [String: RoomResult]
    }

    static let resultsPrefix = "frozen-room-checks-"

    static func roomResult(geometry: RoomGeometry, choice: Choice, meanRouteMeters: Float? = nil) -> RoomResult? {
        guard let target = choice.target, let floorY = geometry.floorY else { return nil }
        let start = SIMD3<Float>(0, floorY + GuideRouteReplay.personHeightMeters, 0)
        let route = SensorSpotGuide(geometry: geometry, target: target.position, targetObjectID: target.objectID)?.way(from: start)
        return RoomResult(spotTop: target.objectID?.uuidString, spotCategory: category(of: target.objectID, in: geometry),
                          spotX: target.position.x, spotY: target.position.y, spotZ: target.position.z,
                          routeFromOriginMeters: route?.lengthMeters, meanRouteMeters: meanRouteMeters,
                          chosenPatchAreaSquareMeters: target.areaSquareMeters,
                          greenAreaSquareMeters: choice.spots.patches.reduce(0) { $0 + $1.areaSquareMeters },
                          patches: choice.spots.patches.count)
    }

    @discardableResult
    static func write(_ file: ResultsFile, to folder: URL, stamp: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(resultsPrefix)\(stamp).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Review 1, M7: an earlier result is never replaced.
        try encoder.encode(file).write(to: url, options: .withoutOverwriting)
        return url
    }

    static func read(_ url: URL) throws -> ResultsFile {
        try JSONDecoder().decode(ResultsFile.self, from: Data(contentsOf: url))
    }

    /// The time stamp of a results file: its name without the prefix and ".json".
    static func stamp(of name: String) -> String? {
        guard name.hasPrefix(resultsPrefix), name.hasSuffix(".json") else { return nil }
        return String(name.dropFirst(resultsPrefix.count).dropLast(".json".count))
    }

    /// A results file's stamp, UTC to the millisecond, so two runs never share one.
    static func stamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: date)
    }

    /// The newest results file in `folder` written before `url`: stamps sort by time, also against the first run's
    /// stamps, which stop at the second.
    static func newestEarlier(in folder: URL, than url: URL) -> URL? {
        guard let own = stamp(of: url.lastPathComponent) else { return nil }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in stamp(of: name).map { (name, $0) } }
            .filter { $0.1 < own }.max { $0.1 < $1.1 }.map { folder.appendingPathComponent($0.0) }
    }

    /// A spot moved this far, a route this much, or a green this much counts as a change.
    static let spotChangeMeters: Float = 0.01
    static let routeChangeMeters: Float = 0.05
    static let areaChangeSquareMeters = 0.001

    /// Plain lines for what changed from `old` to `new`, room by room in the order of their labels. Empty when
    /// nothing did. `labels` holds every room folder of this run, checked or not. Review 1, I1: a folder name is never
    /// printed; a room of the earlier file whose folder is gone is "a room no longer in the folder".
    /// Review 2, m1: `skipReasons` holds why each folder of this run was skipped; a folder with a letter and no reason
    /// was checked, so a missing result means it has no spot this time.
    static func changes(from old: ResultsFile, to new: ResultsFile, labels: [String: String],
                        skipReasons: [String: String] = [:]) -> [String] {
        let keys = Set(old.rooms.keys).union(new.rooms.keys)
        let gone = keys.filter { labels[$0] == nil }.sorted()
        func name(_ key: String) -> String {
            if let label = labels[key] { return label }
            let number = (gone.firstIndex(of: key) ?? 0) + 1
            return gone.count == 1 ? "A room no longer in the folder" : "A room no longer in the folder (\(number) of \(gone.count))"
        }
        let ordered = keys.sorted { lhs, rhs in
            switch (labels[lhs], labels[rhs]) {
            case let (l?, r?): return (l.count, l) < (r.count, r)
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (gone.firstIndex(of: lhs) ?? 0) < (gone.firstIndex(of: rhs) ?? 0)
            }
        }
        var lines: [String] = []
        func centimetres(_ meters: Float) -> Int { Int((abs(meters) * 100).rounded()) }
        for key in ordered {
            let label = name(key)
            func place(_ result: RoomResult) -> String { result.spotTop == nil ? "the floor" : "a \(result.spotCategory ?? "top")" }
            guard let now = new.rooms[key] else {
                if labels[key] == nil {
                    lines.append("\(label): no result this time")
                } else if let reason = skipReasons[key] {
                    lines.append("\(label): not checked this run (\(reason))")
                } else {
                    lines.append("\(label): checked, no spot this time" + (old.rooms[key].map { ", was on \(place($0))" } ?? ""))
                }
                continue
            }
            guard let was = old.rooms[key] else { lines.append("\(label): new room, no earlier result"); continue }
            if now.spotTop != was.spotTop {
                lines.append("\(label): spot moved from \(place(was)) to \(place(now))")
            } else {
                let moved = simd_distance(SIMD3(now.spotX, now.spotY, now.spotZ), SIMD3(was.spotX, was.spotY, was.spotZ))
                if moved > spotChangeMeters { lines.append("\(label): spot moved \(centimetres(moved)) cm on the same top") }
            }
            if now.patches != was.patches { lines.append("\(label): \(now.patches) patches, were \(was.patches)") }
            for (what, a, b) in [("route from the scan's start", was.routeFromOriginMeters, now.routeFromOriginMeters),
                                 ("mean route", was.meanRouteMeters, now.meanRouteMeters)] {
                switch (a, b) {
                case let (a?, b?) where abs(b - a) > routeChangeMeters:
                    lines.append("\(label): \(what) \(centimetres(b - a)) cm \(b > a ? "longer" : "shorter")")
                case (nil, let b?): lines.append(String(format: "%@: %@ now %.2f m, was none", label, what, b))
                case (_?, nil): lines.append("\(label): \(what) now none")
                default: break
                }
            }
            for (what, a, b) in [("chosen green", was.chosenPatchAreaSquareMeters, now.chosenPatchAreaSquareMeters),
                                 ("all green", was.greenAreaSquareMeters, now.greenAreaSquareMeters)] where abs(b - a) > areaChangeSquareMeters {
                lines.append(String(format: "%@: %@ %.3f m2 %@", label, what, abs(b - a), b > a ? "larger" : "smaller"))
            }
        }
        return lines
    }

    // MARK: - C5, the box against measured points

    /// level-points.json, agreed with task 129: the scan's world numbers, points of level surfaces 0.3 to 1.6 m up.
    struct LevelPointsFile: Codable {
        var version: Int
        var savedAt: String
        var points: [[Float]]
        /// Review 2, m3: the spacing of the grid the points were written on; optional, so version 1 files without it
        /// still read.
        var gridMeters: Float?
    }

    /// Review 1 of task 128, I2: why a points file can't be used, said plainly.
    struct LevelPointsError: Error, Equatable {
        var words: String
    }

    static let levelPointsVersion = 1

    /// The points, or an error for a file that isn't the agreed JSON, has another version, or has a point that isn't
    /// three finite numbers: C5 never judges a file it couldn't read whole.
    static func levelPoints(from data: Data) throws -> [SIMD3<Float>] {
        try levelPointsFile(from: data).points
    }

    /// The points and the grid they were written on, when the file says, or an error as `levelPoints(from:)`.
    static func levelPointsFile(from data: Data) throws -> (points: [SIMD3<Float>], gridMeters: Float?) {
        let file: LevelPointsFile
        do {
            file = try JSONDecoder().decode(LevelPointsFile.self, from: data)
        } catch {
            throw LevelPointsError(words: "level-points.json isn't the agreed JSON")
        }
        guard file.version == levelPointsVersion else {
            throw LevelPointsError(words: "level-points.json has version \(file.version), C5 reads version \(levelPointsVersion)")
        }
        let bad = file.points.filter { $0.count != 3 || !$0.allSatisfy(\.isFinite) }.count
        guard bad == 0 else {
            throw LevelPointsError(words: "level-points.json has \(bad) of \(file.points.count) points that aren't three numbers")
        }
        if let grid = file.gridMeters, !(grid.isFinite && grid > 0) {
            throw LevelPointsError(words: "level-points.json has gridMeters \(grid), not a spacing")
        }
        return (file.points.map { SIMD3($0[0], $0[1], $0[2]) }, file.gridMeters)
    }

    /// A measured point counts for a green when it lies this close to the green's height.
    static let supportHeightMeters: Float = 0.03
    /// The plan: a chosen green with less than this share on measured points fails.
    static let minimumSupportShare = 0.8
    /// The green is looked at in cells this size, the grid of the green itself.
    static let supportCellMeters: Float = MonitorPlacementSpots.gridSpacingMeters

    /// Measured points sorted into 5 cm squares seen from above, so a cell finds its points quickly.
    struct PointIndex {
        private var buckets: [SIMD2<Int32>: [SIMD3<Float>]] = [:]
        static let bucketMeters: Float = 0.05
        /// Review 2, m3: how far apart the points lie, the larger of the file's `gridMeters` and the measured spacing
        /// (task 129, review 3). A cell looks for a
        /// point this much wider (half on each side), so a cell turned against the points' grid always meets one where
        /// the surface was measured, whatever the grid (task 129 writes 2 cm, and up to 10 cm in a big room).
        let spacingMeters: Float

        /// `spacingMeters` nil: measured from the points.
        init(_ points: [SIMD3<Float>], spacingMeters: Float? = nil) {
            for point in points where SpatialMath.isFinite(point) { buckets[Self.key(point.x, point.z), default: []].append(point) }
            self.spacingMeters = spacingMeters ?? Self.spacing(of: points, in: buckets)
        }

        /// Task 129, review 3, minor 3: the file's `gridMeters` or the spacing measured from the points, whichever is
        /// larger, so a file whose points lie farther apart than its grid (every n-th point kept) never makes a cell
        /// look too narrow.
        init(_ points: [SIMD3<Float>], fileGridMeters: Float?) {
            self.init(points)
            if let fileGridMeters, fileGridMeters > spacingMeters {
                self = PointIndex(points, spacingMeters: fileGridMeters)
            }
        }

        /// The median distance, seen from above, from a point to its nearest neighbour at its level (within the 3 cm
        /// band), from up to 500 points spread through the file; 0 when there are too few.
        private static func spacing(of points: [SIMD3<Float>], in buckets: [SIMD2<Int32>: [SIMD3<Float>]]) -> Float {
            guard points.count >= 2 else { return 0 }
            let step = max(1, points.count / 500)
            var nearest: [Float] = []
            for index in stride(from: 0, to: points.count, by: step) {
                let point = points[index]
                guard SpatialMath.isFinite(point) else { continue }
                let reach: Float = 0.15
                let low = key(point.x - reach, point.z - reach), high = key(point.x + reach, point.z + reach)
                var best = Float.infinity
                for x in low.x...high.x {
                    for z in low.y...high.y {
                        for other in buckets[SIMD2(x, z)] ?? [] where abs(other.y - point.y) <= FrozenRoomChecks.supportHeightMeters {
                            let distance = simd_distance(SIMD2(point.x, point.z), SIMD2(other.x, other.z))
                            if distance > 1e-4 { best = min(best, distance) }
                        }
                    }
                }
                if best <= reach { nearest.append(best) }
            }
            guard !nearest.isEmpty else { return 0 }
            return nearest.sorted()[nearest.count / 2]
        }

        static func key(_ x: Float, _ z: Float) -> SIMD2<Int32> {
            SIMD2(Int32((x / bucketMeters).rounded(.down)), Int32((z / bucketMeters).rounded(.down)))
        }

        /// The points within `radius` of (x, z), seen from above, and maybe a few more.
        func near(_ point: SIMD3<Float>, radius: Float) -> [SIMD3<Float>] {
            let low = Self.key(point.x - radius, point.z - radius), high = Self.key(point.x + radius, point.z + radius)
            var result: [SIMD3<Float>] = []
            for x in low.x...high.x {
                for z in low.y...high.y { result += buckets[SIMD2(x, z)] ?? [] }
            }
            return result
        }
    }

    /// The share of the green's area whose cell holds at least one measured point within 3 cm of the green's height.
    static func supportShare(rectangles: [MonitorPlacementPatch.Rectangle], topY: Float, points: PointIndex) -> Double {
        var held = 0.0, all = 0.0
        for rectangle in rectangles {
            let inverse = rectangle.transform.simdMatrix.inverse
            let xs = MonitorPlacementSpots.cellMiddles(across: rectangle.width, spacing: supportCellMeters)
            let zs = MonitorPlacementSpots.cellMiddles(across: rectangle.depth, spacing: supportCellMeters)
            guard !xs.isEmpty, !zs.isEmpty else { continue }
            let half = SIMD2(rectangle.width / Float(xs.count), rectangle.depth / Float(zs.count)) / 2
                + SIMD2(repeating: points.spacingMeters / 2)
            forEachCell(of: rectangle, spacing: supportCellMeters) { middle, area in
                all += area
                let localMiddle = inverse * SIMD4<Float>(middle, 1)
                let holds = points.near(middle, radius: simd_length(half)).contains { point in
                    guard abs(point.y - topY) <= supportHeightMeters else { return false }
                    let local = inverse * SIMD4<Float>(point, 1)
                    return abs(local.x - localMiddle.x) <= half.x + 1e-5 && abs(local.z - localMiddle.z) <= half.y + 1e-5
                }
                if holds { held += area }
            }
        }
        return all > 0 ? held / all : 0
    }

    static func supportShare(of patch: MonitorPlacementPatch, points: PointIndex) -> Double {
        supportShare(rectangles: patch.rectangles, topY: patch.topY, points: points)
    }

    /// Where the measured points and the green are compared. The points are in the scan's own frame (task 129). The app
    /// draws the green at the room model's numbers as they are (`AnnotateModel` builds it from the stored model), in a
    /// live world the position check holds on the scan's frame: the check's target, and only that, is the model moved
    /// by `scanFrameOffset` (`RoomGeometry.inTheFrameOfTheScan`, `ScanAlignmentGate`). So `asDrawn` compares the
    /// green's numbers unchanged, which is what a person sees, and `movedIntoTheScansFrame` moves the green the way
    /// the position check moves the model, which is where the scanned box really lies in that frame. The two differ
    /// only in a room with an offset; a gap between them says the green is drawn off its top by the offset.
    enum SupportFrame: Equatable { case asDrawn, movedIntoTheScansFrame }

    /// The rectangles in `frame`: unchanged as drawn, or carried from the model's frame into the scan's.
    static func rectangles(_ rectangles: [MonitorPlacementPatch.Rectangle], in frame: SupportFrame,
                           offset: ScanFrameOffset?) -> [MonitorPlacementPatch.Rectangle] {
        guard frame == .movedIntoTheScansFrame, let offset else { return rectangles }
        let scanFromModel = offset.modelFromScan.inverse
        return rectangles.compactMap { rectangle in
            guard let transform = try? SpatialTransform(validating: scanFromModel * rectangle.transform.simdMatrix) else { return nil }
            return MonitorPlacementPatch.Rectangle(transform: transform, width: rectangle.width, depth: rectangle.depth)
        }
    }

    /// The chosen spot's green on measured points, in `frame`; nil without points, a checked room or a spot on a top.
    static func chosenSupportShare(for room: Room, in frame: SupportFrame = .asDrawn) -> Double? {
        guard room.skipReason == nil, let geometry = room.geometry, let points = room.levelPoints else { return nil }
        let choice = choice(in: geometry)
        guard let target = choice.target else { return nil }
        let green = green(of: target, in: choice.spots)
        guard let first = green.first else { return nil }
        let topY = target.patchIndex.map { choice.spots.patches[$0].topY } ?? first.transform.position.y
        return supportShare(rectangles: rectangles(green, in: frame, offset: room.scanFrameOffset), topY: topY,
                            points: PointIndex(points, fileGridMeters: room.levelPointsGridMeters))
    }

    /// C5's line for a room: the chosen green's share, then every other green's.
    static func supportLine(for room: Room) -> String? {
        guard room.skipReason == nil, let geometry = room.geometry else { return nil }
        guard let points = room.levelPoints else { return room.hasLevelPointsFile ? (room.levelPointsError ?? "level-points.json unreadable") : "no measured points" }
        guard let chosen = chosenSupportShare(for: room) else { return "\(points.count) measured points, no spot on a top" }
        let choice = choice(in: geometry)
        let index = PointIndex(points, fileGridMeters: room.levelPointsGridMeters)
        let others = choice.spots.patches.indices.filter { $0 != choice.target?.patchIndex }
            .map { String(format: "%.0f%%", supportShare(of: choice.spots.patches[$0], points: index) * 100) }
        var line = String(format: "chosen green %.0f%% on measured points where it is drawn", chosen * 100)
        if let offset = room.scanFrameOffset, let moved = chosenSupportShare(for: room, in: .movedIntoTheScansFrame) {
            line += String(format: ", %.0f%% moved by the scan frame offset (turn %.2f degrees, shift %.0f and %.0f cm)",
                           moved * 100, offset.turnDegrees, offset.shiftXMeters * 100, offset.shiftZMeters * 100)
        }
        line += String(format: " (%d points, %.1f cm apart%@)", points.count, index.spacingMeters * 100,
                       room.levelPointsGridMeters == nil ? ", measured" : "")
        if !others.isEmpty { line += ", other greens " + others.joined(separator: ", ") }
        return line
    }
}
