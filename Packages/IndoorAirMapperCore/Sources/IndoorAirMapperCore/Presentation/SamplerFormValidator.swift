import Foundation

/// What the "AIR SAMPLER" form (spec §21) holds before it becomes a `SamplerAnnotation`.
///
/// There is no intake height field: the owner's decision is that the height comes from the 3D
/// reconstruction (height above the floor), never from typing. `SamplerAnnotation.intakeHeightMeters`
/// stays nil; exports carry the derived height above the floor (`height_above_floor_m`).
public struct SamplerFormValues: Equatable, Sendable {
    public var samplerID = ""
    public var samplerType: String? = nil
    public var cartridgeID = ""
    public var notes = ""

    public init(
        samplerID: String = "",
        samplerType: String? = nil,
        cartridgeID: String = "",
        notes: String = ""
    ) {
        self.samplerID = samplerID
        self.samplerType = samplerType
        self.cartridgeID = cartridgeID
        self.notes = notes
    }

    /// The form right after a placement: the type picker starts on the lab's usual sampler.
    public static func newPlacement() -> SamplerFormValues {
        SamplerFormValues(samplerType: SamplerFormValidator.defaultSamplerType)
    }
}

public enum SamplerFormIssue: Equatable, Sendable {
    case samplerIDRequired
    case duplicateSamplerID(String)
}

/// The type picker: the lab's sampler models (the OOTA, designed by a member of the lab, since task 105),
/// or "Other" with the type typed in.
public enum SamplerTypeChoice: String, CaseIterable, Sendable {
    case aerosolSense = "AerosolSense"
    case apollo = "Apollo"
    case oota = "OOTA"
    case other = "Other"

    /// A stored type that is not one of the models (or none) shows as "Other". Matched as the drawing
    /// matches it (`SamplerCatalog.kind`: any case, surrounding spaces ignored), so the picker shows the
    /// type the model is drawn as. A sampler saved under Other with "OOTA" typed in stored "OOTA" (or a
    /// hand typed "oota" before saving matched known types), and reopens as OOTA (task 105).
    public init(samplerType: String?) {
        let key = samplerType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self = SamplerTypeChoice.allCases.first { $0 != .other && $0.rawValue.lowercased() == key } ?? .other
    }

    /// The value to store. For "Other" the typed text, nil when nothing was typed.
    public func storedType(otherText: String) -> String? {
        guard self == .other else { return rawValue }
        let trimmed = otherText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// What to store for a type typed into the "Other" field: trimmed, and a typed name that
    /// equals a known type (case and spaces ignored) becomes that known type. Only called when
    /// saving, so the field keeps exactly what is being typed.
    public static func storedValue(forTyped typed: String?) -> String? {
        let trimmed = typed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        let key = trimmed.lowercased().filter { !$0.isWhitespace }
        return allCases.first { $0.rawValue.lowercased() == key }?.rawValue ?? trimmed
    }

    /// The text for the "Other" field when a stored type is shown.
    public func otherText(from samplerType: String?) -> String {
        self == .other ? (samplerType ?? "") : ""
    }
}

public enum SamplerFormValidator {
    /// The owner's lab uses AerosolSense and InBios Apollo samplers, and the OOTA; any other type is typed.
    public static let knownSamplerTypes = SamplerTypeChoice.allCases.map(\.rawValue)
    public static let defaultSamplerType = SamplerTypeChoice.aerosolSense.rawValue

    /// `locale` is kept for callers; no field of the form is a number any more.
    /// Every issue blocks saving. A duplicate ID in the same room blocks too: two samplers with
    /// one ID cannot be told apart in samplers.csv (field finding, room "Room A"). The same ID in
    /// another room is fine; callers pass only the IDs of this room, without the edited sampler.
    public static func issues(for values: SamplerFormValues, existingSamplerIDs: [String], locale: Locale = .current) -> [SamplerFormIssue] {
        var issues: [SamplerFormIssue] = []

        let trimmedID = values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty {
            issues.append(.samplerIDRequired)
        } else if existingSamplerIDs.contains(where: { Self.normalized($0) == Self.normalized(trimmedID) }) {
            issues.append(.duplicateSamplerID(trimmedID))
        }

        return issues
    }

    /// Design E (review D, H1): what the form shows. A missing ID is said only once Save was
    /// tapped, so a form just opened has no red line; an ID already used is said as soon as typed.
    public static func shownIssues(_ issues: [SamplerFormIssue], saveTapped: Bool) -> [SamplerFormIssue] {
        saveTapped ? issues : issues.filter { $0 != .samplerIDRequired }
    }

    public static func isBlocking(_ issue: SamplerFormIssue) -> Bool {
        switch issue {
        case .duplicateSamplerID, .samplerIDRequired:
            return true
        }
    }

    /// The reason shown in the form.
    public static func message(for issue: SamplerFormIssue) -> String {
        switch issue {
        case .samplerIDRequired: return "Enter a sampler ID."
        case .duplicateSamplerID(let id): return "\(id) is already used in this room. Give this sampler another ID."
        }
    }

    /// IDs used by more than one sampler of a room (older rooms may have them), in first-seen
    /// spelling and order.
    public static func duplicateIDs(in ids: [String]) -> [String] {
        var counts: [String: Int] = [:]
        var firstSpelling: [(key: String, id: String)] = []
        for id in ids {
            let key = normalized(id)
            if counts[key] == nil { firstSpelling.append((key, id.trimmingCharacters(in: .whitespacesAndNewlines))) }
            counts[key, default: 0] += 1
        }
        return firstSpelling.filter { (counts[$0.key] ?? 0) > 1 }.map(\.id)
    }

    /// The quiet line on the room screen for a shared ID.
    public static func duplicateLine(id: String, count: Int) -> String {
        "\(count == 2 ? "Two" : String(count)) samplers share the ID \(id)"
    }

    public static func count(of id: String, in ids: [String]) -> Int {
        ids.filter { normalized($0) == normalized(id) }.count
    }

    /// Case-insensitive and ignores surrounding whitespace, so "AE-104" and "ae-104 " are the same ID.
    private static func normalized(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
