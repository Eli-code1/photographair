import Foundation
import simd
import IndoorAirMapperCore

/// Task 45: where a tap lands while placing in the review (the chosen surface), dragging the ghost
/// over it, and what the scene draws for it (the ceiling, faint furniture).
extension RoomReviewModel {
    /// Task 45: the ceiling is drawn, and furniture faint, while a tap lands on the ceiling.
    var isCeilingTarget: Bool { placementSession?.surface == .ceiling }

    /// Task 45: how each piece of furniture is drawn now.
    var furnitureDrawings: [UUID: FurnitureDrawing] {
        guard let geometry else { return [:] }
        return FurnitureLookRule.drawings(geometry: geometry, samplers: annotations.samplers, visibility: visibility, ceilingIsTarget: isCeilingTarget, tops: drawnTops)
    }

    /// Task 45: the line under "Show", only in a room whose chairs are drawn faint.
    var showsChairsFaintNote: Bool { geometry.map(FurnitureLookRule.chairsAreFaint) ?? false }

    /// A switch to "Top" before the first tap picks the likely surface, as a start in "Top" does.
    func viewModeChangedWhilePlacing() {
        guard var session = placementSession, !session.userChoseSurface, session.placement == nil else { return }
        session.surface = PlacementSurfaceChoice.initial(for: session.goal.textGoal, viewMode: viewMode)
        placementSession = session
    }

    /// The person picks where a tap lands. A ghost already there moves straight onto the new
    /// surface, at the same spot seen from above (or onto the nearest wall).
    func choosePlacementSurface(_ surface: PlacementSurface?) {
        guard var session = placementSession, !session.isSaving else { return }
        session.surface = surface
        session.userChoseSurface = true
        placementSession = session
        guard let current = session.placement, let geometry, let surface,
              PlacementSurfaceChoice.surface(of: current.hit.target) != surface else { return }
        let point = PlacementTargeting.relandPoint(of: current.hit)
        let above = SIMD3<Float>(point.x, (geometry.ceilingY ?? point.y) + Self.relandHeightMeters, point.z)
        land(PlacementTargeting.target(origin: above, direction: SIMD3(0, -1, 0), surface: surface, geometry: geometry, isPlanView: true, tops: drawnTops))
    }

    /// Far enough above the ceiling that a straight-down ray starts outside the room.
    private static let relandHeightMeters: Float = 5

    // MARK: Dragging (task 45)

    /// True when the finger went down on the ghost or within a thumb's reach of it: the move then
    /// drags the ghost and the view does not orbit. `point` is in view points.
    func beginGhostDrag(at point: CGPoint, in size: CGSize) -> Bool {
        guard let session = placementSession, !session.isSaving, let placement = session.placement, size.width > 0, size.height > 0 else { return false }
        func onScreen(_ world: SIMD3<Float>) -> SIMD2<Float>? {
            project(world).map { SIMD2<Float>(($0.x + 1) / 2 * Float(size.width), (1 - $0.y) / 2 * Float(size.height)) }
        }
        ghostDrag = PlacementDrag.grab(touch: SIMD2(Float(point.x), Float(point.y)), ghostOnScreen: onScreen(placement.position), surfaceOnScreen: onScreen(placement.hit.position), surface: PlacementDrag.surface(chosen: session.surface, ghostOn: placement.hit.target))
        return ghostDrag != nil
    }

    /// The ghost follows the finger's ray over the surface. Letting go does not save.
    func dragGhost(to point: CGPoint, in size: CGSize) {
        guard let grab = ghostDrag, let session = placementSession, let geometry, size.width > 0, size.height > 0 else { return }
        let aim = grab.aimPoint(finger: SIMD2(Float(point.x), Float(point.y)))
        let normalized = SIMD2<Float>(aim.x / Float(size.width) * 2 - 1, 1 - aim.y / Float(size.height) * 2)
        land(PlacementDrag.target(ray: ray(throughNormalized: normalized), surface: grab.surface, geometry: geometry, isPlanView: viewMode == .top, wallHeight: wallHeightToKeep(session), tops: drawnTops), quiet: true)
    }

    func endGhostDrag() {
        ghostDrag = nil
    }

    /// A vent on a wall keeps the height the arrows gave it when it is tapped again from "Top".
    func wallHeightToKeep(_ session: ReviewPlacementSession) -> Float? {
        guard let placement = session.placement, PlacementSurfaceChoice.surface(of: placement.hit.target) == .wall else { return nil }
        return placement.position.y
    }

    /// Puts the ghost on `result`, or says why not and leaves it where it was. `quiet`: a drag that
    /// leaves the surface keeps the ghost at its last spot without a message.
    func land(_ result: PlacementTargetResult, quiet: Bool = false) {
        guard var session = placementSession, !session.isSaving, let geometry else { return }
        switch result {
        case .miss(let miss):
            if !quiet { session.missMessage = miss.message }
        case .hit(let hit):
            var placement = RoomModelPlacement(hit: hit, kind: session.kind, geometry: geometry)
            // A sampler already raised onto its stand keeps that lift when it is tapped elsewhere.
            if let lift = session.placement?.offset.y, lift > 0, case .sampler = session.kind {
                placement.nudge(.up, stepMeters: lift, cameraRight: .zero, geometry: geometry)
            }
            // A standing sampler keeps the way it was turned: the ghost's, or the saved one's on a
            // Move. On a wall it always faces away from the wall.
            if placement.mounting == .standing, let facing = session.placement?.facing ?? movedSamplerFacing(session.goal) {
                placement.setFacing(facing)
            }
            session.placement = placement
            session.missMessage = nil
        }
        placementSession = session
    }
}
