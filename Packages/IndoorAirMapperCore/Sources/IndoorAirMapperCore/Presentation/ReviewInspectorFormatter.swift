import Foundation
import simd

/// One labeled line in a review panel, for example ("Nearest supply", "2.50 m").
public struct ReviewInspectorRow: Equatable, Sendable, Identifiable {
    public var label: String
    public var value: String
    public var id: String { label }

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Text for the 3D review inspector and room summary (spec §55, §56). A missing value is always
/// shown as words ("Unknown", "Not recorded"), never as 0, so an unknown is never mistaken
/// for a measurement. Audit PRES-13: "Unknown", not "Not available" (the voice rule).
public enum ReviewInspectorFormatter {
    public static let unknown = "Unknown"
    public static let notRecorded = "Not recorded"

    public static func positionLines(_ position: SIMD3<Float>, locale: Locale = .current) -> [String] {
        [("X", position.x), ("Y", position.y), ("Z", position.z)].map { axis, value in
            "\(axis) \(LocalizedNumberParser.formatMeters(Double(value), locale: locale))"
        }
    }

    public static func position(_ position: SIMD3<Float>, locale: Locale = .current) -> String {
        positionLines(position, locale: locale).joined(separator: ", ")
    }

    public static func distance(_ meters: Double?, locale: Locale = .current) -> String {
        guard let meters else { return unknown }
        return LocalizedNumberParser.formatMeters(meters, locale: locale)
    }

    /// The text drawn on an HVAC marker in the 3D view.
    public static func markerLabel(for type: HVACType) -> String {
        switch type {
        case .supply: return "SUPPLY"
        case .returnAir: return "RETURN"
        case .exhaust: return "EXHAUST"
        case .unknown: return AppWords.ventMarkerLabel
        }
    }

    public static func title(for type: HVACType) -> String {
        switch type {
        case .supply: return "Supply"
        case .returnAir: return "Return"
        case .exhaust: return "Exhaust"
        case .unknown: return "Unknown"
        }
    }

    public static func title(for pattern: DischargePattern) -> String {
        switch pattern {
        case .downward: return "Downward"
        case .fourWay: return "Four-way"
        case .linear: return "Linear / directional"
        case .custom: return "Custom"
        case .unknown: return "Unknown"
        }
    }

    /// How the position was obtained, so a typed position is never read as a LiDAR hit (spec §4, D8).
    public static func title(for method: PlacementMethod) -> String {
        switch method {
        case .lidarRaycast: return "Placed with the camera"
        case .visionProjection: return "Found during the scan"
        case .manualEntry: return "Placed in 3D"
        case .fixture: return "Demo data"
        case .roomModelTap: return "Placed on the room model"
        }
    }

    /// "Supply 1", "Return 2": vents numbered by type in stored order, so the HVAC list and the
    /// supply-to-return rows always use the same name for the same vent.
    public static func ventName(_ id: UUID, in hvac: [HVACAnnotation]) -> String {
        guard let vent = hvac.first(where: { $0.id == id }) else { return "Vent" }
        let sameType = hvac.filter { $0.type == vent.type }
        let number = (sameType.firstIndex { $0.id == id } ?? 0) + 1
        return "\(title(for: vent.type)) \(number)"
    }

    /// Task b108 (the owner, 2026-11-18): one height, the air intake's height above the floor as it
    /// is drawn, and what the sampler stands on in one word. How it was placed and who chose its
    /// facing stay in the saved provenance, the export and Diagnostics, never in these rows.
    /// Without a drawing plan (no model for the type) the intake is the marked position.
    public static func samplerRows(_ sampler: SamplerAnnotation, metrics: SamplerMetrics, plan: SamplerDrawingPlan? = nil, locale: Locale = .current) -> [ReviewInspectorRow] {
        let intake = plan?.drawnIntakeHeightMeters.map(Double.init) ?? metrics.heightAboveFloorMeters
        var rows = [
            ReviewInspectorRow(label: "Sampler ID", value: sampler.samplerID),
            ReviewInspectorRow(label: "Type", value: recorded(sampler.samplerType)),
            ReviewInspectorRow(label: "Position", value: position(sampler.transform.position, locale: locale)),
            ReviewInspectorRow(label: intakeHeightLabel, value: distance(intake, locale: locale)),
        ]
        if let plan, let surface = standsOn(plan) {
            rows.append(ReviewInspectorRow(label: standsOnLabel, value: surface))
        }
        return rows + [
            ReviewInspectorRow(label: "Nearest supply", value: distance(metrics.nearestSupplyMeters, locale: locale)),
            ReviewInspectorRow(label: "Nearest return", value: distance(metrics.nearestReturnMeters, locale: locale)),
            ReviewInspectorRow(label: "Nearest wall", value: distance(metrics.nearestWallMeters, locale: locale)),
            ReviewInspectorRow(label: "Nearest door", value: distance(metrics.nearestDoorMeters, locale: locale)),
            ReviewInspectorRow(label: "Notes", value: recorded(sampler.notes)),
        ]
    }

    public static let intakeHeightLabel = "Intake height"
    public static let standsOnLabel = "Stands on"

    /// "Floor", "Tripod", "Table": the surface as drawn, in one word. Nil when it stands on nothing:
    /// outside the room model, or saved floating above the surface (the drawing note says to set it down).
    static func standsOn(_ plan: SamplerDrawingPlan) -> String? {
        switch plan.stance {
        case .onStand: return "Tripod"
        case .standingOnSurface, .onWall:
            guard let name = plan.support?.name.trimmingCharacters(in: .whitespacesAndNewlines), let first = name.first else { return nil }
            return first.uppercased() + name.dropFirst()
        case .free, .aboveSurface: return nil
        }
    }

    public static func hvacRows(_ hvac: HVACAnnotation, locale: Locale = .current) -> [ReviewInspectorRow] {
        var rows = [
            ReviewInspectorRow(label: "Type", value: title(for: hvac.type)),
            ReviewInspectorRow(label: "Position", value: position(hvac.transform.position, locale: locale)),
            ReviewInspectorRow(label: "Size", value: size(hvac, locale: locale)),
        ]
        if hvac.type == .supply {
            rows.append(ReviewInspectorRow(label: "Discharge pattern", value: title(for: hvac.dischargePattern)))
        }
        rows += [
            ReviewInspectorRow(label: addedLabel, value: detection(hvac)),
            ReviewInspectorRow(label: "Placement", value: title(for: hvac.provenance.placementMethod)),
            ReviewInspectorRow(label: "Notes", value: recorded(hvac.notes)),
        ]
        return rows
    }

    public static func roomSummaryRows(_ dimensions: RoomDimensions, locale: Locale = .current) -> [ReviewInspectorRow] {
        let approximate = dimensions.volumeIsApproximate ? " (approximate)" : ""
        return [
            ReviewInspectorRow(label: "Width", value: distance(dimensions.widthMeters, locale: locale)),
            ReviewInspectorRow(label: "Length", value: distance(dimensions.lengthMeters, locale: locale)),
            ReviewInspectorRow(label: "Height", value: distance(dimensions.heightMeters, locale: locale)),
            ReviewInspectorRow(label: "Floor area", value: dimensions.floorAreaSquareMeters.map { "\(number($0, locale: locale)) m²\(approximate)" } ?? unknown),
            ReviewInspectorRow(label: "Volume", value: dimensions.volumeCubicMeters.map { "\(number($0, locale: locale)) m³\(approximate)" } ?? unknown),
        ]
    }

    private static func size(_ hvac: HVACAnnotation, locale: Locale) -> String {
        guard let width = hvac.widthMeters, let height = hvac.heightMeters else {
            return "Not recorded, shown at a placeholder size."
        }
        // Task b80 (item 14): the one spelling of a vent's size on screens, whole centimeters in any locale.
        return VentSizeText.onScreen(widthMeters: width, heightMeters: height)
    }

    /// Design A (review D, J14): how the vent came, never how sure the app was (CLAUDE.md: no
    /// scores on user screens). The score stays in the export.
    public static let addedLabel = "Added"
    public static let foundDuringTheScan = "Found during the scan"
    public static let addedByHand = "By hand"

    private static func detection(_ hvac: HVACAnnotation) -> String {
        hvac.detectionMethod == .visionAutomatic ? foundDuringTheScan : addedByHand
    }

    private static func recorded(_ text: String?) -> String {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return notRecorded }
        return text
    }

    private static func number(_ value: Double, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}
