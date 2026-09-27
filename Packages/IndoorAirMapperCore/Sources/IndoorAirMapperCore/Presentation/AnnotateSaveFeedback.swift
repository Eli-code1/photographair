import Foundation

/// What the live annotation screen says after each save, so it is obvious that every change is
/// already stored and closing loses nothing (owner: "it should be clearer that it saves").
public enum AnnotateSaveFeedback {
    public static let autosaveNote = "Everything is saved automatically."
    /// How long the confirmation stays on screen before it goes away by itself.
    public static let displaySeconds: TimeInterval = 2

    public enum Item: Equatable, Sendable {
        case sampler(samplerID: String, samplerType: String?)
        case hvac(HVACType)
        case measurement(meters: Double)
        case referencePoint(label: String)
        case photo
        /// An edit, move, or rotate of an existing annotation, named with `name(of:)`.
        case changes(name: String)
        case deletion(name: String)
    }

    public static func text(for item: Item) -> String {
        switch item {
        case .sampler(let samplerID, let samplerType):
            return "Saved: " + samplerName(samplerID: samplerID, samplerType: samplerType)
        case .hvac(let type):
            return "Saved: " + ventName(type)
        case .measurement(let meters):
            return "Saved: measurement " + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), meters) + " m"
        case .referencePoint(let label):
            return "Saved: reference point \(label)"
        case .photo:
            return "Saved: photo"
        case .changes(let name):
            return "Saved: changes to \(name)"
        case .deletion(let name):
            return "Deleted: \(name)"
        }
    }

    /// "Apollo A-01", or "sampler AE-104" when no type was recorded.
    public static func samplerName(samplerID: String, samplerType: String?) -> String {
        let type = samplerType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return type.isEmpty ? "sampler \(samplerID)" : "\(type) \(samplerID)"
    }

    public static func ventName(_ type: HVACType) -> String {
        switch type {
        case .supply: return "supply vent"
        case .returnAir: return "return vent"
        case .exhaust: return "exhaust vent"
        case .unknown: return "HVAC feature"
        }
    }

    /// "2 samplers, 3 vents, 1 photo". Samplers, vents, and photos always appear; measurements
    /// and reference points only once the room has some.
    public static func counts(_ annotations: RoomAnnotations) -> String {
        var parts = [
            counted(annotations.samplers.count, "sampler", "samplers"),
            counted(annotations.hvac.count, "vent", "vents"),
            counted(annotations.photos.count, "photo", "photos"),
        ]
        if !annotations.measurements.isEmpty { parts.append(counted(annotations.measurements.count, "measurement", "measurements")) }
        if !annotations.referencePoints.isEmpty { parts.append(counted(annotations.referencePoints.count, "reference point", "reference points")) }
        return parts.joined(separator: ", ")
    }

    private static func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}
