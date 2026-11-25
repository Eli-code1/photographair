import Foundation

public enum VentSizeSide: Sendable, CaseIterable {
    case width, height
}

/// The vent size in a form: a "size known" switch and whole centimeters for the two sliders.
///
/// The stored meters are kept exactly for every side the person did not change, so opening and
/// saving never rounds a measured size. A size the app measured (three corner taps in AR, or the
/// automatic detection) is remembered, so "Back to Measured" restores the measurement itself.
public struct VentSizeForm: Equatable, Sendable {
    /// Where the sliders start when a size is switched on for a vent without one.
    public static let defaultCentimeters = 30

    public var isKnown: Bool
    public private(set) var widthCentimeters: Int
    public private(set) var heightCentimeters: Int

    private let originalWidthMeters: Double?
    private let originalHeightMeters: Double?
    private let originalIsKnown: Bool
    private let originalWidthCentimeters: Int
    private let originalHeightCentimeters: Int
    private let isMeasuredByApp: Bool

    /// The form for a vent that has no size yet, for example one placed a moment ago.
    public static func unmeasured(type: HVACType, transform: SpatialTransform) -> VentSizeForm {
        VentSizeForm(hvac: unmeasuredAnnotation(type: type, transform: transform))
    }

    /// A vent without a size, only to build a form from.
    static func unmeasuredAnnotation(type: HVACType = .unknown, transform: SpatialTransform) -> HVACAnnotation {
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let date = Date(timeIntervalSince1970: 0)
        return HVACAnnotation(type: type, transform: transform, detectionMethod: .manual, detectionScore: nil, userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance)
    }

    public init(hvac: HVACAnnotation) {
        originalWidthMeters = hvac.widthMeters
        originalHeightMeters = hvac.heightMeters
        let width = hvac.widthMeters.map(LengthSliderScale.centimeters(fromMeters:))
        let height = hvac.heightMeters.map(LengthSliderScale.centimeters(fromMeters:))
        originalIsKnown = width != nil && height != nil
        originalWidthCentimeters = width ?? Self.defaultCentimeters
        originalHeightCentimeters = height ?? Self.defaultCentimeters
        isKnown = originalIsKnown
        widthCentimeters = originalWidthCentimeters
        heightCentimeters = originalHeightCentimeters
        isMeasuredByApp = originalIsKnown && Self.sizeWasMeasuredByApp(hvac)
    }

    public func centimeters(_ side: VentSizeSide) -> Int {
        side == .width ? widthCentimeters : heightCentimeters
    }

    /// Sets one side, kept inside the slider range.
    public mutating func set(_ side: VentSizeSide, centimeters: Int) {
        let value = LengthSliderScale.clamped(centimeters)
        switch side {
        case .width: widthCentimeters = value
        case .height: heightCentimeters = value
        }
    }

    /// The minus and plus buttons: `steps` slider steps, kept inside the range.
    public mutating func step(_ side: VentSizeSide, by steps: Int) {
        // Audit PRES-11: from where it is, so a size above the slider's end is not cut to it.
        let value = LengthSliderScale.stepped(centimeters(side), by: steps)
        switch side {
        case .width: widthCentimeters = value
        case .height: heightCentimeters = value
        }
    }

    public mutating func choose(_ size: VentCommonSize) {
        isKnown = true
        set(.width, centimeters: size.widthCentimeters)
        set(.height, centimeters: size.heightCentimeters)
    }

    private var isAtOriginal: Bool {
        isKnown == originalIsKnown && widthCentimeters == originalWidthCentimeters && heightCentimeters == originalHeightCentimeters
    }

    public var isEdited: Bool { !isAtOriginal }

    /// "Measured by the app" is shown while the form holds the app's measurement.
    public var showsMeasuredNote: Bool { isMeasuredByApp && isAtOriginal }

    /// "Back to Measured" is offered once the person changed a measured size.
    public var canReturnToMeasured: Bool { isMeasuredByApp && !isAtOriginal }

    public mutating func returnToMeasured() {
        guard isMeasuredByApp else { return }
        isKnown = true
        widthCentimeters = originalWidthCentimeters
        heightCentimeters = originalHeightCentimeters
    }

    /// The annotation with this size. Unchanged when nothing was edited.
    public func applied(to hvac: HVACAnnotation) -> HVACAnnotation {
        guard isEdited else { return hvac }
        var updated = hvac
        guard isKnown else {
            updated.widthMeters = nil
            updated.heightMeters = nil
            updated.sizeSource = nil
            return updated
        }
        let widthIsOriginal = originalIsKnown && widthCentimeters == originalWidthCentimeters
        let heightIsOriginal = originalIsKnown && heightCentimeters == originalHeightCentimeters
        updated.widthMeters = widthIsOriginal ? originalWidthMeters : LengthSliderScale.meters(fromCentimeters: widthCentimeters)
        updated.heightMeters = heightIsOriginal ? originalHeightMeters : LengthSliderScale.meters(fromCentimeters: heightCentimeters)
        updated.sizeSource = .userEntered
        return updated
    }

    /// Files written before `sizeSource` existed are inferred: until then a manual vent got a size
    /// only from the three corner taps in AR, and an automatic one only from the detection. A size
    /// typed later in the old text fields cannot be told apart, which errs toward the note.
    static func sizeWasMeasuredByApp(_ hvac: HVACAnnotation) -> Bool {
        if let source = hvac.sizeSource { return source == .measuredByApp }
        return hvac.detectionMethod == .visionAutomatic || hvac.provenance.placementMethod == .lidarRaycast
    }
}
