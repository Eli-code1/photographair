import Foundation

/// Task 35, the owner: information is given when asked for, "but isn't presented in a way that
/// overwhelm". Each screen's first view holds what is needed to act; the rest is one tap away.
/// These decide what goes where; the views only show it.
public enum CalmFirstView {
    /// The first item is the headline, the others go under "More", in their order.
    public static func headlineAndMore(_ items: [String]) -> (headline: String?, more: [String]) {
        (items.first, Array(items.dropFirst()))
    }
}

/// The export check list in one line, with the list itself on request.
public enum ExportChecklistSummary {
    public static func headline(for checks: [ExportCheck]) -> String {
        let styles = checks.map(ExportChecklistRowStyle.style(for:))
        let failed = styles.filter { $0 == .failed }.count
        let warnings = styles.filter { $0 == .note }.count
        if failed > 0 { return failed == 1 ? "1 check failed" : "\(failed) checks failed" }
        // Task 39: notes, not warnings. Every one of these checks has passed.
        if warnings > 0 { return "All checks passed, \(warnings == 1 ? "1 note" : "\(warnings) notes")" }
        return "All checks passed"
    }

    /// The list opens by itself only when a check failed.
    public static func opensByItself(_ checks: [ExportCheck]) -> Bool {
        checks.contains { ExportChecklistRowStyle.style(for: $0) == .failed }
    }
}

extension PlacementGuidanceSuggestion {
    /// The suggestion's one line on the first view: its weakness for a "Best available spot",
    /// otherwise its first two measured facts. The whole sentence is in the row's details.
    public var shortLine: String {
        // Sentences end with ". " or at the end; a decimal point ("3.5 m") is never an end.
        let firstSentence = sentence.components(separatedBy: ". ").first ?? sentence
        if sentence.hasPrefix("Weak on ") {
            return firstSentence.hasSuffix(".") ? firstSentence : firstSentence + "."
        }
        let trimmed = firstSentence.hasSuffix(".") ? String(firstSentence.dropLast()) : firstSentence
        return trimmed.components(separatedBy: ", ").prefix(2).joined(separator: ", ") + "."
    }
}

extension PlacementGuidanceAdvisor {
    /// The fixed note in one line, for the first view. The whole note is in "About This Guidance".
    public static let shortNote = "A suggestion, not a measurement. You decide."
}

extension ReviewInspectorFormatter {
    /// The sampler inspector's first view: type, height, and one line on where it stands.
    public static func samplerFirstRows(_ sampler: SamplerAnnotation, metrics: SamplerMetrics, plan: SamplerDrawingPlan?, locale: Locale = .current) -> [ReviewInspectorRow] {
        var rows = samplerRows(sampler, metrics: metrics, locale: locale).filter { $0.label == "Type" || $0.label == "Height above floor" }
        if let plan, let stands = standsLine(plan) {
            rows.append(ReviewInspectorRow(label: "Stands", value: stands))
        }
        return rows
    }

    /// Everything else of the sampler, for "Details".
    public static func samplerDetailRows(_ sampler: SamplerAnnotation, metrics: SamplerMetrics, plan: SamplerDrawingPlan?, locale: Locale = .current) -> [ReviewInspectorRow] {
        let first = Set(samplerFirstRows(sampler, metrics: metrics, plan: plan, locale: locale).map(\.label))
        let drawing = plan.map { SamplerDrawingPlanner.rows(for: $0, locale: locale) } ?? []
        return (samplerRows(sampler, metrics: metrics, locale: locale) + drawing).filter { !first.contains($0.label) }
    }

    /// The room tab's one line on size: "8.00 m × 6.00 m, 3.00 m high".
    public static func roomSizeLine(_ dimensions: RoomDimensions, locale: Locale = .current) -> String {
        let floor = "\(distance(dimensions.widthMeters, locale: locale)) × \(distance(dimensions.lengthMeters, locale: locale))"
        guard let height = dimensions.heightMeters else { return floor }
        return "\(floor), \(distance(height, locale: locale)) high"
    }

    /// The vent inspector's first view: type, size, and for a supply how it blows.
    public static func hvacFirstRows(_ hvac: HVACAnnotation, locale: Locale = .current) -> [ReviewInspectorRow] {
        hvacRows(hvac, locale: locale).filter { ["Type", "Size", "Discharge pattern"].contains($0.label) }
    }

    public static func hvacDetailRows(_ hvac: HVACAnnotation, locale: Locale = .current) -> [ReviewInspectorRow] {
        let first = Set(hvacFirstRows(hvac, locale: locale).map(\.label))
        return hvacRows(hvac, locale: locale).filter { !first.contains($0.label) }
    }

    private static func standsLine(_ plan: SamplerDrawingPlan) -> String? {
        let surface = plan.support.map { $0.name == "floor" ? "the floor" : "the \($0.name)" }
        switch plan.stance {
        case .standingOnSurface: return surface.map { "On \($0)" }
        case .onStand: return surface.map { "On a tripod on \($0)" }
        case .aboveSurface: return surface.map { "Above \($0), set it down with Move" }
        case .free: return "Outside the room model"
        }
    }
}
