import Foundation
import simd

/// The direction control's state for one vent: the selected choice and side, and the stored
/// values it started from. Stored values are only replaced when the person picks something, so
/// "Custom" values, and values that are close to a choice but not exactly on it, are kept.
public struct VentDirectionForm: Equatable, Sendable {
    public let frame: VentDirectionFrame
    public private(set) var selection: VentDirectionSelection
    private let original: VentDirectionStoredValues
    private let originalSelection: VentDirectionSelection
    /// The choice read from a measured normal that leans away from its surface, nil otherwise.
    private let measuredSelection: VentDirectionSelection?

    public init(frame: VentDirectionFrame, stored: VentDirectionStoredValues, measuredDirection: SIMD3<Float>? = nil) {
        self.frame = frame
        original = stored
        let storedSelection = VentDirectionMapping.selection(for: stored, frame: frame)
        originalSelection = storedSelection
        // Only a vent whose direction was never chosen takes the measurement: a picked choice or
        // Custom values say more than the lean of a normal.
        if storedSelection == .choice(.notSure, side: nil), let measuredDirection {
            measuredSelection = VentDirectionMapping.nearestSelection(to: measuredDirection, frame: frame)
        } else {
            measuredSelection = nil
        }
        selection = measuredSelection ?? storedSelection
    }

    public init(vent: HVACAnnotation) {
        self.init(frame: VentDirectionFrame(vent: vent), stored: VentDirectionStoredValues(vent: vent))
    }

    /// With the room model, the choices are built on the surface the vent lies on
    /// (`VentSurfaceSnap`), and a measured normal that leans from that surface (a register whose
    /// louvers the placement ray hit) preselects the matching choice, "From the measurement".
    public init(vent: HVACAnnotation, geometry: RoomGeometry?) {
        guard let pose = VentSurfaceSnap.pose(for: vent, geometry: geometry) else {
            self.init(vent: vent)
            return
        }
        let columns = vent.transform.simdMatrix.columns
        let frame = VentDirectionFrame(normal: pose.normal, widthAxis: SIMD3(columns.0.x, columns.0.y, columns.0.z))
        let lean = acos(min(1, simd_dot(pose.normal, pose.measuredNormal))) * 180 / .pi
        let leans = lean > VentSurfaceSnapConstants.meaningfulLeanDegrees
        self.init(frame: frame, stored: VentDirectionStoredValues(vent: vent), measuredDirection: leans ? pose.measuredNormal : nil)
    }

    /// True while the selection is the one read from the measurement.
    public var isFromMeasurement: Bool {
        measuredSelection != nil && selection == measuredSelection
    }

    public var choices: [VentDirectionChoice] { VentDirectionChoice.choices(for: frame.surface) }

    public var choice: VentDirectionChoice? {
        if case .choice(let choice, _) = selection { return choice }
        return nil
    }

    public var side: VentDialPosition? {
        if case .choice(_, let side) = selection { return side }
        return nil
    }

    /// A choice that needs a side keeps the side picked so far, or starts at the top of the dial.
    public mutating func choose(_ choice: VentDirectionChoice) {
        selection = .choice(choice, side: choice.needsSide ? (side ?? .top) : nil)
    }

    public mutating func pickSide(_ position: VentDialPosition) {
        guard let choice, choice.needsSide else { return }
        selection = .choice(choice, side: position)
    }

    /// A choice from the measurement counts as edited, so saving stores it.
    public var isEdited: Bool { selection != originalSelection }

    public var storedValues: VentDirectionStoredValues {
        guard isEdited, case .choice(let choice, let side) = selection else { return original }
        return VentDirectionMapping.storedValues(for: choice, side: side, frame: frame)
    }

    public func applied(to vent: HVACAnnotation) -> HVACAnnotation {
        var updated = vent
        let values = storedValues
        updated.dischargePattern = values.dischargePattern
        updated.direction = values.direction
        return updated
    }
}
