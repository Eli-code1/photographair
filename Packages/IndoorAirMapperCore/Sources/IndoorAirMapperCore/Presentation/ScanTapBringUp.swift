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
    /// Task 136, review 1, minor 5: which way the camera faced, so two taps on one point of the screen after a turn of
    /// the iPad are told apart.
    public var viewDirection: SIMD3<Float>?

    public init(time: TimeInterval, screenPoint: SIMD2<Float>, roomPoint: SIMD3<Float>? = nil, viewDirection: SIMD3<Float>? = nil) {
        self.time = time
        self.screenPoint = screenPoint
        self.roomPoint = roomPoint
        self.viewDirection = viewDirection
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
    /// Task 136, review 1, minor 5: two taps near each other on the screen are on one spot only while the iPad turned
    /// less than this between them (a hand's wobble).
    public static let maximumTurnDegrees: Float = 10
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
    /// Task 136: the tap this outcome is for (after a picture search, the newest tap on the spot searched).
    public var tap: ScanTap?

    public init(taps: [ScanTap], repeatedTaps: Int, broughtUp: UUID?, tap: ScanTap? = nil) {
        self.taps = taps
        self.repeatedTaps = repeatedTaps
        self.broughtUp = broughtUp
        self.tap = tap
    }
}

public enum ScanTapBringUpRule {
    /// The newest tap, with the taps kept from before and the hidden candidates the camera shows now.
    public static func after(_ tap: ScanTap, earlier: [ScanTap], options: [ScanTapOption]) -> ScanTapOutcome {
        let recent = earlier.filter { tap.time - $0.time <= ScanTapBringUpConstants.withinSeconds && $0.time <= tap.time }
        let repeated = recent.filter { onOneSpot($0, tap) }.count + 1
        if repeated >= ScanTapBringUpConstants.tapsNeeded, let id = candidate(at: tap, among: options) {
            return ScanTapOutcome(taps: [], repeatedTaps: repeated, broughtUp: id, tap: tap)
        }
        let kept = Array((recent + [tap]).suffix(ScanTapBringUpConstants.maximumKept))
        return ScanTapOutcome(taps: kept, repeatedTaps: repeated, broughtUp: nil, tap: tap)
    }

    /// Two taps are on one spot when they land near each other in the room, so a turn of the iPad between them doesn't
    /// matter, or when they are near each other on the screen while the iPad hardly turned. Task 136: a finger that
    /// stayed put is on one spot wherever the two raycasts landed: at the edge of a vent one can hit the wall behind it
    /// and the next the vent's own surface, a meter apart, and the taps never counted together. Review 1, minor 5: the
    /// same point of the screen after a turn is another place, so it counts only within `maximumTurnDegrees`; without
    /// the facing of both, as before task 136 (on the screen only when the room doesn't tell).
    static func onOneSpot(_ a: ScanTap, _ b: ScanTap) -> Bool {
        let bothInRoom: Bool
        if let pa = a.roomPoint, let pb = b.roomPoint, isFinite(pa), isFinite(pb) {
            if simd_distance(pa, pb) <= ScanTapBringUpConstants.nearInRoomMeters { return true }
            bothInRoom = true
        } else {
            bothInRoom = false
        }
        guard simd_distance(a.screenPoint, b.screenPoint) <= ScanTapBringUpConstants.nearOnScreenPoints else { return false }
        if let da = a.viewDirection, let db = b.viewDirection, simd_length(da) > .ulpOfOne, simd_length(db) > .ulpOfOne {
            let cosine = simd_dot(simd_normalize(da), simd_normalize(db))
            return cosine >= cos(ScanTapBringUpConstants.maximumTurnDegrees * .pi / 180)
        }
        return !bothInRoom
    }

    /// Task 136: a search of the camera picture under `searched` (`ScanTapPictureSearch`) has put what it found among
    /// the candidates, and `options` are the hidden ones the camera shows now. `taps` are the taps kept since (the
    /// newest outcome's). When the taps on that spot within `withinSeconds` of `now` are enough, the newest of them
    /// brings up the candidate under its finger now, as `after` would have. Nil when there is nothing to decide: the
    /// taps started over (something came up meanwhile) or went stale.
    public static func afterPictureSearch(of searched: ScanTap, taps: [ScanTap], now: TimeInterval, options: [ScanTapOption]) -> ScanTapOutcome? {
        let recent = taps.filter { now - $0.time <= ScanTapBringUpConstants.withinSeconds && $0.time <= now }
        let onSpot = recent.filter { onOneSpot($0, searched) || $0 == searched }
        guard let newest = onSpot.max(by: { $0.time < $1.time }) else { return nil }
        let repeated = recent.filter { onOneSpot($0, newest) }.count
        if repeated >= ScanTapBringUpConstants.tapsNeeded, let id = candidate(at: newest, among: options) {
            return ScanTapOutcome(taps: [], repeatedTaps: repeated, broughtUp: id, tap: newest)
        }
        return ScanTapOutcome(taps: recent, repeatedTaps: repeated, broughtUp: nil, tap: newest)
    }

    /// Task 136, for the recorder: the candidate whose outline is nearest the tap on the screen, and how far, in points
    /// (0 when it holds the tap).
    public static func nearest(to point: SIMD2<Float>, among options: [ScanTapOption]) -> (id: UUID, points: Float)? {
        options.compactMap { option -> (id: UUID, points: Float)? in
            guard option.screenCorners.count == 4 else { return nil }
            let holds = VentHighlightPlanner.contains(option.screenCorners, point)
            return (option.candidateID, holds ? 0 : distance(from: point, to: option.screenCorners))
        }.min { $0.points < $1.points }
    }

    /// The hidden candidate under the tap: its outline holds the tap or lies within `reachPoints` of it on the screen,
    /// so the outline that comes up sits under the finger (review 2, minor 6: a middle near where the tap landed in the
    /// room is not enough, since 25 cm can be 200 points at 1 m). Of several, the one whose outline holds the tap
    /// first, then the one the vent model saw more often, then the one whose middle is nearer the tap, then the one
    /// seen more often. Where the tap landed in the room still tells which taps were on one spot (`onOneSpot`).
    public static func candidate(at tap: ScanTap, among options: [ScanTapOption]) -> UUID? {
        struct Ranked { var option: ScanTapOption; var holds: Bool; var distance: Float }
        let ranked: [Ranked] = options.compactMap { option in
            guard option.screenCorners.count == 4 else { return nil }
            let holds = VentHighlightPlanner.contains(option.screenCorners, tap.screenPoint)
            let reaches = holds || distance(from: tap.screenPoint, to: option.screenCorners) <= ScanTapBringUpConstants.reachPoints
            guard reaches else { return nil }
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

    /// Review of task 115, minor 8, and review 2, minor 5: a tap off the outlines within `reachPoints` of an outline
    /// brought up in the last `withinSeconds` (`quick`, `ScanBroughtUpOutlines.quickIDs`) is a tap on that outline,
    /// which only keeps it (`ScanBroughtUpOutlines.keep`). Not when the tap is inside the outline of another hidden
    /// candidate (`options`): that one is the vent under the finger, and the taps there may bring it up. The nearest
    /// one when several are.
    public static func haloTap(at point: SIMD2<Float>, among highlights: [VentHighlight], quick: Set<UUID>, options: [ScanTapOption]) -> UUID? {
        guard !options.contains(where: { $0.screenCorners.count == 4 && VentHighlightPlanner.contains($0.screenCorners, point) }) else { return nil }
        return highlights
            .filter { quick.contains($0.candidateID) && $0.screenCorners.count == 4 }
            .map { (id: $0.candidateID, distance: VentHighlightPlanner.contains($0.screenCorners, point) ? 0 : distance(from: point, to: $0.screenCorners)) }
            .filter { $0.distance <= ScanTapBringUpConstants.reachPoints }
            .min { $0.distance < $1.distance }?.id
    }

    /// The flight recorder's line when taps brought up a candidate, with what was found.
    /// Task 136: `foundByPictureSearch` when the search of the picture under the finger found it.
    public static func recorderLine(_ candidate: HVACCandidate, taps: Int, foundByPictureSearch: Bool = false) -> String {
        let confidence = candidate.detectorConfidence.map { String(format: "%.2f", $0) } ?? "none"
        return "vent tap brought up a candidate candidate=\(candidate.id.uuidString) taps=\(taps) source=\(candidate.source.rawValue) "
            + "status=\(candidate.status.rawValue) sightings=\(candidate.observationCount) seenByDetector=\(candidate.seenByDetector) "
            + "detectorConfidence=\(confidence) size=\(String(format: "%.2fx%.2f", candidate.widthMeters, candidate.heightMeters))"
            + (foundByPictureSearch ? " foundBy=pictureSearch" : "")
    }

    /// The flight recorder's line when repeated taps found nothing to bring up. Task 136: the start of
    /// `ScanTapNothingThere.line`, which says what was near and what the picture search did.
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

/// Review of task 115, M1 (the owner taps "a bunch"): the outlines repeated taps brought up in this capture, each with
/// the time it was last touched (brought up, or tapped). A tap on one within `withinSeconds` of its last touch only
/// keeps it, so the fourth, sixth or eighth quick tap never takes back the mark the third gave. A tap after a pause, and
/// every other outline, toggle as before (`VentHighlightPlanner.toggled`); the check badge always takes the mark back.
public struct ScanBroughtUpOutlines: Equatable, Sendable {
    public private(set) var lastTouched: [UUID: TimeInterval] = [:]

    public init() {}

    public var ids: Set<UUID> { Set(lastTouched.keys) }

    public mutating func bringUp(_ id: UUID, at time: TimeInterval) {
        lastTouched[id] = time
    }

    public mutating func forget(_ id: UUID) {
        lastTouched[id] = nil
    }

    /// A tap on an outline: the marks after it.
    public mutating func tap(on id: UUID, marked: [UUID], at time: TimeInterval) -> [UUID] {
        if let last = lastTouched[id] {
            lastTouched[id] = time
            if time >= last, time - last <= ScanTapBringUpConstants.withinSeconds {
                return marked.contains(id) ? marked : marked + [id]
            }
        }
        return VentHighlightPlanner.toggled(marked, id)
    }

    /// Review 2, minor 5: a tap in the halo of a quick outline only keeps it, and counts as a touch.
    public mutating func keep(_ id: UUID, marked: [UUID], at time: TimeInterval) -> [UUID] {
        if lastTouched[id] != nil { lastTouched[id] = time }
        return marked.contains(id) ? marked : marked + [id]
    }

    /// The outlines touched (brought up or tapped) within the last `withinSeconds`.
    public func quickIDs(at time: TimeInterval) -> Set<UUID> {
        Set(lastTouched.filter { time >= $0.value && time - $0.value <= ScanTapBringUpConstants.withinSeconds }.keys)
    }

    /// Review 2, finding 2: on a small far outline the badge's hit circle covers its middle, so while the outline is
    /// quick its badge takes no taps (they go to the outline, or its halo, and keep it). After that, and on every other
    /// outline, the badge works as before.
    public func badgeTakesTaps(_ id: UUID, at time: TimeInterval) -> Bool {
        !quickIDs(at: time).contains(id)
    }

    /// The check badge on a marked outline: the mark goes, brought up or not.
    public static func takeBack(_ id: UUID, marked: [UUID]) -> [UUID] {
        marked.filter { $0 != id }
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
