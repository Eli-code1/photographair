import Foundation
import simd

/// A nudge control in the 3D review. Up and down are world vertical; the other four follow the
/// screen, flattened onto the floor, so "right" moves the ghost to the right on screen however the
/// camera is turned.
public enum PlacementNudge: String, CaseIterable, Sendable {
    case up, down, left, right, away, toward
}

/// The turn buttons, about the vertical axis. Left is counterclockwise seen from above.
public enum PlacementTurn: String, CaseIterable, Sendable {
    case left, right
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
    public static let turnStepRadians: Float = .pi / 12
    private static let worldUp = SIMD3<Float>(0, 1, 0)
    private static let limitTolerance: Float = 1e-4

    public let hit: RoomModelHit
    public private(set) var kind: RoomModelPlacedKind
    /// Horizontal nudges in X and Z, the lift in Y.
    public private(set) var offset: SIMD3<Float> = .zero
    /// For a sampler: which way its front (local +Z) faces, as a turn about world up from +Z.
    public private(set) var yawRadians: Float = 0

    /// `geometry` supplies the floor and ceiling limits; nil means no limits.
    public init(hit: RoomModelHit, kind: RoomModelPlacedKind = .point, geometry: RoomGeometry? = nil) {
        self.hit = hit
        self.kind = kind
        clampLift(geometry: geometry)
        faceDefaultDirection(geometry: geometry)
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
        faceDefaultDirection(geometry: geometry)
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

    /// Which way a sampler's front faces, horizontal and unit length. Nil for anything else.
    public var facing: SIMD3<Float>? {
        guard case .sampler = kind else { return nil }
        return SIMD3<Float>(sin(yawRadians), 0, cos(yawRadians))
    }

    public mutating func turn(_ direction: PlacementTurn) {
        guard case .sampler = kind else { return }
        yawRadians += direction == .left ? Self.turnStepRadians : -Self.turnStepRadians
    }

    /// For the two-finger turn and the dial (task 45). An unusable angle is ignored.
    public mutating func setYaw(_ radians: Float) {
        guard case .sampler = kind, radians.isFinite else { return }
        yawRadians = radians
    }

    /// Faces `direction` flattened onto the floor; a vertical or unusable direction is ignored.
    public mutating func setFacing(_ direction: SIMD3<Float>) {
        guard let flat = Self.horizontal(direction) else { return }
        yawRadians = atan2(flat.x, flat.z)
    }

    /// A sampler stands upright and faces `facing` (local Y up, local Z its front). Anything else
    /// is plane aligned to the surface that was hit (rectangle in local XY, normal local Z), the
    /// pose every annotation on a wall or ceiling uses.
    public func transform() throws -> SpatialTransform {
        guard case .sampler = kind else {
            return try SpatialTransform.planeAligned(center: position, normal: normal)
        }
        guard let upright = Self.uprightSamplerTransform(at: position, yawRadians: yawRadians) else {
            return try SpatialTransform(translation: position)
        }
        return upright
    }

    /// MERGE: replace with Task 17's package function that turns a sampler's transform about the
    /// vertical axis. Upright at `position`, turned `yawRadians` about world up.
    public static func uprightSamplerTransform(at position: SIMD3<Float>, yawRadians: Float) -> SpatialTransform? {
        guard yawRadians.isFinite, let placed = try? SpatialTransform(translation: position) else { return nil }
        return placed.rotatedAboutWorldY(radians: yawRadians)
    }

    /// Facing the middle of the room when standing, away from the wall when hung on one.
    private mutating func faceDefaultDirection(geometry: RoomGeometry?) {
        guard case .sampler = kind else { return }
        if mounting == .onBack {
            setFacing(normal)
        } else if let low = geometry?.boundsMin, let high = geometry?.boundsMax {
            let toMiddle = (low + high) / 2 - position
            if simd_length(SIMD2<Float>(toMiddle.x, toMiddle.z)) > 0.1 { setFacing(toMiddle) }
        }
    }

    /// Where the tap put it, before any nudge.
    private var restingPosition: SIMD3<Float> {
        guard case .sampler(let type) = kind else { return hit.position }
        return SamplerMount.intakePosition(surfacePoint: hit.position, surfaceNormal: hit.normal, samplerType: type)
    }

    /// A standing sampler that cannot go on a tripod (an AerosolSense) stays on its surface.
    public var canBeRaised: Bool {
        guard case .sampler(let type) = kind, mounting == .standing else { return true }
        return PlacementGuidance.generalGuidance.canStandOnAStand(type)
    }

    private func liftLimits(geometry: RoomGeometry?) -> ClosedRange<Float> {
        if !canBeRaised { return 0...0 }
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
    /// In place of the raise and lower arrows, and of the tripod switch, for an AerosolSense.
    public static let cannotBeRaised = "An AerosolSense stands on a surface; it can't go on a tripod."

    public static func canBeRaised(_ placement: RoomModelPlacement) -> Bool { placement.canBeRaised }

    public static let missMessage = "That spot is outside the room model. Tap a surface instead."
    public static let adjustHint = "Drag it, or tap somewhere else."
    public static let ceilingHint = "For a vent on the ceiling, choose Ceiling and tap from any view."
    public static let orbitHint = "Drag to turn the view, pinch to zoom."

    public static func instruction(for goal: RoomModelPlacementGoal) -> String {
        switch goal {
        case .sampler: return "Tap the spot where the sampler stands."
        case .hvac(.unknown): return "Tap the center of the vent."
        case .hvac(let type): return "Tap the center of the \(ReviewInspectorFormatter.title(for: type).lowercased()) vent."
        case .referencePoint: return "Tap a fixed landmark, such as the corner of a door."
        case .moveSampler: return "Tap the new spot for the sampler."
        case .moveHVAC: return "Tap the new spot for the vent."
        }
    }

    /// "On the Table, 0.75 m above the floor", "On the ceiling, 3.00 m above the floor". After a nudge the ghost may
    /// no longer touch that surface, so it says "Near". Task b106: with "the", as the sampler's lines say "on the Table";
    /// the parts of the room in lower case, a piece of furniture by the name its label has in the drawing.
    public static func description(of placement: RoomModelPlacement, geometry: RoomGeometry?, locale: Locale = .current) -> String {
        if case .sampler = placement.kind { return samplerDescription(of: placement, geometry: geometry, locale: locale) }
        let place = "\(placement.isNudged ? "Near" : "On") \(sentenceName(of: placement.hit.target))"
        guard let height = DerivedMetrics.heightAboveFloor(of: placement.position, geometry: geometry) else {
            return "\(place). Its height above the floor isn't known."
        }
        return "\(place), \(LocalizedNumberParser.formatMeters(height, locale: locale)) above the floor"
    }

    /// "Intake 1.24 m above the floor, 0.49 m above the Table": the intake is the stored position,
    /// and the second part appears when the surface under it is not the floor. A sampler standing on its
    /// own base on that surface says "on the Table" instead (the owner, 2026-11-06: the intake's few
    /// centimeters over a mattress read as a gap).
    private static func samplerDescription(of placement: RoomModelPlacement, geometry: RoomGeometry?, locale: Locale) -> String {
        guard let height = DerivedMetrics.heightAboveFloor(of: placement.position, geometry: geometry) else {
            return "The intake's height above the floor isn't known."
        }
        var text = "Intake \(LocalizedNumberParser.formatMeters(height, locale: locale)) above the floor"
        if let geometry, let below = SamplerStand.surfaceBelow(placement.position, geometry: geometry) {
            if case .surface(.floor, _) = below.target {} else {
                let baseGap = below.distance - SamplerMount.body(forSamplerType: placement.samplerType).intakeAboveBaseMeters
                if placement.mounting != .onBack, baseGap <= SamplerStand.minimumGapMeters {
                    text += ", on the \(name(of: below.target))"
                } else {
                    text += ", \(LocalizedNumberParser.formatMeters(Double(below.distance), locale: locale)) above the \(name(of: below.target))"
                }
            }
        }
        return text
    }

    /// "Facing the window wall" when the sampler faces a wall with a window or a door squarely
    /// (within 30 degrees), otherwise nil: a direction in degrees would mean nothing to the reader.
    public static func facing(of placement: RoomModelPlacement, geometry: RoomGeometry?) -> String? {
        guard let facing = placement.facing, let geometry else { return nil }
        // Walls only: furniture in the way does not change which wall the device faces.
        let shell = RoomGeometry(source: geometry.source, surfaces: geometry.surfaces, objects: [], capturedAt: geometry.capturedAt)
        guard let hit = RoomModelRaycaster.raycast(origin: placement.position, direction: facing, in: shell),
              abs(simd_dot(hit.normal, facing)) >= cos(Float.pi / 6),
              case .surface(let kind, let id) = hit.target else { return nil }
        let wallID = kind == .wall ? id : geometry.surfaces.first { $0.id == id }?.parentID
        guard let wallID else { return nil }
        let children = geometry.surfaces.filter { $0.parentID == wallID }.map(\.kind)
        if children.contains(.window) { return "Facing the window wall" }
        if children.contains(.door) { return "Facing the door wall" }
        return nil
    }

    /// Task b106: the name inside a sentence, "the ceiling", "the wall", "the Table", "the side of the Table".
    public static func sentenceName(of target: RoomModelHitTarget) -> String {
        switch target {
        case .ceiling, .surface:
            return "the \(name(of: target).lowercased())"
        case .object(let category, _, let face):
            let object = objectName(category)
            switch face {
            case .top: return "the \(object)"
            case .side: return "the side of the \(object)"
            case .bottom: return "the underside of the \(object)"
            }
        }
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
