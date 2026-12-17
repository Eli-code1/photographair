import Foundation

/// A size the app measured (the outline, the three corners, what it saw during the scan) or one
/// the person pulled into shape on the outline.
public struct VentMeasuredSize: Equatable, Sendable {
    public let widthMeters: Double
    public let heightMeters: Double
    public let source: VentSizeSource

    public init(widthMeters: Double, heightMeters: Double, source: VentSizeSource) {
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.source = source
    }
}

/// Width, height and where they came from, for the one save. All nil when the size is not known.
public struct VentSizeToSave: Equatable, Sendable {
    public let widthMeters: Double?
    public let heightMeters: Double?
    public let source: VentSizeSource?

    public init(widthMeters: Double?, heightMeters: Double?, source: VentSizeSource?) {
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.source = source
    }

    public static let none = VentSizeToSave(widthMeters: nil, heightMeters: nil, source: nil)
}

/// The words of the short vent form.
public enum VentFormText {
    public static let sizeTitle = "Size"
    public static let change = "Change"
    public static let done = "Done"
    public static let notKnown = "Not known"
    public static let directionTitle = "Direction"

    /// The folded Direction row shows the choice in one line.
    public static func directionValue(_ form: VentDirectionForm) -> String { form.selection.title }
}

/// Design D (review D, rank 8, H6, H7): the size row of a new vent. The measured size is shown as
/// a value with "Change"; Change unfolds the sliders and the common sizes, which start on the
/// measured size. The measurement is saved until the person moves a slider or picks a size.
public struct VentFormSize: Equatable, Sendable {
    public private(set) var measured: VentMeasuredSize?
    public var entered: VentSizeForm
    public private(set) var isOpen: Bool
    private let transform: SpatialTransform

    public init(transform: SpatialTransform, measured: VentMeasuredSize? = nil) {
        self.transform = transform
        self.measured = measured
        entered = Self.form(for: measured, transform: transform)
        isOpen = false
    }

    /// A new measurement replaces what was set by hand and folds the sliders again.
    public mutating func setMeasured(_ size: VentMeasuredSize?) {
        measured = size
        entered = Self.form(for: size, transform: transform)
        isOpen = false
    }

    /// "Change" and "Done".
    public mutating func toggle() { isOpen.toggle() }

    /// Opens the sliders, for "Set Size Myself".
    public mutating func open() { isOpen = true }

    public var linkTitle: String { isOpen ? VentFormText.done : VentFormText.change }

    /// The person's sliders count once they moved them, or always when nothing was measured.
    private var usesEntered: Bool { measured == nil || entered.isEdited }

    public var value: String {
        let save = toSave
        guard let width = save.widthMeters, let height = save.heightMeters else { return VentFormText.notKnown }
        return VentOutlineTexts.size(widthMeters: width, heightMeters: height)
    }

    /// Under the value while it is the measurement: measured by the app, or set by the person on the outline.
    public var note: String? {
        guard let measured, !usesEntered else { return nil }
        return measured.source == .measuredByApp ? VentOutlineTexts.measuredNote : VentOutlineTexts.setByYouNote
    }

    public var toSave: VentSizeToSave {
        if let measured, !usesEntered {
            return VentSizeToSave(widthMeters: measured.widthMeters, heightMeters: measured.heightMeters, source: measured.source)
        }
        guard entered.isKnown else { return .none }
        return VentSizeToSave(
            widthMeters: LengthSliderScale.meters(fromCentimeters: entered.centimeters(.width)),
            heightMeters: LengthSliderScale.meters(fromCentimeters: entered.centimeters(.height)),
            source: .userEntered
        )
    }

    private static func form(for size: VentMeasuredSize?, transform: SpatialTransform) -> VentSizeForm {
        var vent = VentSizeForm.unmeasuredAnnotation(transform: transform)
        guard let size else { return VentSizeForm(hvac: vent) }
        vent.widthMeters = size.widthMeters
        vent.heightMeters = size.heightMeters
        vent.sizeSource = size.source
        return VentSizeForm(hvac: vent)
    }
}
