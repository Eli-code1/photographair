import Foundation
import IndoorAirMapperCore
import RoomPlan
import simd

/// Converts RoomPlan's result into the app-owned `RoomGeometry` once, right after the scan
/// (design decision D2). `CapturedRoom` cannot be built by hand, so everything after the scan
/// (3D review, metrics, airflow, export) reads `RoomGeometry` instead.
///
/// Coordinates are copied unchanged: RoomPlan reports every transform in the world coordinate
/// frame of the ARSession it captured with, in meters. `RoomSurface` uses RoomPlan's convention
/// (rectangle in the local XY plane, normal along local Z), so no axes are swapped.
enum RoomGeometryConverter {
    static func convert(_ room: CapturedRoom, capturedAt: Date) -> RoomGeometry {
        let capturedSurfaces = room.walls + room.doors + room.windows + room.openings + room.floors
        return RoomGeometry(
            source: .roomPlan,
            surfaces: capturedSurfaces.compactMap(surface(from:)),
            objects: room.objects.compactMap(object(from:)),
            capturedAt: capturedAt
        )
    }

    /// Review of task 115, S4: the doors, windows and openings of RoomPlan's room as it stands during the scan, so taps
    /// don't bring up a pane or a door before the room model exists.
    static func openings(of room: CapturedRoom) -> [RoomSurface] {
        (room.doors + room.windows + room.openings).compactMap(surface(from:))
    }

    /// An element with a non-finite transform or size is left out and logged. Identity or zero is
    /// never substituted, because that would place an invented wall at the world origin.
    private static func surface(from captured: CapturedRoom.Surface) -> RoomSurface? {
        guard let kind = kind(of: captured.category) else {
            AppLog.scan.notice("Skipped a RoomPlan surface with a category this version does not know")
            return nil
        }
        guard let placement = placement(transform: captured.transform, dimensions: captured.dimensions) else {
            AppLog.scan.error("Skipped a \(kind.rawValue, privacy: .public) because its transform or size was not finite")
            return nil
        }
        return RoomSurface(
            id: captured.identifier,
            kind: kind,
            transform: placement.transform,
            dimensions: placement.dimensions,
            confidence: confidence(of: captured.confidence),
            doorIsOpen: doorIsOpen(captured.category),
            parentID: captured.parentIdentifier
        )
    }

    private static func object(from captured: CapturedRoom.Object) -> RoomObject? {
        // The enum case name is the category name readers expect, for example "table" or "storage".
        let category = String(describing: captured.category)
        guard let placement = placement(transform: captured.transform, dimensions: captured.dimensions) else {
            AppLog.scan.error("Skipped a \(category, privacy: .public) object because its transform or size was not finite")
            return nil
        }
        return RoomObject(
            id: captured.identifier,
            category: category,
            transform: placement.transform,
            dimensions: placement.dimensions,
            confidence: confidence(of: captured.confidence),
            attributes: attributes(of: captured)
        )
    }

    /// "TypeName.caseName", for example "ChairLegType.star", so the review can pick a design
    /// variant. Nil when RoomPlan reports none.
    private static func attributes(of captured: CapturedRoom.Object) -> [String]? {
        let names = captured.attributes.map { "\(String(describing: type(of: $0))).\(String(describing: $0))" }
        return names.isEmpty ? nil : names
    }

    private static func placement(
        transform: simd_float4x4,
        dimensions: simd_float3
    ) -> (transform: SpatialTransform, dimensions: CodableVector3)? {
        guard let validTransform = try? SpatialTransform(validating: transform),
              dimensions.x.isFinite, dimensions.y.isFinite, dimensions.z.isFinite else {
            return nil
        }
        return (validTransform, CodableVector3(dimensions))
    }

    private static func kind(of category: CapturedRoom.Surface.Category) -> SurfaceKind? {
        switch category {
        case .wall:
            return .wall
        case .door:
            return .door
        case .window:
            return .window
        case .opening:
            return .opening
        case .floor:
            return .floor
        @unknown default:
            return nil
        }
    }

    private static func doorIsOpen(_ category: CapturedRoom.Surface.Category) -> Bool? {
        if case .door(let isOpen) = category {
            return isOpen
        }
        return nil
    }

    private static func confidence(of confidence: CapturedRoom.Confidence) -> CaptureConfidence {
        switch confidence {
        case .low:
            return .low
        case .medium:
            return .medium
        case .high:
            return .high
        @unknown default:
            return .unknown
        }
    }
}
