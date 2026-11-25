import Foundation
import simd

/// How one door or window is drawn, in the surface's local frame (width along X, height along Y,
/// the surface normal along Z), built from `FurnitureDesigner.openingParts` so a closed door looks
/// exactly as before. Task b108: a closed window's pane is filled (`closedPane`). Task b111 (the owner: "Windows
/// will likely be all sealed or kinda open ... probably not just huge holes in the wall"): an open or partly open
/// window shows the same filled pane, tilted in at the top, so it never reads as a hole in the wall.
/// Task 103 (the owner, build 97: "the open window drawings look HORRIBLE, like a cross weirdly sticking out"): the
/// tilted pane drops the cross of bars, which stuck out of the frame on both faces once turned, and carries a thin
/// sash around its edge instead, so it reads as one glass pane opened inward from its bottom hinge.
public struct OpeningDrawingPlan: Equatable, Sendable {
    public var surfaceID: UUID
    public var kind: SurfaceKind
    public var state: SurfaceOpeningState
    /// -1 when the hinge is the local -X edge, +1 for the local +X edge.
    public var hingeSign: Float
    /// +1 when the door swings (or the window pane tilts) toward local +Z, -1 toward local -Z.
    public var swingSign: Float
    public var leafAngleDegrees: Float
    public var paneTiltDegrees: Float
    /// Task b85: every door and window carries a small plate with its name as the Doors and
    /// windows list shows it, whatever its state (it replaced the "?" of a not known state).
    public var namePlate: String
    /// Where the name plate goes: the middle of the opening, a little way out on the room side.
    public var namePlatePosition: SIMD3<Float>
    public var parts: [FurniturePart]

    /// What is drawn, for UI tests (read through an accessibility value, never shown).
    public var drawnDescription: String {
        let angle = kind == .window
            ? "pane=\(Int(paneTiltDegrees.rounded())) glass=\(parts.contains { $0.material == .closedPane } ? "filled" : "clear")"
            : "leaf=\(Int(leafAngleDegrees.rounded()))"
        return "\(state.rawValue) \(angle) plate=\(namePlate)"
    }
}

public enum OpeningDrawing {
    static let doorParts: Set<String> = ["leaf", "handle"]
    static let paneParts: Set<String> = Set(["glass", "barVertical", "barHorizontal"]).union(sashParts)
    /// Task 103: the thin border around an open pane, in the frame's paint.
    static let sashParts: Set<String> = ["sashTop", "sashBottom", "sashLeft", "sashRight"]
    /// The cross of bars of a closed window, left out of an open one.
    static let crossParts: Set<String> = ["barVertical", "barHorizontal"]
    /// The filled pane's thickness as a share of the opening's depth (the bars take 0.5, clear glass 0.2).
    static let closedPaneDepthShare: Float = 0.45

    /// `name` is the name the Doors and windows list shows; nil or blank gives "Door" or "Window".
    public static func plan(surface: RoomSurface, geometry: RoomGeometry?, state: SurfaceOpeningState, details: OpeningAnnotation?, name: String? = nil, depth: Float) -> OpeningDrawingPlan {
        let width = surface.dimensions.x, height = surface.dimensions.y
        var parts = FurnitureDesigner.openingParts(kind: surface.kind, width: width, height: height, depth: depth)
        let hinge = defaultHingeSign(for: surface, in: geometry) * (details?.hingeFlipped == true ? -1 : 1)
        let swing = intoRoomSign(for: surface, in: geometry) * (details?.swingFlipped == true ? -1 : 1)
        let isWindow = surface.kind == .window
        let degrees: Float = {
            switch state {
            case .open: return isWindow ? OpeningConstants.openWindowDegrees : OpeningConstants.openDoorDegrees
            case .partiallyOpen: return isWindow ? OpeningConstants.partlyOpenWindowDegrees : OpeningConstants.partlyOpenDoorDegrees
            case .closed, .doesNotOpen, .unknown: return 0
            }
        }()
        let radians = degrees * .pi / 180
        if !isWindow, hinge > 0 {
            // `openingParts` puts the handle near local +X, the free edge of a door hinged at -X.
            // A door hinged at +X has its handle mirrored to the -X edge.
            parts = parts.map { part in
                guard part.name == "handle" else { return part }
                var mirrored = part
                mirrored.position.x = -part.position.x
                return mirrored
            }
        }
        if isWindow {
            parts = parts.map { part in
                guard part.name == "glass" else { return part }
                var filled = part
                filled.material = .closedPane
                // Thicker than the clear glass, so it stands out of the review's wall (0.02 m in a
                // 0.05 m opening) on both faces, and thinner than the bars, which stay on top.
                if case let .box(size, cornerRadius) = part.shape {
                    filled.shape = .box(size: SIMD3(size.x, size.y, max(depth, 0) * closedPaneDepthShare), cornerRadius: cornerRadius)
                }
                return filled
            }
        }
        if degrees > 0 {
            if isWindow {
                parts = parts.filter { !crossParts.contains($0.name) } + sash(around: parts, depth: depth, frame: frameWidth(width: width, height: height))
                parts = tiltPane(parts, bottomY: -height / 2 + frameWidth(width: width, height: height), radians: swing * radians)
            } else {
                parts = swingLeaf(parts, hingeX: hinge * (width / 2 - frameWidth(width: width, height: height)), radians: hinge * swing * radians)
            }
        }
        return OpeningDrawingPlan(
            surfaceID: surface.id, kind: surface.kind, state: state, hingeSign: hinge, swingSign: swing,
            leafAngleDegrees: isWindow ? 0 : degrees, paneTiltDegrees: isWindow ? degrees : 0,
            namePlate: plateName(name, kind: surface.kind),
            namePlatePosition: SIMD3(0, 0, swing * (max(depth, 0) / 2 + 0.04)),
            parts: parts
        )
    }

    private static func plateName(_ name: String?, kind: SurfaceKind) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        return kind == .window ? "Window" : "Door"
    }

    /// The vertical edge nearer to a wall corner hinges: doors usually hang close to the corner of
    /// the room. The scan does not say which edge it is, so this is only a guess the user can flip.
    /// A tie, or a room without walls, hinges on the local -X edge.
    public static func defaultHingeSign(for surface: RoomSurface, in geometry: RoomGeometry?) -> Float {
        let corners = (geometry?.surfaces ?? []).filter { $0.kind == .wall }.flatMap { Array($0.worldCorners.prefix(2)) }
        guard !corners.isEmpty else { return -1 }
        func distance(localX: Float) -> Float {
            let edge = surface.transform.simdMatrix * SIMD4<Float>(localX, 0, 0, 1)
            return corners.map { simd_distance(SIMD2($0.x, $0.z), SIMD2(edge.x, edge.z)) }.min() ?? .infinity
        }
        let minus = distance(localX: -surface.dimensions.x / 2)
        let plus = distance(localX: surface.dimensions.x / 2)
        return plus < minus - OpeningConstants.hingeTieMeters ? 1 : -1
    }

    /// +1 when the surface's local +Z points into the room (toward the middle of the walls).
    public static func intoRoomSign(for surface: RoomSurface, in geometry: RoomGeometry?) -> Float {
        let walls = (geometry?.surfaces ?? []).filter { $0.kind == .wall }
        guard !walls.isEmpty else { return 1 }
        let middle = walls.map(\.transform.position).reduce(SIMD3<Float>(0, 0, 0), +) / Float(walls.count)
        let toMiddle = middle - surface.transform.position
        return simd_dot(SIMD2(toMiddle.x, toMiddle.z), SIMD2(surface.worldNormal.x, surface.worldNormal.z)) < 0 ? -1 : 1
    }

    /// Same frame width as `FurnitureDesigner.openingParts`.
    private static func frameWidth(width: Float, height: Float) -> Float {
        min(0.05, max(width, 0) / 2 * 0.3, max(height, 0) / 2 * 0.3)
    }

    /// Turns the leaf and its handle about the vertical hinge line at local x = hingeX, z = 0.
    private static func swingLeaf(_ parts: [FurniturePart], hingeX: Float, radians: Float) -> [FurniturePart] {
        let rotation = simd_quatf(angle: radians, axis: SIMD3(0, 1, 0))
        let pivot = SIMD3<Float>(hingeX, 0, 0)
        return parts.map { part in
            guard doorParts.contains(part.name) else { return part }
            var turned = part
            turned.position = pivot + rotation.act(part.position - pivot)
            turned.rotationAxis = SIMD3(0, 1, 0)
            turned.rotationRadians = radians
            return turned
        }
    }

    /// Task 103: four thin bars along the inside of the pane's edge, a little thicker than the pane so they cover its
    /// edges, and never outside it. Empty when there is no pane.
    private static func sash(around parts: [FurniturePart], depth: Float, frame: Float) -> [FurniturePart] {
        guard let glass = parts.first(where: { $0.name == "glass" }), case let .box(size, _) = glass.shape else { return [] }
        let half = SIMD2<Float>(size.x, size.y) / 2
        let bar = min(frame * 0.5, half.x / 2, half.y / 2)
        let z = max(depth, 0) * 0.25
        let center = glass.position
        func part(_ name: String, _ low: SIMD2<Float>, _ high: SIMD2<Float>) -> FurniturePart {
            FurnitureDesigner.part(name, from: center + SIMD3(low, -z), to: center + SIMD3(high, z), .painted)
        }
        return [
            part("sashTop", SIMD2(-half.x, half.y - bar), SIMD2(half.x, half.y)),
            part("sashBottom", SIMD2(-half.x, -half.y), SIMD2(half.x, -half.y + bar)),
            part("sashLeft", SIMD2(-half.x, -half.y + bar), SIMD2(-half.x + bar, half.y - bar)),
            part("sashRight", SIMD2(half.x - bar, -half.y + bar), SIMD2(half.x, half.y - bar)),
        ]
    }

    /// Turns the pane and its bars about the horizontal line at the top of the bottom frame.
    private static func tiltPane(_ parts: [FurniturePart], bottomY: Float, radians: Float) -> [FurniturePart] {
        // A positive turn about +X takes +Y toward +Z, so the top leans toward +Z for a positive angle.
        let rotation = simd_quatf(angle: radians, axis: SIMD3(1, 0, 0))
        let pivot = SIMD3<Float>(0, bottomY, 0)
        return parts.map { part in
            guard paneParts.contains(part.name) else { return part }
            var turned = part
            turned.position = pivot + rotation.act(part.position - pivot)
            turned.rotationAxis = SIMD3(1, 0, 0)
            turned.rotationRadians = radians
            return turned
        }
    }
}
