import Foundation

/// What the "AIR SAMPLER" form (spec §21) holds before it becomes a `SamplerAnnotation`.
/// Text fields, not parsed values, so the form can show exactly what the person typed
/// (including an in-progress or locale-formatted number) until they save.
public struct SamplerFormValues: Equatable, Sendable {
    public var samplerID = ""
    public var samplerType: String? = nil
    public var intakeHeightText = ""
    public var cartridgeID = ""
    public var notes = ""

    public init(
        samplerID: String = "",
        samplerType: String? = nil,
        intakeHeightText: String = "",
        cartridgeID: String = "",
        notes: String = ""
    ) {
        self.samplerID = samplerID
        self.samplerType = samplerType
        self.intakeHeightText = intakeHeightText
        self.cartridgeID = cartridgeID
        self.notes = notes
    }
}

public enum SamplerFormIssue: Equatable, Sendable {
    case samplerIDRequired
    case duplicateSamplerID(String)
    case intakeHeightNotANumber
    case intakeHeightOutOfRange
}

public enum SamplerFormValidator {
    public static let knownSamplerTypes = ["AerosolSense", "Other"]

    /// A plausible range for an intake height inside a room (spec §21 example: 1.24 m).
    private static let intakeHeightRangeMeters = 0.0...10.0

    /// A duplicate ID is a warning: it does not block saving, because two samplers can
    /// legitimately share a label during a mistake the researcher wants to fix later.
    /// Every other issue blocks saving.
    public static func issues(for values: SamplerFormValues, existingSamplerIDs: [String], locale: Locale = .current) -> [SamplerFormIssue] {
        var issues: [SamplerFormIssue] = []

        let trimmedID = values.samplerID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty {
            issues.append(.samplerIDRequired)
        } else if existingSamplerIDs.contains(where: { Self.normalized($0) == Self.normalized(trimmedID) }) {
            issues.append(.duplicateSamplerID(trimmedID))
        }

        let intakeText = values.intakeHeightText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !intakeText.isEmpty {
            if let parsed = LocalizedNumberParser.parseMeters(intakeText, locale: locale) {
                if !intakeHeightRangeMeters.contains(parsed) {
                    issues.append(.intakeHeightOutOfRange)
                }
            } else {
                issues.append(.intakeHeightNotANumber)
            }
        }

        return issues
    }

    public static func isBlocking(_ issue: SamplerFormIssue) -> Bool {
        switch issue {
        case .duplicateSamplerID:
            return false
        case .samplerIDRequired, .intakeHeightNotANumber, .intakeHeightOutOfRange:
            return true
        }
    }

    /// Case-insensitive and ignores surrounding whitespace, so "AE-104" and "ae-104 " are the same ID.
    private static func normalized(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
