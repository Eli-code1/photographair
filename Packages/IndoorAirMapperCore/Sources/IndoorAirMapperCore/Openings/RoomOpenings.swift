import Foundation

/// One door or window of a room with its name and current state.
public struct RoomOpeningItem: Identifiable, Equatable, Sendable {
    public var id: UUID { surface.id }
    public var surface: RoomSurface
    public var name: String
    public var resolved: ResolvedOpeningState
    public var details: OpeningAnnotation

    public var kind: SurfaceKind { surface.kind }
}

/// Everything the drawings, the inspector, airflow, and placement need to know about a room's doors
/// and windows at one moment, built from the room record, its geometry, annotations, and change log.
public struct RoomOpenings: Equatable, Sendable {
    public var items: [RoomOpeningItem]
    private let geometry: RoomGeometry?

    public init(room: RoomRecord?, geometry: RoomGeometry?, annotations: RoomAnnotations, log: OpeningStateLog) {
        self.geometry = geometry
        let names = OpeningNumbering.names(in: geometry, annotations: annotations)
        let ordered = geometry.map(OpeningNumbering.orderedSurfaces(in:)) ?? []
        let doors = ordered.filter { $0.kind == .door }
        let windows = ordered.filter { $0.kind == .window }
        // After a rescan, entries of a door that is gone keep their link by the door's name and kind.
        let gone = log.goneSurfaces(notIn: Set((geometry?.surfaces ?? []).map(\.id)))
        items = (doors + windows).map { surface in
            let name = names[surface.id] ?? (surface.kind == .window ? "Window" : "Door")
            let linked = gone.filter { $0.kind == surface.kind && $0.name == name }.map(\.id)
            return RoomOpeningItem(
                surface: surface,
                name: name,
                resolved: OpeningStateResolver.resolve(surface: surface, room: room, log: log, linkedSurfaceIDs: linked),
                details: annotations.openingDetails(for: surface.id) ?? OpeningAnnotation(surfaceID: surface.id)
            )
        }
    }

    /// Nothing known: every door and window drawn as the scan left it.
    public static let empty = RoomOpenings(room: nil, geometry: nil, annotations: RoomAnnotations(roomID: UUID()), log: OpeningStateLog(roomID: UUID()))

    /// The airflow model has no half open passage, so a partly open door or window counts as open
    /// there, and the airflow panel says so while the room has one.
    public var hasPartlyOpen: Bool {
        items.contains { $0.resolved.state == .partiallyOpen }
    }

    public func item(for surfaceID: UUID) -> RoomOpeningItem? {
        items.first { $0.id == surfaceID }
    }

    public func drawingPlan(for surface: RoomSurface, depth: Float) -> OpeningDrawingPlan? {
        guard surface.kind == .door || surface.kind == .window else { return nil }
        let item = item(for: surface.id)
        let state = item?.resolved.state ?? (surface.doorIsOpen.map { $0 ? SurfaceOpeningState.open : .closed } ?? .unknown)
        return OpeningDrawing.plan(surface: surface, geometry: geometry, state: state, details: item?.details, depth: depth)
    }

    /// The one place airflow and placement get the current states from: the same geometry with each
    /// door's and window's `doorIsOpen` set to whether it lets air through now (nil when not known).
    /// Nothing is moved, added, removed, or renamed; `RoomSurface.letsAirThrough` reads the result.
    /// The stored room-geometry.json is never changed, so the scan's own value stays on disk.
    public func currentGeometry(_ geometry: RoomGeometry?) -> RoomGeometry? {
        guard var current = geometry else { return nil }
        current.surfaces = current.surfaces.map { surface in
            guard let item = item(for: surface.id) else { return surface }
            var copy = surface
            copy.doorIsOpen = item.resolved.state == .unknown ? nil : item.resolved.state.letsAirThrough
            return copy
        }
        return current
    }
}

public extension RoomSurface {
    /// True when air passes through this surface: a plain opening always, a door or window when its
    /// `doorIsOpen` is true (the scan's value, or the current state from `RoomOpenings.currentGeometry`).
    /// Walls, floors, closed and not known doors and windows stop air.
    var letsAirThrough: Bool {
        switch kind {
        case .opening: return true
        case .door, .window: return doorIsOpen == true
        case .wall, .floor: return false
        }
    }
}
