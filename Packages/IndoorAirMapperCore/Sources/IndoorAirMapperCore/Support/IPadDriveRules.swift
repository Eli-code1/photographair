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

/// The drive writes to a sensor (its setup), so it only ever talks to the owner's own.
public enum IPadDriveSensorPick {
    public static let ownersSensor = "003CA"

    public static func owners(among names: [String]) -> String? {
        names.first { $0.hasSuffix(ownersSensor) }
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
#endif
