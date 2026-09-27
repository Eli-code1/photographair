import Foundation
import simd

/// Editing positions as typed X/Y/Z in the 3D review (D8). The fields start with the stored values
/// and a transform is only produced when the person actually changed one, so opening the form and
/// saving it never rounds a LiDAR position to the precision of a text field.
public struct ReviewPositionForm: Equatable, Sendable {
    public var xText: String
    public var yText: String
    public var zText: String
    private let originalTexts: [String]

    public static let issueMessage = "Enter X, Y, and Z as numbers in meters."

    public init(position: SIMD3<Float>, locale: Locale = .current) {
        let texts = [position.x, position.y, position.z].map { ReviewNumberText.editable(Double($0), locale: locale) }
        xText = texts[0]
        yText = texts[1]
        zText = texts[2]
        originalTexts = texts
    }

    public var isEdited: Bool {
        [xText, yText, zText] != originalTexts
    }

    public func parsedPosition(locale: Locale = .current) -> SIMD3<Float>? {
        let values = [xText, yText, zText].compactMap { LocalizedNumberParser.parseMeters($0, locale: locale) }
        guard values.count == 3 else { return nil }
        return SIMD3<Float>(Float(values[0]), Float(values[1]), Float(values[2]))
    }

    public func issue(locale: Locale = .current) -> String? {
        parsedPosition(locale: locale) == nil ? Self.issueMessage : nil
    }

    /// The original transform with only its position replaced, or nil when nothing was edited or
    /// the text is not a valid position. Orientation is kept because typing a position says nothing
    /// about which way the object faces.
    public func movedTransform(from original: SpatialTransform, locale: Locale = .current) -> SpatialTransform? {
        guard isEdited, let position = parsedPosition(locale: locale) else { return nil }
        do {
            return try original.settingPosition(position)
        } catch {
            return nil
        }
    }
}

public enum ReviewSamplerForm {
    /// Pre-fills the sampler form with what is stored, in the device's number format.
    public static func values(from sampler: SamplerAnnotation, locale: Locale = .current) -> SamplerFormValues {
        SamplerFormValues(
            samplerID: sampler.samplerID,
            samplerType: sampler.samplerType,
            intakeHeightText: sampler.intakeHeightMeters.map { ReviewNumberText.editable($0, locale: locale) } ?? "",
            cartridgeID: sampler.cartridgeID ?? "",
            notes: sampler.notes ?? ""
        )
    }
}

public enum ReviewHVACFormIssue: Equatable, Sendable {
    case widthInvalid, heightInvalid
}

/// The HVAC edit form in the 3D review: type, size, discharge pattern (supplies only, spec §41), and notes.
public struct ReviewHVACForm: Equatable, Sendable {
    public var type: HVACType
    public var widthText: String
    public var heightText: String
    public var dischargePattern: DischargePattern
    public var notes: String
    private let originalWidthText: String
    private let originalHeightText: String

    public init(hvac: HVACAnnotation, locale: Locale = .current) {
        type = hvac.type
        widthText = hvac.widthMeters.map { ReviewNumberText.editable($0, locale: locale) } ?? ""
        heightText = hvac.heightMeters.map { ReviewNumberText.editable($0, locale: locale) } ?? ""
        dischargePattern = hvac.dischargePattern
        notes = hvac.notes ?? ""
        originalWidthText = widthText
        originalHeightText = heightText
    }

    public var asksDischargePattern: Bool { type == .supply }

    public func issues(locale: Locale = .current) -> [ReviewHVACFormIssue] {
        var issues: [ReviewHVACFormIssue] = []
        if case .invalid = Self.size(widthText, locale: locale) { issues.append(.widthInvalid) }
        if case .invalid = Self.size(heightText, locale: locale) { issues.append(.heightInvalid) }
        return issues
    }

    public static func message(for issue: ReviewHVACFormIssue) -> String {
        switch issue {
        case .widthInvalid: return "Width must be a number of meters greater than 0."
        case .heightInvalid: return "Height must be a number of meters greater than 0."
        }
    }

    /// The annotation with the form applied, or nil when a size is invalid. A size whose text was
    /// not touched keeps its stored value exactly.
    public func applied(to hvac: HVACAnnotation, locale: Locale = .current) -> HVACAnnotation? {
        guard issues(locale: locale).isEmpty else { return nil }
        var updated = hvac
        updated.type = type
        updated.dischargePattern = asksDischargePattern ? dischargePattern : .unknown
        if widthText != originalWidthText, case .value(let width) = Self.size(widthText, locale: locale) {
            updated.widthMeters = width
        }
        if heightText != originalHeightText, case .value(let height) = Self.size(heightText, locale: locale) {
            updated.heightMeters = height
        }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        return updated
    }

    private enum SizeText { case value(Double?), invalid }

    private static func size(_ text: String, locale: Locale) -> SizeText {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .value(nil) }
        guard let meters = LocalizedNumberParser.parseMeters(text, locale: locale), meters > 0 else { return .invalid }
        return .value(meters)
    }
}

enum ReviewNumberText {
    /// Up to 4 decimals (0.1 mm), no trailing zeros, no grouping, in the locale's decimal separator.
    static func editable(_ value: Double, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 4
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
