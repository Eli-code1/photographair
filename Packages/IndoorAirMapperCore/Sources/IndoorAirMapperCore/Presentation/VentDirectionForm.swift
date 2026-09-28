import Foundation

/// The direction control's state for one vent: the selected choice and side, and the stored
/// values it started from. Stored values are only replaced when the person picks something, so
/// "Custom" values, and values that are close to a choice but not exactly on it, are kept.
public struct VentDirectionForm: Equatable, Sendable {
    public let frame: VentDirectionFrame
    public private(set) var selection: VentDirectionSelection
    private let original: VentDirectionStoredValues
    private let originalSelection: VentDirectionSelection

    public init(frame: VentDirectionFrame, stored: VentDirectionStoredValues) {
        self.frame = frame
        original = stored
        originalSelection = VentDirectionMapping.selection(for: stored, frame: frame)
        selection = originalSelection
    }

    public init(vent: HVACAnnotation) {
        self.init(frame: VentDirectionFrame(vent: vent), stored: VentDirectionStoredValues(vent: vent))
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
