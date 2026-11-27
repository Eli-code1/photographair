import Foundation
import simd

/// Task 116 (the owner, build 99: "if you're not looking for the arrows or the spot, it is a little confusing on the
/// placement ... something bigger that really clues someone in, like this is, you need to look this way, look at where
/// these arrows are going, and go place it there"). When neither the floor arrows nor the spot are on the screen, one
/// big arrow sits at the screen's edge on the side to turn to, with one calm line under it: "The arrows are this way"
/// while the arrows are out of view, "The spot is this way" when no arrows are needed (no way to walk, or up close).
/// It waits a moment before showing, so a sweep of the iPad past the arrows shows nothing, and goes as soon as the
/// arrows or the spot come into view. The small edge arrow gives way to it. Quiet: no flashing, no timer that nags.
public enum CO2GuideTurnCue {
    public enum Kind: String, Equatable, Sendable {
        /// The floor arrows are out of view: turn toward them.
        case toTheArrows
        /// No arrows to follow (no way, or the spot is near): turn toward the spot.
        case toTheSpot
    }

    public struct Cue: Equatable, Sendable {
        public var kind: Kind
        public var pointer: EdgePointer.Pointer

        public init(kind: Kind, pointer: EdgePointer.Pointer) {
            self.kind = kind
            self.pointer = pointer
        }
    }

    /// The big arrow's disc, in points: twice the edge arrow's, so it can't be missed (low: tune by eye).
    public static let diameterPoints: Float = 2 * CO2GuideConstants.arrowDiameterPoints
    /// Room for its line under the disc, in points.
    public static let lineHeightPoints: Float = 40
    /// About half its line's width at the standard text size: the line stays this far in from the screen's sides.
    public static let lineHalfWidthPoints: Float = 120
    /// The disc's middle stays this far in from the screen's sides.
    public static let sideInsetPoints: Float = diameterPoints / 2 + 28
    /// Below Done and the status line at the top.
    public static let topInsetPoints: Float = CO2GuideConstants.topClearancePoints + diameterPoints / 2
    /// Above the panel at the bottom, with its line under it.
    public static let bottomInsetPoints: Float = CO2GuideConstants.panelClearancePoints + diameterPoints / 2 + lineHeightPoints
    /// It shows once the arrows and the spot have been out of view this long (medium).
    public static let appearAfterSeconds: Double = 0.6
    /// The arrows count as in view when a point of them every this far along lies on the screen.
    public static let sampleMeters: Float = 0.15
    /// A point this close to the screen's edge, as a share of its size, is not in view yet.
    public static let edgeShare: Float = 0.04
    /// Toward the arrows means toward this far along them from where they start (just ahead of the feet), where a
    /// person turning that way sees them.
    public static let lookAlongMeters: Float = 1.0

    /// `strip` is the drawn strip of chevrons along its middle, from where it starts to the spot (`GuideRibbonDrawing
    /// .middleLine`); empty with no strip. `isClose` is the guide's close phase. Nil while the arrows or the spot are on
    /// the screen, or with no spot.
    public static func cue(camera: ViewCamera, strip: [SIMD3<Float>], spot: SIMD3<Float>?, isClose: Bool,
                           bottomInset: Float = bottomInsetPoints) -> Cue? {
        guard let spot, SpatialMath.isFinite(spot), !isInView(spot, camera: camera) else { return nil }
        let line = strip.filter(SpatialMath.isFinite)
        let kind: Kind
        let aim: SIMD3<Float>
        if !isClose, line.count >= 2 {
            guard !resampled(line).contains(where: { isInView($0, camera: camera) }) else { return nil }
            kind = .toTheArrows
            aim = point(along: line, meters: lookAlongMeters)
        } else {
            kind = .toTheSpot
            aim = spot
        }
        guard let pointer = EdgePointer.pointer(camera: camera, target: aim, inset: sideInsetPoints,
                                                bottomInset: max(bottomInset, bottomInsetPoints), topInset: topInsetPoints) else { return nil }
        return Cue(kind: kind, pointer: pointer)
    }

    /// The line under the big arrow.
    public static func line(for kind: Kind) -> String {
        switch kind {
        case .toTheArrows: return CO2GuideText.arrowsThisWay
        case .toTheSpot: return CO2GuideText.spotThisWay
        }
    }

    /// In front of the camera and inside the screen, a little in from its edges.
    static func isInView(_ point: SIMD3<Float>, camera: ViewCamera) -> Bool {
        guard let projected = camera.project(point) else { return false }
        let margin = camera.viewportSize * edgeShare
        return projected.x >= margin.x && projected.y >= margin.y
            && projected.x <= camera.viewportSize.x - margin.x && projected.y <= camera.viewportSize.y - margin.y
    }

    /// The line's corners and a point every `sampleMeters` between them.
    static func resampled(_ line: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard let first = line.first else { return [] }
        var points = [first]
        for (a, b) in zip(line, line.dropFirst()) {
            let count = max(1, Int((simd_distance(a, b) / sampleMeters).rounded(.up)))
            points += (1...count).map { a + (b - a) * (Float($0) / Float(count)) }
        }
        return points
    }

    /// The point `meters` along the line, held at its end.
    static func point(along line: [SIMD3<Float>], meters: Float) -> SIMD3<Float> {
        var remaining = meters
        for (a, b) in zip(line, line.dropFirst()) {
            let length = simd_distance(a, b)
            if remaining <= length, length > 1e-6 { return a + (b - a) * (remaining / length) }
            remaining -= length
        }
        return line[line.count - 1]
    }
}

/// When the big arrow shows: after `appearAfterSeconds` with a cue every look, at once while it is shown (it follows the
/// iPad's turn), and gone the moment there is no cue.
public struct CO2GuideTurnCueTiming: Equatable, Sendable {
    private var since: TimeInterval?
    private var isShown = false

    public init() {}

    public mutating func update(_ cue: CO2GuideTurnCue.Cue?, now: TimeInterval) -> CO2GuideTurnCue.Cue? {
        guard let cue else {
            since = nil
            isShown = false
            return nil
        }
        if isShown { return cue }
        let start = since ?? now
        since = start
        guard now - start >= CO2GuideTurnCue.appearAfterSeconds - 1e-9 else { return nil }
        isShown = true
        return cue
    }
}
