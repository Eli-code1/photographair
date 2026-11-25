import Foundation
import simd

/// Design D (review D, rank 11, J1, J7, J10, J12): the 3D review's lists in words. A row says what
/// a sampler or vent is and where it stands, never the numbers of its position.
public enum ReviewListText {
    /// J1: the title names the room.
    public static func title(roomName: String?) -> String {
        let name = roomName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Room" : name
    }

    /// J10: "AerosolSense, on the table, 1.12 m". The type, what it stands on as drawn, and the
    /// height of its air intake above the floor. A sampler without a model has no stand.
    public static func samplerLine(type: String?, plan: SamplerDrawingPlan?, heightAboveFloorMeters: Double?, locale: Locale = .current) -> String {
        let name = type?.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [name?.isEmpty == false ? name! : "Sampler"]
        if let plan, let stand = stand(plan) { parts.append(stand) }
        let height = plan?.drawnIntakeHeightMeters.map(Double.init) ?? heightAboveFloorMeters
        if let height { parts.append(LocalizedNumberParser.formatMeters(height, locale: locale)) }
        return parts.joined(separator: ", ")
    }

    private static func stand(_ plan: SamplerDrawingPlan) -> String? {
        switch plan.stance {
        case .onStand: return "on a tripod"
        // Review of task 105: hung on a wall reads "on the wall", never "on a tripod".
        case .standingOnSurface, .onWall:
            guard let support = plan.support else { return nil }
            return "on the \(support.name.lowercased())"
        case .free, .aboveSurface: return nil
        }
    }

    /// J12: "On the ceiling, 30 × 30 cm". Where the vent is, from the way its surface faces and its
    /// height, and its size when it is known. The row's title already says its type.
    public static func ventLine(_ hvac: HVACAnnotation, floorY: Float?) -> String {
        let position = hvac.transform.position
        guard let normal = hvac.surfaceNormal?.simd, simd_length(normal) > 0 else { return place(.unknown) }
        let surface = VentAirAnswerRule.surface(normal: normal, heightAboveFloorMeters: floorY.map { position.y - $0 })
        // A known facing that is neither up nor down is a wall, at a middle height when the rule says unknown.
        var parts = [surface == .unknown ? wall : place(surface)]
        if let width = hvac.widthMeters, let height = hvac.heightMeters {
            parts.append(VentOutlineTexts.size(widthMeters: width, heightMeters: height))
        }
        return parts.joined(separator: ", ")
    }

    public static let wall = "On a wall"

    public static func place(_ surface: HVACSurfaceContext) -> String {
        switch surface {
        case .ceiling: return "On the ceiling"
        case .upperWall: return "High on a wall"
        case .lowerWall: return "Low on a wall"
        case .floor: return "On the floor"
        case .furnitureHeightSurface: return wall
        case .unknown: return "Place not known"
        }
    }

    /// J7: the Room tab as one plain list of values: the size, the floor area and the volume.
    public static func roomRows(_ dimensions: RoomDimensions, locale: Locale = .current) -> [ReviewInspectorRow] {
        let summary = ReviewInspectorFormatter.roomSummaryRows(dimensions, locale: locale)
        return [ReviewInspectorRow(label: "Size", value: ReviewInspectorFormatter.roomSizeLine(dimensions, locale: locale))]
            + summary.filter { $0.label == "Floor area" || $0.label == "Volume" }
    }
}
