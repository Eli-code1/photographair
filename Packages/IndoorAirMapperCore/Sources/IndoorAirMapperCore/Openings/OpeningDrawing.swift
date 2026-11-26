import Foundation
import simd

/// How one door or window is drawn, in the surface's local frame (width along X, height along Y,
/// the surface normal along Z), built from `FurnitureDesigner.openingParts` so a closed door looks
/// exactly as before. Task b108: a closed window's pane is filled (`closedPane`). Task b111 (the owner: "Windows
/// will likely be all sealed or kinda open ... probably not just huge holes in the wall"): an open or partly open
/// window shows the same filled pane, tilted in at the top, so it never reads as a hole in the wall.
/// Task 103 (the owner, build 97: "the open window drawings look HORRIBLE, like a cross weirdly sticking out"): the
/// open pane dropped the cross of bars and got a thin sash around its edge instead.
/// Task 106 (the owner: "focus on US windows"): an open window is drawn as a double hung window, the most common kind
/// in the US. The upper sash stays at the top on the outer side, and the lower sash on the room side is raised in
/// front of it, so the lower part of the opening is a clear gap (half the height open, a fifth partly open). The scan
/// can't tell what kind of window it is, so every window is drawn this way; the gap is the drawing's, not a measurement.
public struct OpeningDrawingPlan: Equatable, Sendable {
    public var surfaceID: UUID
    public var kind: SurfaceKind
    public var state: SurfaceOpeningState
    /// -1 when the hinge is the local -X edge, +1 for the local +X edge.
    public var hingeSign: Float
    /// +1 when the door swings toward local +Z (for a window: when the room, and its lower sash, is on that side),
    /// -1 toward local -Z.
    public var swingSign: Float
    public var leafAngleDegrees: Float
    /// Task 106: the share of the window's inner height left open under the raised lower sash (0 closed).
    public var openGapShare: Float
    /// Task b85: every door and window carries a small plate with its name as the Doors and
    /// windows list shows it, whatever its state (it replaced the "?" of a not known state).
    public var namePlate: String
    /// Where the name plate goes: the middle of the opening, a little way out on the room side.
    public var namePlatePosition: SIMD3<Float>
    public var parts: [FurniturePart]

    /// What is drawn, for UI tests (read through an accessibility value, never shown).
    public var drawnDescription: String {
        let angle = kind == .window
            ? "gap=\(Int((openGapShare * 100).rounded())) glass=\(parts.contains { $0.material == .closedPane } ? "filled" : "clear")"
            : "leaf=\(Int(leafAngleDegrees.rounded()))"
        return "\(state.rawValue) \(angle) plate=\(namePlate)"
    }
}

public enum OpeningDrawing {
    static let doorParts: Set<String> = ["leaf", "handle"]
    /// Task 106: the two sashes of an open window, each a glass pane with rails in the frame's paint around it. The
    /// upper one sits on the outer side, the lower one on the room side.
    static let upperSashParts: Set<String> = ["upperGlass", "upperSashTop", "upperSashBottom", "upperSashLeft", "upperSashRight"]
    static let lowerSashParts: Set<String> = ["lowerGlass", "lowerSashTop", "lowerSashBottom", "lowerSashLeft", "lowerSashRight"]
    /// The closed window's one pane and its cross of bars, left out of an open one.
    static let closedPaneParts: Set<String> = ["glass", "barVertical", "barHorizontal"]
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
            guard !isWindow else { return 0 }
            switch state {
            case .open: return OpeningConstants.openDoorDegrees
            case .partiallyOpen: return OpeningConstants.partlyOpenDoorDegrees
            case .closed, .doesNotOpen, .unknown: return 0
            }
        }()
        let gapShare: Float = {
            guard isWindow else { return 0 }
            switch state {
            case .open: return OpeningConstants.openWindowGapShare
            case .partiallyOpen: return OpeningConstants.partlyOpenWindowGapShare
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
        if gapShare > 0 {
            parts = parts.filter { !closedPaneParts.contains($0.name) }
                + doubleHungSashes(width: width, height: height, depth: depth, gapShare: gapShare, roomSide: swing)
        } else if degrees > 0 {
            parts = swingLeaf(parts, hingeX: hinge * (width / 2 - frameWidth(width: width, height: height)), radians: hinge * swing * radians)
        }
        return OpeningDrawingPlan(
            surfaceID: surface.id, kind: surface.kind, state: state, hingeSign: hinge, swingSign: swing,
            leafAngleDegrees: degrees, openGapShare: gapShare,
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

    /// Task 106: the two sashes of a double hung window inside the frame, each half the inner height. The upper sash
    /// stays at the top, on the outer side of the opening's depth. The lower sash, on the room side, is raised by
    /// `gapShare` of the inner height, so it overlaps the upper one and leaves a clear gap above the bottom of the frame.
    /// Both stay inside the frame: never past its edges, never out of its depth on either face.
    private static func doubleHungSashes(width: Float, height: Float, depth: Float, gapShare: Float, roomSide: Float) -> [FurniturePart] {
        let frame = frameWidth(width: width, height: height)
        let halfWidth = max(width, 0) / 2 - frame
        let bottom = -max(height, 0) / 2 + frame
        let inner = max(max(height, 0) - frame * 2, 0)
        let sashHeight = inner / 2
        guard halfWidth > 0, sashHeight > 0 else { return [] }
        let rail = min(frame * 0.6, halfWidth / 2, sashHeight / 4)
        let halfDepth = max(depth, 0) / 2
        // Along the depth, as shares of half the opening's depth: the rails cover the glass's edges, and the glass
        // stands out of the review's thin wall (0.4 of half the depth) on its own side.
        let railDepth = (near: halfDepth * 0.1, far: halfDepth * 0.9)
        let glassDepth = (near: halfDepth * 0.2, far: halfDepth * 0.8)
        func sash(_ prefix: String, lowY: Float, side: Float) -> [FurniturePart] {
            let highY = lowY + sashHeight
            func z(_ span: (near: Float, far: Float)) -> (Float, Float) { (side * span.near, side * span.far) }
            let (railA, railB) = z(railDepth)
            let (glassA, glassB) = z(glassDepth)
            func box(_ name: String, _ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ za: Float, _ zb: Float, _ material: FurnitureMaterial) -> FurniturePart {
                FurnitureDesigner.part(prefix + name, from: SIMD3(x0, y0, za), to: SIMD3(x1, y1, zb), material)
            }
            return [
                box("Glass", -halfWidth, lowY, halfWidth, highY, glassA, glassB, .closedPane),
                box("SashTop", -halfWidth, highY - rail, halfWidth, highY, railA, railB, .painted),
                box("SashBottom", -halfWidth, lowY, halfWidth, lowY + rail, railA, railB, .painted),
                box("SashLeft", -halfWidth, lowY + rail, -halfWidth + rail, highY - rail, railA, railB, .painted),
                box("SashRight", halfWidth - rail, lowY + rail, halfWidth, highY - rail, railA, railB, .painted),
            ]
        }
        let raised = min(max(gapShare, 0), 0.5) * inner
        return sash("upper", lowY: bottom + sashHeight, side: -roomSide) + sash("lower", lowY: bottom + raised, side: roomSide)
    }
}
