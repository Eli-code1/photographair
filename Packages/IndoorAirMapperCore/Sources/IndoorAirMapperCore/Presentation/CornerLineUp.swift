import Foundation
import simd

// Task 110 (the AR review "Finding the room again", option D): when Apple's saved map hasn't found
// the room about 15 s after a come back started, the person can line the room up by tapping two of
// its corners where the walls meet the floor. The app starts the camera afresh without the map
// (`SessionConfigurationIntent.lineUpByCorners`, the second deliberate reset next to the come
// back), the person taps, the app matches the two taps to corners of the saved room, sets the
// room's origin from them, and the same position check runs before anything can be placed.

/// A corner of the saved room on the floor, where two walls meet at an angle.
public struct RoomCorner: Equatable, Sendable {
    /// On the floor of the room model, in the numbers of the scan.
    public var position: SIMD3<Float>

    public init(position: SIMD3<Float>) {
        self.position = position
    }
}

public enum RoomCorners {
    /// Ends of two walls this close together meet in a corner.
    public static let meetWithinMeters: Float = 0.30
    /// Two walls less than this far apart in direction are one wall that goes on, not a corner.
    public static let smallestAngleDegrees: Float = 45

    /// The corners of the room on the floor: where the floor lines of two walls cross, for every
    /// two walls whose ends meet at an angle.
    public static func floorCorners(of geometry: RoomGeometry) -> [RoomCorner] {
        guard let floor = RoomModelPlanes.floorHeight(of: geometry) else { return [] }
        let walls = geometry.surfaces.filter { $0.kind == .wall }.compactMap { surface -> (a: SIMD2<Float>, b: SIMD2<Float>)? in
            let corners = surface.worldCorners
            guard corners.count == 4 else { return nil }
            let bottom = corners.sorted { $0.y < $1.y }.prefix(2)
            guard let first = bottom.first, let last = bottom.last else { return nil }
            let a = SIMD2(first.x, first.z), b = SIMD2(last.x, last.z)
            guard simd_distance(a, b) > 0.1 else { return nil }
            return (a, b)
        }
        let limit = cos(smallestAngleDegrees * .pi / 180)
        var found: [SIMD2<Float>] = []
        for i in walls.indices {
            for j in walls.indices where j > i {
                let first = walls[i], second = walls[j]
                let ends = [first.a, first.b].flatMap { end in [second.a, second.b].map { (end, $0) } }
                guard ends.contains(where: { simd_distance($0.0, $0.1) <= meetWithinMeters }) else { continue }
                let along1 = simd_normalize(first.b - first.a), along2 = simd_normalize(second.b - second.a)
                guard abs(simd_dot(along1, along2)) <= limit, let crossing = crossing(first.a, along1, second.a, along2) else { continue }
                if !found.contains(where: { simd_distance($0, crossing) <= meetWithinMeters }) {
                    found.append(crossing)
                }
            }
        }
        return found.map { RoomCorner(position: SIMD3($0.x, floor, $0.y)) }
    }

    private static func crossing(_ p: SIMD2<Float>, _ u: SIMD2<Float>, _ q: SIMD2<Float>, _ v: SIMD2<Float>) -> SIMD2<Float>? {
        let denominator = u.x * v.y - u.y * v.x
        guard abs(denominator) > 1e-4 else { return nil }
        let offset = q - p
        let t = (offset.x * v.y - offset.y * v.x) / denominator
        return p + u * t
    }
}

/// Matching two tapped corners to the saved room.
public enum CornerLineUp {
    /// Two taps closer than this give the turn too roughly (2 cm over 1 m is more than a degree).
    public static let tapsAtLeastApartMeters: Float = 1.0
    /// The distance between the taps must fit the distance between two saved corners within this,
    /// plus `distanceToleranceShare` of it: each tap and each corner of the scan is good to a few
    /// centimeters.
    public static let distanceToleranceMeters: Float = 0.10
    public static let distanceToleranceShare: Float = 0.02
    /// The live wall samples that lie this close to a surface of the room model agree.
    public static let agreeMeters: Float = 0.10
    /// So many live samples on upright surfaces are needed to tell the matches apart.
    public static let leastWallSamples = 40
    /// The best match must have at least this share of the live wall samples on the room model.
    public static let smallestShare: Double = 0.30
    /// And this much more than the best match that puts the room somewhere else. A rectangular
    /// room with nothing in it fits itself turned half way round, and nothing can tell the two
    /// apart: then the app says so instead of picking one.
    public static let leadOverTheNextShare: Double = 0.10
    /// Two matches that put the room within this much of each other are the same match.
    public static let sameMatchMeters: Float = 0.20
    public static let sameMatchDegrees: Float = 5

    public enum Refusal: String, Equatable, Sendable {
        case tapsTooClose
        /// No two corners of the saved room are as far apart as the taps.
        case noCornersFit
        /// Two matches fit about equally well: the room looks the same both ways.
        case cannotTell
        /// The best match leaves too little of what the camera saw on the room model.
        case doesNotFit
        case tooLittleSeen
        case noFloorReading
        case roomHasTooFewCorners
        /// The saved room model couldn't be read (review of task 110, minor 6).
        case roomModelUnreadable
    }

    /// The taps fit, but the session refused to move the origin at that moment (the iPad wasn't sure where it was, or
    /// the camera stalled). The corners were fine, so the line asks for a look at the walls (review of task 110, minor 5).
    public static let refusalWhenTheSessionIsNotReady: Refusal = .tooLittleSeen

    public enum Outcome: Equatable, Sendable {
        /// `correction` takes the numbers of the session to the numbers of the scan, as a
        /// correction of the frame does (`WorldOriginChange.applying`).
        case linedUp(FrameCorrection, first: Int, second: Int, share: Double, nextShare: Double?)
        case refused(Refusal)
    }

    /// `taps` are where the two corners were tapped, in the numbers of the session now; `floorHeight`
    /// is the floor read live at the corners; `liveSamples` are depth samples taken meanwhile in the
    /// same numbers; `scan` is the scan's own check, for where its floor was.
    public static func lineUp(
        taps: (SIMD3<Float>, SIMD3<Float>), floorHeight: Float?, geometry: RoomGeometry,
        scan: ScanAlignmentResult?, liveSamples: [ScanAlignmentSample]
    ) -> Outcome {
        let corners = RoomCorners.floorCorners(of: geometry)
        guard corners.count >= 2 else { return .refused(.roomHasTooFewCorners) }
        guard let floorHeight, floorHeight.isFinite, let modelFloor = RoomModelPlanes.floorHeight(of: geometry) else {
            return .refused(.noFloorReading)
        }
        let p1 = SIMD2(taps.0.x, taps.0.z), p2 = SIMD2(taps.1.x, taps.1.z)
        let tapped = simd_distance(p1, p2)
        guard tapped.isFinite, tapped >= tapsAtLeastApartMeters else { return .refused(.tapsTooClose) }
        let lift = modelFloor + Float(ScanAlignmentRule.floorOfTheScan(scan) ?? 0) - floorHeight

        var candidates: [(correction: FrameCorrection, first: Int, second: Int)] = []
        for i in corners.indices {
            for j in corners.indices where j != i {
                let c1 = SIMD2(corners[i].position.x, corners[i].position.z), c2 = SIMD2(corners[j].position.x, corners[j].position.z)
                let saved = simd_distance(c1, c2)
                guard abs(saved - tapped) <= distanceToleranceMeters + distanceToleranceShare * saved else { continue }
                candidates.append((transform(from: (p1, p2), onto: (c1, c2), lift: lift, middle: (taps.0 + taps.1) / 2), i, j))
            }
        }
        guard !candidates.isEmpty else { return .refused(.noCornersFit) }

        let wall = liveSamples.filter { $0.source == .depth && $0.isOnVerticalSurface == true }
        guard wall.count >= leastWallSamples else { return .refused(.tooLittleSeen) }
        let planes = RoomModelPlanes.planes(of: geometry)
        let scored = candidates.map { (candidate: $0, share: share(of: wall, under: $0.correction, planes: planes)) }
            .sorted { $0.share > $1.share }
        guard let best = scored.first else { return .refused(.noCornersFit) }
        let next = scored.dropFirst().first { !isSame($0.candidate.correction, best.candidate.correction, at: (taps.0 + taps.1) / 2) }
        guard best.share >= smallestShare else { return .refused(.doesNotFit) }
        if let next, best.share - next.share < leadOverTheNextShare { return .refused(.cannotTell) }
        return .linedUp(best.candidate.correction, first: best.candidate.first, second: best.candidate.second, share: best.share, nextShare: next?.share)
    }

    /// The turn about the vertical and the shift that put `taps` onto `corners` on the floor plan,
    /// and the height `lift`.
    static func transform(
        from taps: (SIMD2<Float>, SIMD2<Float>), onto corners: (SIMD2<Float>, SIMD2<Float>), lift: Float, middle: SIMD3<Float>
    ) -> FrameCorrection {
        let tapped = taps.1 - taps.0, saved = corners.1 - corners.0
        // A turn by `yaw` about +y (as `simd_quatf(angle:axis:)` turns) takes the way of the taps to
        // the way of the corners.
        let yaw = atan2(tapped.y, tapped.x) - atan2(saved.y, saved.x)
        let rotation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        let tappedMiddle = (taps.0 + taps.1) / 2, savedMiddle = (corners.0 + corners.1) / 2
        let turned = rotation.act(SIMD3(tappedMiddle.x, 0, tappedMiddle.y))
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4(savedMiddle.x - turned.x, lift, savedMiddle.y - turned.z, 1)
        let moved = matrix * SIMD4(middle, 1)
        var degrees = yaw * 180 / .pi
        while degrees > 180 { degrees -= 360 }
        while degrees <= -180 { degrees += 360 }
        return FrameCorrection(
            transform: matrix, yawDegrees: degrees, shift: SIMD3(moved.x, moved.y, moved.z) - middle,
            matchedWallSamples: 0, residualMeters: 0, shareWithinResidualLimit: 0
        )
    }

    /// The share of the live wall samples that lie on a surface of the room model (walls, doors,
    /// windows, openings, sides of furniture) facing their way, once moved by `correction`.
    static func share(of samples: [ScanAlignmentSample], under correction: FrameCorrection, planes: [ModelPlane]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let agreeing = samples.filter { sample in
            guard let normal = sample.normal else { return false }
            let position = correction.transform * SIMD4(sample.position, 1)
            let turned = correction.transform * SIMD4(normal, 0)
            guard let nearest = RoomModelPlanes.nearest(
                to: SIMD3(position.x, position.y, position.z), facing: SIMD3(turned.x, turned.y, turned.z),
                among: planes, normalLimitDegrees: ScanAlignmentConstants.parallelNormalLimitDegrees
            ) else { return false }
            return nearest.distance <= agreeMeters
        }.count
        return Double(agreeing) / Double(samples.count)
    }

    static func isSame(_ first: FrameCorrection, _ second: FrameCorrection, at point: SIMD3<Float>) -> Bool {
        let a = first.transform * SIMD4(point, 1), b = second.transform * SIMD4(point, 1)
        var turn = abs(first.yawDegrees - second.yawDegrees).truncatingRemainder(dividingBy: 360)
        turn = min(turn, 360 - turn)
        return simd_distance(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z)) <= sameMatchMeters && turn <= sameMatchDegrees
    }

    /// The recorder's line.
    public static func recordLine(_ outcome: Outcome, tapsApartMeters: Float, wallSamples: Int) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        let apart = String(format: "%.2f", locale: locale, tapsApartMeters)
        switch outcome {
        case .linedUp(let correction, let first, let second, let share, let next):
            return "corner line up: lined up corners=\(first),\(second) tapsApart=\(apart) m share=\(String(format: "%.2f", locale: locale, share)) "
                + "next=\(next.map { String(format: "%.2f", locale: locale, $0) } ?? "none") wallSamples=\(wallSamples) "
                + "turn=\(String(format: "%.1f", locale: locale, correction.yawDegrees)) degrees"
        case .refused(let refusal):
            return "corner line up: refused reason=\(refusal.rawValue) tapsApart=\(apart) m wallSamples=\(wallSamples)"
        }
    }
}

/// When the screen offers the two corners, and what it says. Calm, a question with a button, and
/// none of the words that never appear on screen.
public enum CornerLineUpTexts {
    /// About 15 s after a come back starts without the room found (the review).
    public static let offerAfterSeconds: TimeInterval = 15

    /// `mapIsBeingRead`: Find the Room reads the saved map before the session runs from it. No offer then, so a tap
    /// can't start the corners' run under the map's (second review of the app side, minor 2).
    public static func isOffered(secondsSinceStart: TimeInterval, roomFound: Bool, mapIsBeingRead: Bool) -> Bool {
        !roomFound && !mapIsBeingRead && secondsSinceStart >= offerAfterSeconds
    }

    /// Line Up by Corners and Tap Corners Again start the corners' run only while no map read is under way.
    public static func mayStartTheCorners(mapIsBeingRead: Bool) -> Bool {
        !mapIsBeingRead
    }

    public static let offer = "Can't find the room yet? Tap two of its corners to line it up."
    public static let offerButton = "Line Up by Corners"
    public static let firstCorner = "Tap a corner of the room, right where two walls meet the floor."
    public static let secondCorner = "Now tap another corner where two walls meet the floor, as far from the first as you can."
    public static let gettingReady = "Getting ready. Move the iPad slowly from side to side."
    public static let checking = "Lining up the room"
    public static let tryAgainButton = "Tap Corners Again"
    public static let findTheRoomButton = "Find the Room"

    /// What to say after the taps were refused.
    public static func refused(_ refusal: CornerLineUp.Refusal) -> String {
        switch refusal {
        case .tapsTooClose: return "Tap a second corner farther from the first one."
        case .noCornersFit: return "Those two corners don't match the scan. Tap two corners again."
        case .cannotTell: return "The room looks the same both ways from here. Tap two corners on either side of a door or near furniture."
        case .doesNotFit: return "The room didn't line up with those corners. Tap two corners again."
        case .tooLittleSeen: return "Look at the walls for a moment, then tap two corners again."
        case .noFloorReading: return "Tap right where the walls meet the floor."
        case .roomHasTooFewCorners: return "This room's scan has too few corners to line it up. Find the room by looking around, or place in Review in 3D."
        case .roomModelUnreadable: return "The iPad couldn't open this room's scan just now. Tap two corners again, or find the room by looking around."
        }
    }

    /// Task 120 (audit S4): the same refusal while placing the CO2 sensor, where Review in 3D can't place it.
    public static let sensorTooFewCorners = "This room's scan has too few corners to line it up. Find the room by looking around, "
        + "or go back and start the reading without a place."

    /// The position check didn't confirm the room after the corners.
    public static let checkFailed = "The room didn't line up. Tap two corners again, or find the room by looking around."

    public static func kind(of refusal: CornerLineUp.Refusal) -> MessageKind {
        switch refusal {
        case .tapsTooClose, .noCornersFit, .cannotTell, .doesNotFit, .tooLittleSeen, .noFloorReading, .roomModelUnreadable:
            return AppMessage.annotateCornersAgain.kind
        case .roomHasTooFewCorners:
            return AppMessage.annotateCornersNotPossible.kind
        }
    }

    public static var every: [String] {
        [offer, offerButton, firstCorner, secondCorner, gettingReady, checking, tryAgainButton, findTheRoomButton, checkFailed]
            + [CornerLineUp.Refusal.tapsTooClose, .noCornersFit, .cannotTell, .doesNotFit, .tooLittleSeen, .noFloorReading, .roomHasTooFewCorners, .roomModelUnreadable]
                .map(refused)
            + [sensorTooFewCorners]
    }
}

/// Where lining up by two corners stands on the camera screen, with its one line and its buttons.
public enum CornerLineUpPhase: Equatable, Sendable {
    /// The camera starts afresh; the iPad isn't ready for a tap yet.
    case gettingReady
    case firstCorner
    case secondCorner
    /// The taps were refused; the next tap is a first corner again.
    case refused(CornerLineUp.Refusal)
    /// The room was lined up and the marker is being set; the position check follows.
    case liningUp
    /// The position check after the corners didn't confirm the room.
    case checkFailed

    public var line: String {
        switch self {
        case .gettingReady: return CornerLineUpTexts.gettingReady
        case .firstCorner: return CornerLineUpTexts.firstCorner
        case .secondCorner: return CornerLineUpTexts.secondCorner
        case .refused(let refusal): return CornerLineUpTexts.refused(refusal)
        case .liningUp: return CornerLineUpTexts.checking
        case .checkFailed: return CornerLineUpTexts.checkFailed
        }
    }

    public var kind: MessageKind {
        switch self {
        case .gettingReady, .firstCorner, .secondCorner, .liningUp: return AppMessage.annotateTapTheCorners.kind
        case .refused(let refusal): return CornerLineUpTexts.kind(of: refusal)
        case .checkFailed: return AppMessage.annotateCornersCheckFailed.kind
        }
    }

    /// A tap on the camera view counts as a corner now.
    public var takesATap: Bool {
        switch self {
        case .firstCorner, .secondCorner: return true
        case .refused(let refusal): return refusal != .roomHasTooFewCorners
        case .gettingReady, .liningUp, .checkFailed: return false
        }
    }

    /// Task 120 (audit S4): while placing the CO2 sensor, Back to the Reading in place of Open Review in 3D (which can't
    /// place the sensor), and the line says so.
    public func buttons(placingCO2Sensor: Bool) -> [CornerLineUpButton] {
        guard placingCO2Sensor else { return buttons }
        return buttons.map { $0 == .openReview ? .backToTheReading : $0 }
    }

    public func line(placingCO2Sensor: Bool) -> String {
        guard placingCO2Sensor, self == .refused(.roomHasTooFewCorners) else { return line }
        return CornerLineUpTexts.sensorTooFewCorners
    }

    public var buttons: [CornerLineUpButton] {
        switch self {
        case .checkFailed: return [.tapCornersAgain, .findTheRoom]
        // Review of task 110, minor 4: the corners may never be called set (the iPad stays unsure where it is), so
        // the person can always go back to finding the room.
        case .liningUp: return [.findTheRoom]
        // Minor 6: the line names Review in 3D, so its button is on the banner too.
        case .refused(.roomHasTooFewCorners): return [.findTheRoom, .openReview]
        case .gettingReady, .firstCorner, .secondCorner, .refused: return [.findTheRoom]
        }
    }
}

public enum CornerLineUpButton: String, Equatable, Sendable, CaseIterable {
    case tapCornersAgain, findTheRoom, openReview
    /// Task 120: while placing the CO2 sensor, its own way out.
    case backToTheReading

    public var title: String {
        switch self {
        case .tapCornersAgain: return CornerLineUpTexts.tryAgainButton
        case .findTheRoom: return CornerLineUpTexts.findTheRoomButton
        case .openReview: return AnnotateFramePresentation.openReviewTitle
        case .backToTheReading: return RoomFindingButton.backToTheReading.title
        }
    }
}
