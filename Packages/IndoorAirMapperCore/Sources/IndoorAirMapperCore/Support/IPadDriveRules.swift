#if DEBUG
import Foundation
import simd

/// The pure parts of the iPad's self-driving mode: a way to test the real hardware with no taps
/// and no one moving the iPad. Debug builds only: none of this is in a Release build.
public enum IPadDriveScenario: String, CaseIterable, Sendable {
    case aranet, background, ar, screens
    /// The `ar` scenario with a person walking: a real map before the come back.
    case arwalk

    public static let launchArgument = "-ipadDrive"

    /// Nil when the argument is missing, or names no scenario.
    public static func requested(in arguments: [String]) -> IPadDriveScenario? {
        guard let index = arguments.firstIndex(of: launchArgument), arguments.indices.contains(index + 1) else { return nil }
        return IPadDriveScenario(rawValue: arguments[index + 1])
    }

    public var logFileName: String { "ipad-drive-\(rawValue).log" }

    /// The most a run may take before it writes its failure and ends. Real waits for the radio and
    /// the camera add up, and a run must always reach its last line.
    public var longestSeconds: Double {
        switch self {
        case .aranet: return 1200
        case .background: return 900
        case .ar: return 900
        case .arwalk: return 1200
        case .screens: return 300
        }
    }
}

/// What the iPad shows under a scenario's own screen, so a blank screen doesn't look like a fault.
public enum IPadDriveScreenLine {
    public static let running = "A test is running on this iPad. You can leave it be."
    public static let finished = "The test is finished. You can close the app."
}

/// The `arwalk` scenario: someone carries the iPad, so the saved map is a fair one.
public enum IPadDriveWalk {
    public static let longestWalkSeconds: TimeInterval = 120
    /// How long the iPad waits while the person turns away.
    public static let turnAwaySeconds: TimeInterval = 15

    public static let walkLine = "Move the iPad slowly around the room: all the walls, the floor and the corners."
    public static let placeLine = "Hold the iPad still and aim at something solid about an arm's length away."
    public static let turnAwayLine = "Turn away and walk a few steps, then turn back toward the room."
    public static let comeBackLine = "Look around the room slowly, the way you did before."

    /// Walks until the map is mapped; `extending` keeps walking, since it can still get better,
    /// and when the time is up the map is taken as it is and the status goes in the log.
    public static func mapIsReady(status: WorldMappingStatus, elapsedSeconds: TimeInterval) -> Bool {
        status == .mapped || elapsedSeconds >= longestWalkSeconds
    }

    /// Under the walk line, from the best status reached so far, so it doesn't flicker as ARKit
    /// goes back and forth between limited and extending (build 80, the owner saw only the line).
    public static func progressLine(best: WorldMappingStatus, secondsLeft: TimeInterval) -> String {
        let left = "Up to \(Int(max(secondsLeft, 0).rounded(.up))) more seconds."
        switch best {
        case .notAvailable, .limited: return "The map is just starting. " + left
        case .extending: return "The map is filling in. " + left
        case .mapped: return "The map is done."
        }
    }
}

/// The lines of the one plain results file.
public enum IPadDriveLog {
    public enum Status: String, Sendable {
        case pass = "PASS", fail = "FAIL", note = "NOTE"
    }

    public static let finished = "DRIVE FINISHED"

    public static func line(_ status: Status, check: String, facts: String) -> String {
        let head = "\(status.rawValue) \(oneLine(check))"
        let tail = oneLine(facts)
        return tail.isEmpty ? head : "\(head): \(tail)"
    }

    public static func needsOwner(_ what: String) -> String {
        "NEEDS OWNER: \(oneLine(what))"
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "\u{2014}", with: "-")
    }
}

/// The drive writes to a sensor (its setup), so it only ever talks to the one the launch arguments name by the end
/// of its name (`-ipadDriveSensor <ending>`). The serial lives on the Mac that runs the drive, never in the code:
/// without it no sensor is picked.
public enum IPadDriveSensorPick {
    public static let launchArgument = "-ipadDriveSensor"

    /// The end of the sensor's name, nil when the argument is missing or blank.
    public static func ending(in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: launchArgument), arguments.indices.contains(index + 1) else { return nil }
        let ending = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return ending.isEmpty ? nil : ending
    }

    public static func pick(among names: [String], ending: String?) -> String? {
        guard let ending else { return nil }
        return names.first { $0.hasSuffix(ending) }
    }
}

/// Which minutes of a log already on the sensor make a guided session.
public enum IPadDriveLogWindow {
    /// The last `minutes` of the log, the newest reading inside (a session's stop is not part of it).
    public static func newest(in log: [CO2Reading], minutes: Int) -> DateInterval? {
        let times = log.map(\.time)
        guard let first = times.min(), let last = times.max() else { return nil }
        let end = last.addingTimeInterval(1)
        return DateInterval(start: max(first, end.addingTimeInterval(-Double(minutes) * 60)), end: end)
    }

    /// The stretch of `minutes` where the CO2 changed most: the one a fit can say something about.
    /// A log shorter than that gives the whole log.
    public static func mostChange(in log: [CO2Reading], minutes: Int) -> DateInterval? {
        let sorted = log.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else { return nil }
        let length = Double(minutes) * 60
        guard last.time.timeIntervalSince(first.time) + 1 > length else {
            return newest(in: sorted, minutes: minutes)
        }
        var best = DateInterval(start: first.time, duration: length)
        var bestSwing = -1.0
        var startIndex = 0
        var endIndex = 0
        while startIndex < sorted.count {
            let start = sorted[startIndex].time
            let end = start.addingTimeInterval(length)
            guard end <= last.time.addingTimeInterval(1) else { break }
            while endIndex < sorted.count, sorted[endIndex].time < end { endIndex += 1 }
            let values = sorted[startIndex..<endIndex].compactMap(\.co2PPM).map(Double.init)
            let swing = CO2AirRules.swingPPM(values)
            if swing > bestSwing {
                bestSwing = swing
                best = DateInterval(start: start, end: end)
            }
            // Every fifth reading is plenty, and a log can hold thousands.
            startIndex += 5
        }
        return best
    }

    /// Task b85: windows of `minutes`, one every `stepMinutes`, the newest ending with the newest reading,
    /// all inside the last `withinHours` of the log and inside the log itself. Oldest first.
    public static func every(in log: [CO2Reading], minutes: Int, stepMinutes: Int, withinHours: Double) -> [DateInterval] {
        guard let first = log.map(\.time).min(), let last = log.map(\.time).max(), minutes > 0, stepMinutes > 0 else { return [] }
        let end = last.addingTimeInterval(1)
        let earliest = max(first, end.addingTimeInterval(-withinHours * 3600))
        let length = Double(minutes) * 60
        var windows: [DateInterval] = []
        var windowEnd = end
        while windowEnd.addingTimeInterval(-length) >= earliest {
            windows.append(DateInterval(start: windowEnd.addingTimeInterval(-length), end: windowEnd))
            windowEnd = windowEnd.addingTimeInterval(-Double(stepMinutes) * 60)
        }
        return windows.reversed()
    }
}

/// Task b85: what one window of a real log gives, read as a finished reading of those minutes. The page's own
/// reason first (`CO2AirRules.whyNot`), then, when the form would show, what Work out gives for one person
/// throughout and, when the reading has a clear fall, for each answer to the question about it.
public enum IPadDriveWindowSweep {
    public struct Try: Equatable, Sendable {
        public var answer: String
        public var outcome: String
    }

    public struct Outcome: Equatable, Sendable {
        public var window: DateInterval
        public var kept: Int
        public var swingPPM: Int
        public var whyNot: CO2AirRules.Refusal?
        public var fall: CO2Fall?
        public var tries: [Try]

        /// One line for the drive's log.
        public var line: String {
            let time = ISO8601DateFormatter()
            let fallText = fall.map { "\(time.string(from: $0.startedAt)) \(Int($0.fromPPM.rounded())) to \(Int($0.toPPM.rounded())) ppm" } ?? "none"
            let tried = tries.map { "[\($0.answer): \($0.outcome)]" }.joined(separator: " ")
            return "start=\(time.string(from: window.start)) kept=\(kept) swingPPM=\(swingPPM) whyNot=\(whyNot.map(\.rawValue) ?? "none") fall=\(fallText)"
                + (tried.isEmpty ? "" : " \(tried)")
        }
    }

    public static func outcome(of window: DateInterval, log: [CO2Reading], volumeCubicMeters: Double?, people: Int,
                               sensorID: String = "drive") -> Outcome {
        var session = CO2Session(roomID: UUID(), sensorID: sensorID, purpose: .spotReading, startedAt: window.start,
                                 placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: 60)
        session.stoppedAt = window.end
        let tagged = session.readings(fromLog: log.map { reading in
            var same = reading
            same.sensorID = sensorID
            return same
        })
        let minutes = CO2SessionRules.minutes(start: window.start, stop: window.end, sensorID: sensorID, readings: tagged)
        let kept = CO2AirRules.keptReadings(minutes)
        let whyNot = CO2AirRules.whyNot(minutes: minutes, volumeCubicMeters: volumeCubicMeters)
        let fall = CO2FallFinder.firstFall(minutes: minutes)
        var tries: [Try] = []
        if whyNot == nil {
            let start = CO2SessionAir.PeopleChange(at: window.start, people: people)
            tries.append(Try(answer: "one person throughout", outcome: fit(session, minutes, CO2SessionAir(peopleChanges: [start]), volumeCubicMeters)))
            if let fall {
                let left = CO2SessionAir(peopleChanges: [start, .init(at: fall.startedAt, people: 0, timeSource: .fallAnswer)])
                tries.append(Try(answer: "everyone left at the fall", outcome: fit(session, minutes, left, volumeCubicMeters)))
                let aired = CO2SessionAir(peopleChanges: [start], airChangedAt: [fall.startedAt], airChangedSources: [.fallAnswer])
                tries.append(Try(answer: "air changed at the fall", outcome: fit(session, minutes, aired, volumeCubicMeters)))
            }
        }
        return Outcome(window: window, kept: kept.count, swingPPM: Int(CO2AirRules.swingPPM(kept.map(\.ppm)).rounded()),
                       whyNot: whyNot, fall: fall, tries: tries)
    }

    private static func fit(_ session: CO2Session, _ minutes: [CO2SessionMinute], _ air: CO2SessionAir, _ volume: Double?) -> String {
        do {
            let estimate = try CO2AirRules.estimate(session: session, minutes: minutes, air: air, volumeCubicMeters: volume)
            let changes = estimate.airChangesPerHour.map { String(format: "%.2f", $0) }.joined(separator: ",")
            return "estimate ach=\(changes) exhalation=\(String(format: "%.2f", estimate.exhalationRate)) rmsPPM=\(String(format: "%.1f", estimate.rootMeanSquarePPM)) fits=\(estimate.fitsTheReadings)"
                + (estimate.levelsOffAtPPM.map { " levelsOffAt=\(Int($0.rounded()))" } ?? "")
        } catch let refusal as CO2AirRules.Refusal {
            return "refused \(refusal.rawValue)"
        } catch {
            return "not worked out \(error)"
        }
    }
}

/// A flat surface ARKit found, without ARKit types.
public struct IPadDriveSeenPlane: Equatable, Sendable {
    public var center: SIMD3<Float>
    /// Unit length.
    public var normal: SIMD3<Float>
    public var corners: [SIMD3<Float>]

    public init(center: SIMD3<Float>, normal: SIMD3<Float>, corners: [SIMD3<Float>]) {
        self.center = center
        self.normal = normal
        self.corners = corners
    }
}

/// A room model for a test with no scan: the walls and the floor are the planes the camera sees
/// from where it stands, so the position check has something real to compare with. It's marked as
/// a fixture so it's never taken for a scan. What the camera can't see isn't in it, and a check
/// that needs walls in two directions says so.
public enum IPadDriveSeenRoom {
    /// How far from upright, or from level, a plane may be to count.
    private static let uprightLimit: Float = 0.3
    private static let levelLimit: Float = 0.9

    public static func geometry(from planes: [IPadDriveSeenPlane], at time: Date) -> RoomGeometry? {
        let up = SIMD3<Float>(0, 1, 0)
        var surfaces: [RoomSurface] = []
        for plane in planes where abs(simd_dot(plane.normal, up)) < uprightLimit {
            let side = simd_normalize(simd_cross(up, plane.normal))
            if let wall = surface(.wall, plane, normal: plane.normal, widthAxis: side, heightAxis: up) {
                surfaces.append(wall)
            }
        }
        let levels = planes.filter { abs(simd_dot($0.normal, up)) > levelLimit }
        if let lowest = levels.min(by: { $0.center.y < $1.center.y }),
           let floor = surface(.floor, lowest, normal: up, widthAxis: SIMD3(1, 0, 0), heightAxis: SIMD3(0, 0, 1)) {
            surfaces.append(floor)
        }
        guard !surfaces.isEmpty else { return nil }
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: time)
    }

    private static func surface(_ kind: SurfaceKind, _ plane: IPadDriveSeenPlane, normal: SIMD3<Float>, widthAxis: SIMD3<Float>, heightAxis: SIMD3<Float>) -> RoomSurface? {
        guard let transform = try? SpatialTransform.planeAligned(center: plane.center, normal: normal) else { return nil }
        let size = SIMD3<Float>(span(of: plane.corners, along: widthAxis), span(of: plane.corners, along: heightAxis), 0)
        return RoomSurface(kind: kind, transform: transform, dimensions: CodableVector3(size))
    }

    private static func span(of corners: [SIMD3<Float>], along axis: SIMD3<Float>) -> Float {
        let distances = corners.map { simd_dot($0, axis) }
        guard let low = distances.min(), let high = distances.max() else { return 0 }
        return high - low
    }
}

/// Task b95: the made-up things of the `screens` drive's placing shot, laid out where the camera looks, so the shot
/// shows green on the top the camera sees. The drive's room has no scan: its floor is the lowest level plane the
/// camera found, and an iPad standing on the floor and looking down at a dresser takes the dresser top for the
/// floor. Only the drive's made-up room uses this; a real room has RoomPlan's floor.
public enum IPadDriveSpotsRoom {
    /// A level plane less than this far below the camera is a top, not the floor: an iPad held or standing on a
    /// floor is higher above it than this.
    public static let topBelowCameraMeters: Float = 0.5
    /// A usual table height: the floor under a top the camera took for the floor, and the made-up top's height
    /// when the camera hits no top.
    public static let tableHeightMeters: Float = 0.75
    /// With no level plane under the camera, the floor is guessed this far below it (as before task b95).
    public static let guessedCameraHeightMeters: Float = 1.3
    /// The made-up desk: its long side across the view, its short side along it.
    public static let deskWidthMeters: Float = 1.2
    public static let deskDepthMeters: Float = 0.6
    /// From the desk's edge to the made-up chair's and to the made-up supply's, more than the 1.5 m the brief asks,
    /// so the check's metre around each leaves all of the desk top passing.
    public static let clearanceMeters: Float = 1.6
    public static let chairSize = SIMD3<Float>(0.5, 0.9, 0.5)
    public static let supplyHeightMeters: Float = 2.3
    /// When the camera hits no top, the made-up top is where the middle of the screen crosses a table height, if
    /// that is this close; else a metre ahead.
    public static let farthestCrossingMeters: Float = 3
    public static let missedAimAheadMeters: Float = 1
    /// The drive's log, when the middle of the screen hits no top: how to stand the iPad for the next drive.
    public static let pointTheIPadLine = "Point the iPad at a table or desk top about a metre away, from a little above."

    public enum FloorSource: String, Sendable {
        /// The lowest level plane is the floor.
        case lowestPlane
        /// The lowest level plane is a top: the floor is a table height under it.
        case belowATop
        /// No level plane under the camera.
        case guessed
    }

    public struct Floor: Equatable, Sendable {
        public var y: Float
        public var source: FloorSource
    }

    /// The floor from the lowest level plane the camera found and the camera's height.
    public static func floor(lowestLevelY: Float?, cameraY: Float) -> Floor {
        guard let lowest = lowestLevelY, lowest.isFinite, lowest < cameraY else {
            return Floor(y: cameraY - guessedCameraHeightMeters, source: .guessed)
        }
        if cameraY - lowest < topBelowCameraMeters {
            return Floor(y: lowest - tableHeightMeters, source: .belowATop)
        }
        return Floor(y: lowest, source: .lowestPlane)
    }

    /// The level way the camera faces (`forward` laid level), or with the camera looking straight down, the way
    /// the top of its picture faces (`up` laid level). Nil when neither has a level part.
    public static func ahead(forward: SIMD3<Float>, up: SIMD3<Float>) -> SIMD3<Float>? {
        for direction in [forward, up] {
            let level = SIMD3<Float>(direction.x, 0, direction.z)
            if SpatialMath.isFinite(level), simd_length(level) > 0.1 { return simd_normalize(level) }
        }
        return nil
    }

    public struct Aim: Equatable, Sendable {
        /// The middle of the made-up desk's top.
        public var point: SIMD3<Float>
        /// The middle of the screen hit a level surface a person sees from above and can reach (0.5 to 1.5 m up,
        /// as `MonitorPlacementSpots` counts a top).
        public var isOnATop: Bool
    }

    /// Where the made-up desk's top goes: at the level surface the middle of the screen hit when it is a top; else
    /// a table height up, where the middle of the screen crosses it, or a metre ahead.
    public static func aim(hit: SIMD3<Float>?, cameraPosition: SIMD3<Float>, forward: SIMD3<Float>, ahead: SIMD3<Float>, floorY: Float) -> Aim {
        if let hit, SpatialMath.isFinite(hit) {
            let height = ((hit.y - floorY) * 1000).rounded() / 1000
            if height >= Float(MonitorPlacementCheck.headHeightMeters.lowerBound), height <= MonitorPlacementSpots.highestTopMeters {
                return Aim(point: hit, isOnATop: true)
            }
        }
        let topY = floorY + tableHeightMeters
        if forward.y < -1e-4 {
            let distance = (topY - cameraPosition.y) / forward.y
            if distance > 0, distance <= farthestCrossingMeters {
                return Aim(point: cameraPosition + forward * distance, isOnATop: false)
            }
        }
        let spot = cameraPosition + ahead * missedAimAheadMeters
        return Aim(point: SIMD3(spot.x, topY, spot.z), isOnATop: false)
    }

    public struct Layout: Equatable, Sendable {
        /// A table from the floor up to the aim, centred under it, its long side across the view.
        public var desk: RoomObject
        /// A chair to the left of the desk, `clearanceMeters` from its edge, turned as the desk.
        public var chair: RoomObject
        /// Where a supply vent goes: to the right of the desk, `clearanceMeters` from its edge, high on a wall.
        public var supply: SIMD3<Float>
    }

    public static func layout(aim: SIMD3<Float>, ahead: SIMD3<Float>, floorY: Float) throws -> Layout {
        let up = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(ahead, up))
        func turned(at position: SIMD3<Float>) throws -> SpatialTransform {
            try SpatialTransform(validating: simd_float4x4(SIMD4(right, 0), SIMD4(up, 0), SIMD4(-ahead, 0), SIMD4(position, 1)))
        }
        let height = aim.y - floorY
        let desk = RoomObject(
            category: "table", transform: try turned(at: SIMD3(aim.x, floorY + height / 2, aim.z)),
            dimensions: CodableVector3(x: deskWidthMeters, y: height, z: deskDepthMeters)
        )
        let chairAt = aim - right * (deskWidthMeters / 2 + clearanceMeters + chairSize.x / 2)
        let chair = RoomObject(
            category: "chair", transform: try turned(at: SIMD3(chairAt.x, floorY + chairSize.y / 2, chairAt.z)),
            dimensions: CodableVector3(chairSize)
        )
        let supplyAt = aim + right * (deskWidthMeters / 2 + clearanceMeters)
        return Layout(desk: desk, chair: chair, supply: SIMD3(supplyAt.x, floorY + supplyHeightMeters, supplyAt.z))
    }

    /// The room with its floor at `y`, so the check measures heights from the drive's floor: its floor surfaces
    /// moved there, their size and turn kept. A room with no floor surface gets one, a square of
    /// `addedFloorSideMeters` around `around`, since without one the check would take the lowest wall corner.
    public static func settingTheFloor(of geometry: RoomGeometry, to y: Float, around: SIMD3<Float>) -> RoomGeometry {
        var moved = geometry
        guard moved.surfaces.contains(where: { $0.kind == .floor }) else {
            if let transform = try? SpatialTransform.planeAligned(center: SIMD3(around.x, y, around.z), normal: SIMD3(0, 1, 0)) {
                moved.surfaces.append(RoomSurface(kind: .floor, transform: transform,
                                                  dimensions: CodableVector3(x: addedFloorSideMeters, y: addedFloorSideMeters, z: 0)))
            }
            return moved
        }
        for index in moved.surfaces.indices where moved.surfaces[index].kind == .floor {
            var matrix = moved.surfaces[index].transform.simdMatrix
            matrix.columns.3.y = y
            if let transform = try? SpatialTransform(validating: matrix) { moved.surfaces[index].transform = transform }
        }
        return moved
    }

    public static let addedFloorSideMeters: Float = 4
}
#endif
