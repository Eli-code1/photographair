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
    /// Cleared once the person picks, even the same choice: it is then their choice.
    private var measuredSelection: VentDirectionSelection?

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
    /// Task b111: a vent saved with a tilt is framed on its tilted plate, so "Straight out" is straight out of the
    /// slanted grate, and its lean is the plate's own, never a choice.
    public init(vent: HVACAnnotation, geometry: RoomGeometry?) {
        guard let pose = VentSurfaceSnap.pose(for: vent, geometry: geometry) else {
            self.init(vent: vent)
            return
        }
        let columns = vent.transform.simdMatrix.columns
        // Fix round 2 (review finding 6): the choices of the surface the plate lies on, even when its tilt leans it
        // toward another (a soffit tilted 45 degrees from the wall keeps the wall's choices).
        let frame = VentDirectionFrame(normal: pose.plateNormal, widthAxis: SIMD3(columns.0.x, columns.0.y, columns.0.z), surface: pose.surface)
        let lean = acos(min(1, simd_dot(pose.plateNormal, pose.measuredNormal))) * 180 / .pi
        let leans = lean > VentSurfaceSnapConstants.meaningfulLeanDegrees
        let onSurface = VentDirectionForm(frame: frame, stored: VentDirectionStoredValues(vent: vent), measuredDirection: leans ? pose.measuredNormal : nil)
        // Audit PRES-6: a direction chosen on the camera screen was framed on the measured normal (the louvers read 28
        // to 32 degrees off the wall), so on the wall's own frame it fits no choice. When it fits one on the frame it
        // was chosen on, that frame is shown, so the row says what the person chose, not "Custom".
        if onSurface.selection == .custom, vent.plateTiltDegrees == nil {
            let asChosen = VentDirectionForm(vent: vent)
            if asChosen.selection != .custom {
                self = asChosen
                return
            }
        }
        self = onSurface
    }

    /// A vent being placed: nothing chosen yet ("Not sure"), on the surface of its measured normal.
    /// `transform` is the pose it will be saved with, so the dial matches the saved vent.
    public static func newPlacement(transform: SpatialTransform, normal: SIMD3<Float>?) -> VentDirectionForm {
        VentDirectionForm(frame: VentDirectionFrame(normal: normal, widthAxis: widthAxis(of: transform)), stored: .none)
    }

    /// A detected candidate in the confirm sheet, framed by the pose the confirm will save.
    public init(candidate: HVACCandidate) {
        let transform = (try? candidate.confirmedTransform()) ?? .identity
        self.init(frame: VentDirectionFrame(normal: candidate.normal.simd, widthAxis: Self.widthAxis(of: transform)), stored: .none)
    }

    /// The same choice and side on a new pose of the vent being placed (after "Measure Size" the
    /// vent is turned to its edges). A choice that does not exist on the new surface becomes "Not sure".
    public func reframed(transform: SpatialTransform, normal: SIMD3<Float>?) -> VentDirectionForm {
        var moved = VentDirectionForm.newPlacement(transform: transform, normal: normal)
        if let choice, moved.choices.contains(choice) {
            moved.choose(choice)
            if let side { moved.pickSide(side) }
        }
        return moved
    }

    private static func widthAxis(of transform: SpatialTransform) -> SIMD3<Float> {
        let column = transform.simdMatrix.columns.0
        return SIMD3(column.x, column.y, column.z)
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
        measuredSelection = nil
        selection = .choice(choice, side: choice.needsSide ? (side ?? .top) : nil)
    }

    public mutating func pickSide(_ position: VentDialPosition) {
        guard let choice, choice.needsSide else { return }
        measuredSelection = nil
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
        storedValues.apply(to: &updated)
        return updated
    }
}
