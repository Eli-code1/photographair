import Foundation

/// Whether a new scan looks like the room it was started from.
///
/// "Scan as New Room" makes a room named after the room the user came from. The app cannot
/// know where the user stands when they scan. Found in the field: a scan named "Room A (rescan)"
/// holds the walls and the furniture of another room. So when the new scan differs clearly
/// from the room it was started from, the completion screen asks.
///
/// The signs are rough on purpose. Two scans of one room differ: RoomPlan splits walls, misses
/// furniture, and measures the floor a little differently each time. Asking too often would
/// teach the user to tap the question away.
public enum RoomResemblance {
    public enum Difference: String, Equatable, Sendable {
        case floorArea
        case wallCount
        case furniture
    }

    /// The floor areas differ by more than this share of the larger one.
    public static let largestFloorAreaDifference = 0.3
    /// The numbers of walls differ by more than this.
    public static let largestWallCountDifference = 2
    /// Furniture is compared when both rooms have at least this many pieces.
    public static let minimumFurnitureCount = 2
    /// The kinds of furniture that both rooms have are less than this share of all their kinds.
    public static let minimumSharedFurnitureKinds = 0.5

    public static let sameRoomTitle = "Same Room"
    public static let anotherRoomTitle = "Another Room"
    public static let nameNotUsableMessage = "Pick a name that no other room in this project has."

    /// `originalName` is the room the scan was started from. A "(rescan)" at its end is left out.
    public static func question(originalName: String) -> String {
        "This scan looks different from \(ScanRules.baseName(of: originalName)). Is it the same room?"
    }

    public static func looksLikeAnotherRoom(original: RoomGeometry, new: RoomGeometry) -> Bool {
        !differences(between: original, and: new).isEmpty
    }

    public static func differences(between original: RoomGeometry, and new: RoomGeometry) -> [Difference] {
        let wallsBefore = original.surfaces.filter { $0.kind == .wall }.count
        let wallsNow = new.surfaces.filter { $0.kind == .wall }.count
        // A room without walls was not scanned, or its scan found nothing. Nothing to compare.
        guard wallsBefore > 0, wallsNow > 0 else { return [] }

        var found: [Difference] = []
        if let before = floorArea(of: original), let now = floorArea(of: new) {
            let larger = max(before, now)
            if larger > 0, abs(before - now) / larger > largestFloorAreaDifference {
                found.append(.floorArea)
            }
        }
        if abs(wallsBefore - wallsNow) > largestWallCountDifference {
            found.append(.wallCount)
        }
        if original.objects.count >= minimumFurnitureCount, new.objects.count >= minimumFurnitureCount {
            let before = Set(original.objects.map { $0.category.lowercased() })
            let now = Set(new.objects.map { $0.category.lowercased() })
            let all = before.union(now).count
            if all > 0, Double(before.intersection(now).count) / Double(all) < minimumSharedFurnitureKinds {
                found.append(.furniture)
            }
        }
        return found
    }

    /// The area of the floor surfaces. Nil when the scan has none: the area of the box around
    /// the walls is too rough for this.
    private static func floorArea(of geometry: RoomGeometry) -> Double? {
        let floors = geometry.surfaces.filter { $0.kind == .floor }
        guard !floors.isEmpty else { return nil }
        let area = floors.reduce(0.0) { $0 + Double($1.dimensions.x) * Double($1.dimensions.y) }
        return area.isFinite && area > 0 ? area : nil
    }

    /// The name as it will be stored, nil when it cannot be used: empty, the name the room
    /// has, or the name of another room of the project.
    public static func usableName(_ typed: String, existingNames: [String], currentName: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let taken = Set((existingNames + [currentName]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        return taken.contains(name.lowercased()) ? nil : name
    }
}

/// Task b110 (task b109's review): "Another Room" on the scan screen gives the room the typed name in one step of the
/// store (`ProjectStoring.updateRoom`), changing the name and nothing else, so a location saved in the same moment stays.
public enum RoomRenaming {
    public enum Outcome: Equatable, Sendable {
        case renamed(String)
        /// Empty, or the name of this room or another room of the project (`RoomResemblance.usableName`).
        case nameNotUsable
    }

    /// Throws when the room is gone (it is never made again) or room.json can't be written.
    public static func rename(_ roomID: UUID, in projectID: UUID, to typed: String, store: any ProjectStoring, now: Date) async throws -> Outcome {
        let current = try await store.loadRoom(projectID: projectID, roomID: roomID)
        let others = try await store.roomSummaries(projectID: projectID).map(\.room).filter { $0.id != roomID }.map(\.name)
        guard let name = RoomResemblance.usableName(typed, existingNames: others, currentName: current.name) else { return .nameNotUsable }
        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.name = name
            room.updatedAt = now
        }
        return .renamed(name)
    }
}
