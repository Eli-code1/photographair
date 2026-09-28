import Foundation
import simd

/// A nudge control in the 3D review. Up and down are world vertical; the other four follow the
/// screen, flattened onto the floor, so "right" moves the ghost to the right on screen however the
/// camera is turned.
public enum PlacementNudge: String, CaseIterable, Sendable {
    case up, down, left, right, away, toward
}

/// What a tap on the room model is placing.
public enum RoomModelPlacementGoal: Equatable, Sendable {
    case sampler
    case hvac(HVACType)
    case referencePoint
    case moveSampler
    case moveHVAC
}

/// What the ghost stands for. A sampler is offset from the tapped surface so it stands on it or
/// hangs on it (`SamplerMount`); anything else sits exactly on the tapped point.
public enum RoomModelPlacedKind: Equatable, Sendable {
    case point
    case sampler(type: String?)
}

/// How long a nudge button has been held decides how big each repeated step is, so raising a
/// sampler from the floor onto a tripod height takes seconds, not a hundred taps.
public enum NudgeHold {
    public static let initialDelaySeconds: Double = 0.35
    public static let repeatIntervalSeconds: Double = 0.1
    public static let fastAfterSeconds: Double = 1.0
    public static let fastStepMeters: Float = 0.05

    /// `accelerates` is false for the horizontal nudges, which stay fine grained.
    public static func stepMeters(heldSeconds: Double, accelerates: Bool = true) -> Float {
        accelerates && heldSeconds >= fastAfterSeconds ? fastStepMeters : RoomModelPlacement.nudgeStepMeters
    }
}

/// The ghost marker while placing on the room model: the surface a tap hit, plus any nudges.
///
/// RoomPlan does not capture every shelf, and never a tripod or stand, so the person can nudge
/// the ghost off the surface that was hit. The height above the floor is always derived from
/// `position`, never typed. Vertical nudges stop at limits: a standing sampler never goes below
/// the surface it was dropped on, anything else never below the floor, and nothing goes above the
/// ceiling (for a sampler, its top stays under it).
public struct RoomModelPlacement: Equatable, Sendable {
    public static let nudgeStepMeters: Float = 0.01
    public static let largeNudgeStepMeters: Float = 0.10
    private static let worldUp = SIMD3<Float>(0, 1, 0)
    private static let limitTolerance: Float = 1e-4

    public let hit: RoomModelHit
    public private(set) var kind: RoomModelPlacedKind
    /// Horizontal nudges in X and Z, the lift in Y.
    public private(set) var offset: SIMD3<Float> = .zero

    /// `geometry` supplies the floor and ceiling limits; nil means no limits.
    public init(hit: RoomModelHit, kind: RoomModelPlacedKind = .point, geometry: RoomGeometry? = nil) {
        self.hit = hit
        self.kind = kind
        clampLift(geometry: geometry)
    }

    /// The ghost at `position`, as if the person had tapped the surface straight below it and
    /// raised it there, with the same limits. Nil when nothing is below `position`. This is the
    /// entry point for a suggested placement.
    public init?(ghostAt position: SIMD3<Float>, kind: RoomModelPlacedKind, geometry: RoomGeometry) {
        guard SpatialMath.isFinite(position), let below = SamplerStand.surfaceBelow(position, geometry: geometry) else { return nil }
        let normal = RoomModelRaycaster.raycast(origin: position + SIMD3<Float>(0, 0.001, 0), direction: SIMD3<Float>(0, -1, 0), in: geometry)?.normal ?? Self.worldUp
        self.hit = RoomModelHit(position: below.point, normal: normal, target: below.target, distance: below.distance)
        self.kind = kind
        offset.y = position.y - restingPosition.y
        clampLift(geometry: geometry)
    }

    public var position: SIMD3<Float> { restingPosition + offset }
    /// The normal of the surface that was hit. A nudge moves the point, not the surface it belongs to.
    public var normal: SIMD3<Float> { hit.normal }
    public var isNudged: Bool { simd_length(offset) > Self.nudgeStepMeters / 10 }
    public var samplerType: String? {
        if case .sampler(let type) = kind { return type }
        return nil
    }
    public var mounting: SamplerMount.Mounting? {
        guard case .sampler = kind else { return nil }
        return SamplerMount.mounting(forSurfaceNormal: normal)
    }

    /// For a new sampler whose type is changed in its form. The lift is kept.
    public mutating func setKind(_ newKind: RoomModelPlacedKind, geometry: RoomGeometry?) {
        kind = newKind
        clampLift(geometry: geometry)
    }

    public func canNudge(_ direction: PlacementNudge, geometry: RoomGeometry?) -> Bool {
        let limits = liftLimits(geometry: geometry)
        switch direction {
        case .up: return offset.y < limits.upperBound - Self.limitTolerance
        case .down: return offset.y > limits.lowerBound + Self.limitTolerance
        case .left, .right, .away, .toward: return true
        }
    }

    /// `cameraRight` is the review camera's local X axis in world space.
    public mutating func nudge(_ direction: PlacementNudge, stepMeters: Float = nudgeStepMeters, cameraRight: SIMD3<Float>, geometry: RoomGeometry?) {
        guard stepMeters.isFinite, stepMeters > 0 else { return }
        switch direction {
        case .up: offset.y += stepMeters
        case .down: offset.y -= stepMeters
        case .left, .right, .away, .toward:
            guard let right = Self.horizontal(cameraRight) else { return }
            // up x right is the horizontal part of the camera's forward direction.
            let away = simd_cross(Self.worldUp, right)
            switch direction {
            case .right: offset += right * stepMeters
            case .left: offset -= right * stepMeters
            case .away: offset += away * stepMeters
            default: offset -= away * stepMeters
            }
        }
        clampLift(geometry: geometry)
    }

    /// Plane aligned to the surface that was hit (rectangle in local XY, normal local Z), the pose
    /// every annotation on a wall or ceiling uses. A wall-mounted sampler thereby faces into the room.
    public func transform() throws -> SpatialTransform {
        try SpatialTransform.planeAligned(center: position, normal: normal)
    }

    /// Where the tap put it, before any nudge.
    private var restingPosition: SIMD3<Float> {
        guard case .sampler(let type) = kind else { return hit.position }
        return SamplerMount.intakePosition(surfacePoint: hit.position, surfaceNormal: hit.normal, samplerType: type)
    }

    private func liftLimits(geometry: RoomGeometry?) -> ClosedRange<Float> {
        let resting = restingPosition.y
        var lower = -Float.infinity
        if mounting == .standing {
            lower = 0
        } else if let floorY = geometry?.floorY {
            lower = floorY - resting
        }
        var upper = Float.infinity
        if let ceilingY = geometry?.ceilingY {
            let top = SamplerMount.body(forSamplerType: samplerType).topAboveIntakeMeters
            upper = ceilingY - resting - (samplerType == nil ? 0 : top)
        }
        return lower...max(lower, upper)
    }

    private mutating func clampLift(geometry: RoomGeometry?) {
        let limits = liftLimits(geometry: geometry)
        offset.y = min(max(offset.y, limits.lowerBound), limits.upperBound)
    }

    private static func horizontal(_ vector: SIMD3<Float>) -> SIMD3<Float>? {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        guard SpatialMath.isFinite(flat), simd_length(flat) > 1e-4 else { return nil }
        return simd_normalize(flat)
    }
}

/// Plain words for placing on the room model in the 3D review.
public enum RoomModelPlacementText {
    public static let missMessage = "That spot is outside the room model. Tap a surface."
    public static let adjustHint = "Tap somewhere else to move it, or use Nudge for small steps."
    public static let ceilingHint = "For a ceiling vent, zoom into the room and tilt the view up to see the ceiling."
    public static let orbitHint = "Drag to turn the view, pinch to zoom."

    public static func instruction(for goal: RoomModelPlacementGoal) -> String {
        switch goal {
        case .sampler: return "Tap the spot where the sampler stands."
        case .hvac(.unknown): return "Tap the center of the HVAC feature."
        case .hvac(let type): return "Tap the center of the \(ReviewInspectorFormatter.title(for: type).lowercased()) vent."
        case .referencePoint: return "Tap a fixed landmark, such as a door frame corner."
        case .moveSampler: return "Tap the new spot for the sampler."
        case .moveHVAC: return "Tap the new spot for the vent."
        }
    }

    /// "On Table, 0.75 m above the floor". After a nudge the ghost may no longer touch that
    /// surface, so it says "Near".
    public static func description(of placement: RoomModelPlacement, geometry: RoomGeometry?, locale: Locale = .current) -> String {
        if case .sampler = placement.kind { return samplerDescription(of: placement, geometry: geometry, locale: locale) }
        let place = "\(placement.isNudged ? "Near" : "On") \(name(of: placement.hit.target))"
        guard let height = DerivedMetrics.heightAboveFloor(of: placement.position, geometry: geometry) else {
            return "\(place). Height above the floor not available."
        }
        return "\(place), \(LocalizedNumberParser.formatMeters(height, locale: locale)) above the floor"
    }

    /// "Intake 1.24 m above the floor, 0.49 m above the Table": the intake is the stored position,
    /// and the second part appears when the surface under it is not the floor.
    private static func samplerDescription(of placement: RoomModelPlacement, geometry: RoomGeometry?, locale: Locale) -> String {
        guard let height = DerivedMetrics.heightAboveFloor(of: placement.position, geometry: geometry) else {
            return "Intake height above the floor not available."
        }
        var text = "Intake \(LocalizedNumberParser.formatMeters(height, locale: locale)) above the floor"
        if let geometry, let below = SamplerStand.surfaceBelow(placement.position, geometry: geometry) {
            if case .surface(.floor, _) = below.target {} else {
                text += ", \(LocalizedNumberParser.formatMeters(Double(below.distance), locale: locale)) above the \(name(of: below.target))"
            }
        }
        return text
    }

    public static func name(of target: RoomModelHitTarget) -> String {
        switch target {
        case .ceiling: return "Ceiling"
        case .surface(let kind, _):
            switch kind {
            case .floor: return "Floor"
            case .wall: return "Wall"
            case .door: return "Door"
            case .window: return "Window"
            case .opening: return "Opening"
            }
        case .object(let category, _, let face):
            let object = objectName(category)
            switch face {
            case .top: return object
            case .side: return "Side of \(object)"
            case .bottom: return "Underside of \(object)"
            }
        }
    }

    /// RoomPlan category names are camel case ("washerDryer"): split into words, first one capitalized.
    private static func objectName(_ category: String) -> String {
        var words: [String] = []
        var current = ""
        for character in category {
            if character.isUppercase, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        guard let first = words.first else { return "Object" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst().map { $0.lowercased() }).joined(separator: " ")
    }
}
