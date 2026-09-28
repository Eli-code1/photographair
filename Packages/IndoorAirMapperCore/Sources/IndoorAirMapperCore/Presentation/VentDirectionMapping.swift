import Foundation
import simd

/// What a vent stores about the way it blows (spec §41).
public struct VentDirectionStoredValues: Equatable, Sendable {
    public var dischargePattern: DischargePattern
    public var direction: CodableVector3?
    /// "To two sides": the air also leaves opposite to `direction`.
    public var blowsBothWays: Bool

    public init(dischargePattern: DischargePattern, direction: CodableVector3?, blowsBothWays: Bool = false) {
        self.dischargePattern = dischargePattern
        self.direction = direction
        self.blowsBothWays = blowsBothWays
    }

    public init(vent: HVACAnnotation) {
        self.init(dischargePattern: vent.dischargePattern, direction: vent.direction, blowsBothWays: vent.blowsBothWays == true)
    }

    /// Writes these values onto a vent. `blowsBothWays` is stored only when true, so files of
    /// vents that blow one way are unchanged.
    public func apply(to vent: inout HVACAnnotation) {
        vent.dischargePattern = dischargePattern
        vent.direction = direction
        vent.blowsBothWays = blowsBothWays ? true : nil
    }

    /// Nothing known about the way the air goes.
    public static let none = VentDirectionStoredValues(dischargePattern: .unknown, direction: nil)

    /// Only a supply blows air (spec §41): any other vent stores no pattern and no direction.
    public func forType(_ type: HVACType) -> VentDirectionStoredValues {
        type == .supply ? self : .none
    }
}

/// Between the plain choices of the direction control and the stored pattern and direction.
///
/// The file format has one direction per vent, and its patterns are downward, four way, linear,
/// custom, and unknown (fixed by the shared contract). So:
/// - "Straight down" is `downward`, "To all sides" is `fourWay`, "Not sure" is `unknown`, all
///   without a direction, as the airflow estimate already reads them.
/// - Every other choice stores its direction, with `linear` ("Linear / directional").
/// - "To two sides" stores `custom` with the direction of the picked side and `blowsBothWays`.
///   There is no two way pattern, and `custom` with a direction keeps it apart from "To one
///   side" also in files written before `blowsBothWays` existed.
public enum VentDirectionMapping {
    public static func storedValues(for choice: VentDirectionChoice, side: VentDialPosition?, frame: VentDirectionFrame) -> VentDirectionStoredValues {
        let up = SIMD3<Float>(0, 1, 0)
        let n = frame.normal
        let tilt = VentDirectionConstants.tiltDegrees * .pi / 180
        let along = VentDirectionConstants.alongWallDegrees * .pi / 180
        let sideDirection = frame.direction(of: side ?? .top)
        func directional(_ vector: SIMD3<Float>, _ pattern: DischargePattern = .linear, bothWays: Bool = false) -> VentDirectionStoredValues {
            VentDirectionStoredValues(dischargePattern: pattern, direction: CodableVector3(simd_normalize(vector)), blowsBothWays: bothWays)
        }
        switch choice {
        case .straightDown: return VentDirectionStoredValues(dischargePattern: .downward, direction: nil)
        case .toAllSides: return VentDirectionStoredValues(dischargePattern: .fourWay, direction: nil)
        case .notSure: return VentDirectionStoredValues(dischargePattern: .unknown, direction: nil)
        case .toOneSide: return directional(sideDirection)
        case .toTwoSides: return directional(sideDirection, .custom, bothWays: true)
        case .straightOut, .straightUp: return directional(n)
        case .outAndDown: return directional(cos(tilt) * n - sin(tilt) * up)
        case .outAndUp: return directional(cos(tilt) * n + sin(tilt) * up)
        case .alongWallLeft: return directional(cos(along) * n - sin(along) * frame.dialRight)
        case .alongWallRight: return directional(cos(along) * n + sin(along) * frame.dialRight)
        case .upAndToOneSide: return directional(cos(tilt) * n + sin(tilt) * sideDirection)
        }
    }

    /// The choice that stored values stand for on this vent's surface, or `.custom`.
    public static func selection(for stored: VentDirectionStoredValues, frame: VentDirectionFrame) -> VentDirectionSelection {
        for choice in VentDirectionChoice.choices(for: frame.surface) {
            let sides: [VentDialPosition?] = choice.needsSide ? VentDialPosition.allCases : [nil]
            for side in sides where matches(stored, storedValues(for: choice, side: side, frame: frame), choice: choice) {
                return .choice(choice, side: side)
            }
        }
        // Before this control, a wall or floor slot with no chosen direction was stored as
        // linear alone, which the airflow estimate reads as straight out of the surface.
        if stored.dischargePattern == .linear, stored.direction == nil {
            if frame.surface == .wall { return .choice(.straightOut, side: nil) }
            if frame.surface == .floor { return .choice(.straightUp, side: nil) }
        }
        return .custom
    }

    /// The choice on this surface whose direction is nearest to `direction`. Choices without a
    /// direction ("To all sides", "Not sure") are not candidates; "Straight down" counts as down.
    static func nearestSelection(to direction: SIMD3<Float>, frame: VentDirectionFrame) -> VentDirectionSelection? {
        guard let target = VentDirectionFrame.unit(direction) else { return nil }
        var best: (selection: VentDirectionSelection, alignment: Float)?
        for choice in VentDirectionChoice.choices(for: frame.surface) {
            let sides: [VentDialPosition?] = choice.needsSide ? VentDialPosition.allCases : [nil]
            for side in sides {
                let stored = storedValues(for: choice, side: side, frame: frame)
                let vector = stored.direction?.simd ?? (choice == .straightDown ? SIMD3(0, -1, 0) : nil)
                guard let vector else { continue }
                let alignment = simd_dot(simd_normalize(vector), target)
                if best == nil || alignment > (best?.alignment ?? -2) {
                    best = (.choice(choice, side: side), alignment)
                }
            }
        }
        return best?.selection
    }

    private static func matches(_ stored: VentDirectionStoredValues, _ candidate: VentDirectionStoredValues, choice: VentDirectionChoice) -> Bool {
        guard stored.dischargePattern == candidate.dischargePattern else { return false }
        switch (stored.direction, candidate.direction) {
        case (nil, nil):
            return true
        case let (stored?, candidate?):
            return isClose(stored.simd, candidate.simd)
        case let (stored?, nil):
            // "Straight down" with the down direction spelled out, as the demo room stores it.
            return choice == .straightDown && isClose(stored.simd, SIMD3(0, -1, 0))
        case (nil, _?):
            return false
        }
    }

    private static func isClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        guard let a = VentDirectionFrame.unit(a), let b = VentDirectionFrame.unit(b) else { return false }
        return simd_dot(a, b) >= cos(VentDirectionConstants.matchToleranceDegrees * .pi / 180)
    }
}
