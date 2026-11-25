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
    /// Review of task 96, L10: the box of the room model's surfaces, when there is one.
    private let roomMin: SIMD3<Float>?
    private let roomMax: SIMD3<Float>?

    public static let issueMessage = "Enter X, Y, and Z as numbers in meters."
    /// Review of task 96, L10: a number that is fine as a number but puts the thing far from the room ("125" for "1.25").
    public static let farFromTheRoomMessage = "Check X, Y, and Z: that spot is far from the room."

    /// `room` judges a typed position by the room model's surfaces (`farFromTheRoomMeters` around their box); without
    /// one, by `maximumCoordinateMeters` from where the scan started.
    public init(position: SIMD3<Float>, locale: Locale = .current, room: RoomGeometry? = nil) {
        let texts = [position.x, position.y, position.z].map { ReviewNumberText.editable(Double($0), locale: locale) }
        xText = texts[0]
        yText = texts[1]
        zText = texts[2]
        originalTexts = texts
        roomMin = room?.boundsMin
        roomMax = room?.boundsMax
    }

    public var isEdited: Bool {
        [xText, yText, zText] != originalTexts
    }

    /// Audit PRES-10: without a room model, a coordinate farther than this from where the scan started is a typing slip
    /// ("125" for "1.25").
    public static let maximumCoordinateMeters: Double = 50
    /// Review of task 96, L10: with a room model, a position farther than this outside the box of its surfaces (a hall
    /// or a gym scanned from one end included) is a typing slip; a spot just past a wall or through a door is not.
    public static let farFromTheRoomMeters: Float = 3

    /// The typed numbers as a position, whatever room they fall in. Nil when one isn't a number.
    private func typedPosition(locale: Locale) -> SIMD3<Float>? {
        let values = [xText, yText, zText].compactMap { LocalizedNumberParser.parseMeters($0, locale: locale) }
        guard values.count == 3, values.allSatisfy({ $0.isFinite && abs($0) <= Double(Float.greatestFiniteMagnitude) }) else { return nil }
        let position = SIMD3<Float>(Float(values[0]), Float(values[1]), Float(values[2]))
        return SpatialMath.isFinite(position) ? position : nil
    }

    private func isFarFromTheRoom(_ position: SIMD3<Float>) -> Bool {
        if let roomMin, let roomMax {
            let outside = simd_max(simd_max(roomMin - position, position - roomMax), .zero)
            return simd_length(outside) > Self.farFromTheRoomMeters
        }
        return [position.x, position.y, position.z].contains { abs(Double($0)) > Self.maximumCoordinateMeters }
    }

    public func parsedPosition(locale: Locale = .current) -> SIMD3<Float>? {
        guard let position = typedPosition(locale: locale), !isFarFromTheRoom(position) else { return nil }
        return position
    }

    /// Audit PRES-10: only an edited position can have an issue, so Save stays on when the fields are hidden or untouched.
    public func issue(locale: Locale = .current) -> String? {
        guard isEdited else { return nil }
        guard let position = typedPosition(locale: locale) else { return Self.issueMessage }
        return isFarFromTheRoom(position) ? Self.farFromTheRoomMessage : nil
    }

    /// Audit PRES-10: nil when nothing was edited; an edited position that can't be used throws, so the save says so
    /// instead of closing as if it had saved.
    public func editedTransform(from original: SpatialTransform, locale: Locale = .current) throws -> SpatialTransform? {
        guard isEdited else { return nil }
        guard let moved = movedTransform(from: original, locale: locale) else {
            throw PersistenceError.invalidData(reason: issue(locale: locale) ?? Self.issueMessage)
        }
        return moved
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
            cartridgeID: sampler.cartridgeID ?? "",
            notes: sampler.notes ?? ""
        )
    }
}

/// The HVAC edit form in the 3D review: type, size, the way the air blows (supplies only, spec §41), and notes.
public struct ReviewHVACForm: Equatable, Sendable {
    public var type: HVACType
    /// Set with sliders, so it is always a valid size or "not known".
    public var size: VentSizeForm
    /// Pattern and direction, picked from plain choices (`VentDirectionMapping`).
    public var direction: VentDirectionForm
    public var notes: String
    /// Task 66: the answer to "Does air come out of it, or go in?", with "More" for a finer type.
    /// Setting it sets `type`.
    public var airChoice: VentAirChoice {
        didSet {
            type = airChoice.storedType(shape: .rectangle)
            answerWasChosen = true
        }
    }
    /// An older vent opens with the answer its type stands for; it is stored only once chosen.
    private var answerWasChosen = false

    /// `geometry` lets the direction control use the surface the vent lies on (`VentDirectionForm`).
    public init(hvac: HVACAnnotation, geometry: RoomGeometry? = nil) {
        type = hvac.type
        size = VentSizeForm(hvac: hvac)
        direction = VentDirectionForm(vent: hvac, geometry: geometry)
        notes = hvac.notes ?? ""
        airChoice = VentAirChoice(type: hvac.type, answer: hvac.airAnswer)
    }

    public var asksDirection: Bool { type == .supply }

    /// The annotation with the form applied. A size that was not touched keeps its stored value exactly.
    public func applied(to hvac: HVACAnnotation) -> HVACAnnotation {
        var updated = size.applied(to: hvac)
        updated.type = type
        if answerWasChosen { updated.airAnswer = airChoice.answer }
        // A vent that is not a supply has no direction (spec §41), also when it was one a moment ago.
        (asksDirection ? direction.storedValues : .none).forType(type).apply(to: &updated)
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        return updated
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
