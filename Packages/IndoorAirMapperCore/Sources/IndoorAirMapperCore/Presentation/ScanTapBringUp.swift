import Foundation
import simd

/// Task 115 (the owner, 2026-11-26: "on the room scan if someone repeatedly taps in a spot where rectangle finder says
/// something might be but we dont think its a vent but someone taps on it a bunch pop up the vent thing if you can
/// detect it there"): during the scan only what the rules call sure or likely is outlined (since build 96, what the vent
/// model saw at least twice); the search knows many more candidates it keeps hidden. Taps again and again on one spot of
/// the camera view, where no outline is, bring up the outline of the hidden candidate there, drawn as a found vent is,
/// so one more tap keeps it as any outline (the mark and its chooser). With nothing there, nothing happens.
///
/// One tap on the camera view where no outline is, as the scan sees it.
public struct ScanTap: Equatable, Sendable {
    /// Seconds on any clock that only goes forward (the app uses the time since launch).
    public var time: TimeInterval
    /// In the view's points, as the outlines are.
    public var screenPoint: SIMD2<Float>
    /// Where the tap lands in the room, when a raycast found a surface there.
    public var roomPoint: SIMD3<Float>?

    public init(time: TimeInterval, screenPoint: SIMD2<Float>, roomPoint: SIMD3<Float>? = nil) {
        self.time = time
        self.screenPoint = screenPoint
        self.roomPoint = roomPoint
    }
}

/// A candidate the scan doesn't outline, as the camera shows it now.
public struct ScanTapOption: Equatable, Sendable {
    public var candidateID: UUID
    /// Its four corners in the view's points.
    public var screenCorners: [SIMD2<Float>]
    public var screenCenter: SIMD2<Float>
    public var roomCenter: SIMD3<Float>
    /// How many of its sightings were boxes of the vent model.
    public var seenByVentModel: Int
    public var sightings: Int

    public init(candidateID: UUID, screenCorners: [SIMD2<Float>], screenCenter: SIMD2<Float>, roomCenter: SIMD3<Float>, seenByVentModel: Int, sightings: Int) {
        self.candidateID = candidateID
        self.screenCorners = screenCorners
        self.screenCenter = screenCenter
        self.roomCenter = roomCenter
        self.seenByVentModel = seenByVentModel
        self.sightings = sightings
    }
}

/// The numbers of task 115. They are about hands and screens, not about any building: the controller's choice, as the
/// brief put it ("2 or more taps within about 3 seconds, near the same spot").
public enum ScanTapBringUpConstants {
    /// Taps on one spot that bring up a candidate there, this one included.
    public static let tapsNeeded = 2
    /// Taps further apart in time than this don't count together.
    public static let withinSeconds: TimeInterval = 3
    /// Two taps this close on the screen are on one spot (a fingertip is about 44 points wide).
    public static let nearOnScreenPoints: Float = 60
    /// Two taps that land this close in the room are on one spot, wherever the camera turned between them.
    public static let nearInRoomMeters: Float = 0.25
    /// A tap this close beside an outline reaches it: half a fingertip, so a small far vent can be tapped.
    public static let reachPoints: Float = 22
    /// At most this many taps are kept between taps.
    public static let maximumKept = 8
}

/// What the newest tap did.
public struct ScanTapOutcome: Equatable, Sendable {
    /// The taps to keep for the next one. Empty once a candidate came up, so the next tap starts over.
    public var taps: [ScanTap]
    /// The taps on this spot in the time allowed, the newest one included.
    public var repeatedTaps: Int
    /// The candidate whose outline comes up now, nil for none.
    public var broughtUp: UUID?

    public init(taps: [ScanTap], repeatedTaps: Int, broughtUp: UUID?) {
        self.taps = taps
        self.repeatedTaps = repeatedTaps
        self.broughtUp = broughtUp
    }
}

public enum ScanTapBringUpRule {
    /// The newest tap, with the taps kept from before and the hidden candidates the camera shows now.
    public static func after(_ tap: ScanTap, earlier: [ScanTap], options: [ScanTapOption]) -> ScanTapOutcome {
        let recent = earlier.filter { tap.time - $0.time <= ScanTapBringUpConstants.withinSeconds && $0.time <= tap.time }
        let repeated = recent.filter { onOneSpot($0, tap) }.count + 1
        if repeated >= ScanTapBringUpConstants.tapsNeeded, let id = candidate(at: tap, among: options) {
            return ScanTapOutcome(taps: [], repeatedTaps: repeated, broughtUp: id)
        }
        let kept = Array((recent + [tap]).suffix(ScanTapBringUpConstants.maximumKept))
        return ScanTapOutcome(taps: kept, repeatedTaps: repeated, broughtUp: nil)
    }

    /// Two taps are on one spot when they land near each other in the room; without a place in the room for both,
    /// when they are near each other on the screen.
    static func onOneSpot(_ a: ScanTap, _ b: ScanTap) -> Bool {
        if let pa = a.roomPoint, let pb = b.roomPoint, isFinite(pa), isFinite(pb) {
            return simd_distance(pa, pb) <= ScanTapBringUpConstants.nearInRoomMeters
        }
        return simd_distance(a.screenPoint, b.screenPoint) <= ScanTapBringUpConstants.nearOnScreenPoints
    }

    /// The hidden candidate under the tap: its outline holds the tap or lies within `reachPoints` of it, or its middle
    /// is within `nearInRoomMeters` of where the tap landed in the room. Of several, the one whose outline holds the
    /// tap first, then the one the vent model saw more often, then the one whose middle is nearer the tap, then the one
    /// seen more often.
    public static func candidate(at tap: ScanTap, among options: [ScanTapOption]) -> UUID? {
        struct Ranked { var option: ScanTapOption; var holds: Bool; var distance: Float }
        let ranked: [Ranked] = options.compactMap { option in
            guard option.screenCorners.count == 4 else { return nil }
            let holds = VentHighlightPlanner.contains(option.screenCorners, tap.screenPoint)
            let reaches = holds || distance(from: tap.screenPoint, to: option.screenCorners) <= ScanTapBringUpConstants.reachPoints
            let inRoom = tap.roomPoint.map { isFinite($0) && simd_distance($0, option.roomCenter) <= ScanTapBringUpConstants.nearInRoomMeters } ?? false
            guard reaches || inRoom else { return nil }
            return Ranked(option: option, holds: holds, distance: simd_distance(option.screenCenter, tap.screenPoint))
        }
        return ranked.min { a, b in
            if a.holds != b.holds { return a.holds }
            if a.option.seenByVentModel != b.option.seenByVentModel { return a.option.seenByVentModel > b.option.seenByVentModel }
            if a.distance != b.distance { return a.distance < b.distance }
            return a.option.sightings > b.option.sightings
        }?.option.candidateID
    }

    /// The candidates the camera shows now (the middle in the picture, the four corners in front of the camera), as
    /// the outlines are placed (`VentHighlightPlanner.highlights`), without those in `excluding` (the outlined ones).
    public static func options(candidates: [HVACCandidate], camera: ViewCamera, excluding: Set<UUID>) -> [ScanTapOption] {
        candidates.compactMap { candidate in
            guard !excluding.contains(candidate.id) else { return nil }
            let corners = VentOutlineMeasurement.corners(of: candidate).compactMap(camera.project)
            guard corners.count == 4, let center = camera.project(candidate.center.simd),
                  center.x >= 0, center.y >= 0, center.x <= camera.viewportSize.x, center.y <= camera.viewportSize.y
            else { return nil }
            return ScanTapOption(
                candidateID: candidate.id, screenCorners: corners, screenCenter: center, roomCenter: candidate.center.simd,
                seenByVentModel: candidate.seenByDetector, sightings: candidate.observationCount
            )
        }
    }

    /// The flight recorder's line when taps brought up a candidate, with what was found.
    public static func recorderLine(_ candidate: HVACCandidate, taps: Int) -> String {
        let confidence = candidate.detectorConfidence.map { String(format: "%.2f", $0) } ?? "none"
        return "vent tap brought up a candidate candidate=\(candidate.id.uuidString) taps=\(taps) source=\(candidate.source.rawValue) "
            + "status=\(candidate.status.rawValue) sightings=\(candidate.observationCount) seenByDetector=\(candidate.seenByDetector) "
            + "detectorConfidence=\(confidence) size=\(String(format: "%.2fx%.2f", candidate.widthMeters, candidate.heightMeters))"
    }

    /// The flight recorder's line when repeated taps found nothing to bring up, once per spot.
    public static func nothingThereLine(taps: Int) -> String {
        "vent taps found no candidate there taps=\(taps)"
    }

    private static func isFinite(_ point: SIMD3<Float>) -> Bool {
        point.x.isFinite && point.y.isFinite && point.z.isFinite
    }

    /// The shortest distance from the point to the outline's edges.
    static func distance(from point: SIMD2<Float>, to corners: [SIMD2<Float>]) -> Float {
        (0..<corners.count).map { index in
            let a = corners[index], b = corners[(index + 1) % corners.count]
            let edge = b - a
            let length = simd_length_squared(edge)
            let share = length > 0 ? min(max(simd_dot(point - a, edge) / length, 0), 1) : 0
            return simd_distance(point, a + share * edge)
        }.min() ?? .infinity
    }
}

/// Task 115: the candidates whose outline repeated taps brought up during a scan carry `broughtUpByTaps`, in
/// hvac-candidates.json and, for a vent saved from one, in its provenance (`VentDetectionRecord.broughtUpByTaps`). The
/// vent search writes from its own copies, so every copy takes the mark by candidate id.
public enum HVACBroughtUpByTaps {
    public static func stamp(_ candidates: [HVACCandidate], with ids: Set<UUID>) -> [HVACCandidate] {
        guard !ids.isEmpty else { return candidates }
        return candidates.map { candidate in
            guard ids.contains(candidate.id) else { return candidate }
            var copy = candidate
            copy.broughtUpByTaps = true
            return copy
        }
    }
}
