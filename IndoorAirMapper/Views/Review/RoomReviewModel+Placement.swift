import Foundation
import simd
import IndoorAirMapperCore

/// Placing or moving one annotation by tapping the saved room model. No camera and no AR session
/// are involved: the ray comes from the review's own camera and meets the stored RoomPlan geometry.
struct ReviewPlacementSession: Equatable {
    enum Goal: Equatable {
        /// The sampler type is chosen first, so the ghost stands on the surface at its true size.
        case sampler(type: String?)
        case hvac(HVACType)
        case referencePoint
        case moveSampler(UUID)
        case moveHVAC(UUID)

        var textGoal: RoomModelPlacementGoal {
            switch self {
            case .sampler: return .sampler
            case .hvac(let type): return .hvac(type)
            case .referencePoint: return .referencePoint
            case .moveSampler: return .moveSampler
            case .moveHVAC: return .moveHVAC
            }
        }

        var isMove: Bool {
            switch self {
            case .moveSampler, .moveHVAC: return true
            case .sampler, .hvac, .referencePoint: return false
            }
        }
    }

    var goal: Goal
    /// What the ghost stands for: a sampler of a type (offset to stand or hang), or a point.
    var kind: RoomModelPlacedKind
    /// Nil until a tap hits the model. A tap that misses leaves it as it was.
    var placement: RoomModelPlacement?
    /// Set by a tap that missed, cleared by the next hit.
    var missMessage: String?
    var isSaving = false
    /// Task 45: the surface a tap lands on. Nil: what the tap hits, as before.
    var surface: PlacementSurface?
    /// True once the person picked a surface, so the app no longer picks one for them.
    var userChoseSurface = false

    var surfaceChoices: [PlacementSurface] { PlacementSurfaceChoice.choices(for: goal.textGoal) }
}

/// The form shown by "Place Here" for a new annotation.
enum ReviewPlacementForm: String, Identifiable {
    case sampler, hvac, referencePoint
    var id: String { rawValue }
}

extension RoomReviewModel {
    /// No AR tracking was involved, which is what manual entry records too (`AnnotationEditor+EditForm`).
    static let roomModelTrackingQuality: TrackingQuality = .notAvailable

    var canPlaceOnModel: Bool { hasGeometry && placementSession == nil }

    /// Task 45: the ceiling is drawn, and furniture faint, while a tap lands on the ceiling.
    var isCeilingTarget: Bool { placementSession?.surface == .ceiling }

    /// Task 45: how each piece of furniture is drawn now.
    var furnitureDrawings: [UUID: FurnitureDrawing] {
        guard let geometry else { return [:] }
        return FurnitureLookRule.drawings(geometry: geometry, samplers: annotations.samplers, visibility: visibility, ceilingIsTarget: isCeilingTarget)
    }

    /// Task 45: the line under "Show", only in a room whose chairs are drawn faint.
    var showsChairsFaintNote: Bool { geometry.map(FurnitureLookRule.chairsAreFaint) ?? false }

    func beginPlacement(_ goal: ReviewPlacementSession.Goal) {
        guard hasGeometry else { return }
        if !goal.isMove { selection = nil }
        placementForm = nil
        suggestionState = nil
        var session = ReviewPlacementSession(goal: goal, kind: placedKind(for: goal))
        session.surface = PlacementSurfaceChoice.initial(for: goal.textGoal, viewMode: viewMode)
        placementSession = session
    }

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
        let point = current.hit.position
        let above = SIMD3<Float>(point.x, (geometry.ceilingY ?? point.y) + Self.relandHeightMeters, point.z)
        land(PlacementTargeting.target(origin: above, direction: SIMD3(0, -1, 0), surface: surface, geometry: geometry, isPlanView: true))
    }

    /// Far enough above the ceiling that a straight-down ray starts outside the room.
    private static let relandHeightMeters: Float = 5

    private func placedKind(for goal: ReviewPlacementSession.Goal) -> RoomModelPlacedKind {
        switch goal {
        case .sampler(let type): return .sampler(type: type)
        case .moveSampler(let id): return .sampler(type: annotations.samplers.first { $0.id == id }?.samplerType)
        case .hvac, .referencePoint, .moveHVAC: return .point
        }
    }

    /// "Move" in the inspector, for the selected sampler or vent.
    func beginMoveOfSelection() {
        switch selection {
        case .sampler(let id): beginPlacement(.moveSampler(id))
        case .hvac(let id): beginPlacement(.moveHVAC(id))
        case nil: return
        }
    }

    /// Does nothing while a save runs: a write that was started cannot be taken back safely, so it
    /// always ends with the saved position on screen (`ReviewTabSwitchRule.allowsCancel`).
    func cancelPlacement() {
        guard !isSavingPlacement else { return }
        placementForm = nil
        placementSession = nil
        suggestionState = nil
    }

    /// A tap on the 3D view while placing. `point` is normalized (-1...1, y up).
    func placementTap(normalized point: SIMD2<Float>) {
        guard let session = placementSession, !session.isSaving, let geometry else { return }
        let ray = ray(throughNormalized: point)
        land(PlacementTargeting.target(origin: ray.origin, direction: ray.direction, surface: session.surface, geometry: geometry, isPlanView: viewMode == .top, wallHeight: wallHeightToKeep(session)))
    }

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
        land(PlacementDrag.target(ray: ray(throughNormalized: normalized), surface: grab.surface, geometry: geometry, isPlanView: viewMode == .top, wallHeight: wallHeightToKeep(session)), quiet: true)
    }

    func endGhostDrag() {
        ghostDrag = nil
    }

    /// A vent on a wall keeps the height the arrows gave it when it is tapped again from "Top".
    private func wallHeightToKeep(_ session: ReviewPlacementSession) -> Float? {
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

    func nudgePlacement(_ direction: PlacementNudge, stepMeters: Float = RoomModelPlacement.nudgeStepMeters) {
        guard placementSession?.placement != nil else { return }
        let right = camera.transformMatrix.columns.0
        placementSession?.placement?.nudge(direction, stepMeters: stepMeters, cameraRight: SIMD3<Float>(right.x, right.y, right.z), geometry: geometry)
    }

    func turnPlacement(_ direction: PlacementTurn) {
        placementSession?.placement?.turn(direction)
    }

    var placementFacingText: String? {
        placementSession?.placement.flatMap { RoomModelPlacementText.facing(of: $0, geometry: geometry) }
    }

    /// The front (local Z) of the sampler being moved, flattened; nil when it has no horizontal front.
    private func movedSamplerFacing(_ goal: ReviewPlacementSession.Goal) -> SIMD3<Float>? {
        guard case .moveSampler(let id) = goal, let sampler = annotations.samplers.first(where: { $0.id == id }) else { return nil }
        let front = sampler.transform.simdMatrix.columns.2
        let flat = SIMD3<Float>(front.x, 0, front.z)
        return simd_length(flat) > 0.1 ? flat : nil
    }

    func canNudgePlacement(_ direction: PlacementNudge) -> Bool {
        placementSession?.placement?.canNudge(direction, geometry: geometry) ?? false
    }

    /// Places the ghost at `position` (on a surface or above it) as if the person had tapped the
    /// surface below it and raised it there, with the same limits. For a later placement
    /// suggestion. False when there is no placement in progress or nothing is below `position`.
    @discardableResult
    func setGhost(position: SIMD3<Float>) -> Bool {
        guard var session = placementSession, !session.isSaving, let geometry,
              let placement = RoomModelPlacement(ghostAt: position, kind: session.kind, geometry: geometry) else { return false }
        session.placement = placement
        session.missMessage = nil
        placementSession = session
        return true
    }

    /// The type picked in the new sampler's form: the ghost is redrawn and its intake recomputed.
    func setPlacementSamplerType(_ type: String?) {
        guard var session = placementSession, case .sampler = session.goal else { return }
        session.goal = .sampler(type: type)
        session.kind = .sampler(type: type)
        session.placement?.setKind(session.kind, geometry: geometry)
        placementSession = session
    }

    /// The stand drawn under the ghost while it is raised above the surface below it.
    var placementStandPole: SamplerStandPole? {
        guard let placement = placementSession?.placement, case .sampler(let type) = placement.kind else { return nil }
        return SamplerStand.pole(intake: placement.position, samplerType: type, surfaceNormal: placement.normal, geometry: geometry)
    }

    /// Stands drawn under saved samplers that have a gap below them. Drawn only, never stored.
    var savedStandPoles: [(samplerID: String, pole: SamplerStandPole)] {
        annotations.samplers.compactMap { sampler in
            SamplerStand.pole(intake: sampler.transform.position, samplerType: sampler.samplerType, surfaceNormal: sampler.surfaceNormal?.simd, geometry: geometry)
                .map { (sampler.samplerID, $0) }
        }
    }

    var placementDescription: String? {
        placementSession?.placement.map { RoomModelPlacementText.description(of: $0, geometry: geometry) }
    }

    /// "Place Here": a new annotation opens its form; a move is saved at once, in one save.
    func confirmPlacement() async {
        guard let session = placementSession, session.placement != nil else { return }
        switch session.goal {
        case .sampler: placementForm = .sampler
        case .hvac:
            seenCandidate = nil
            usesSeenCandidate = false
            placementForm = .hvac
            if let position = session.placement?.position { await lookUpSeenCandidate(at: position) }
        case .referencePoint: placementForm = .referencePoint
        case .moveSampler(let id): await saveMove { try await self.moveSampler(id: id, to: $0) }
        case .moveHVAC(let id): await saveMove { try await self.moveHVAC(id: id, to: $0) }
        }
    }

    // MARK: Saving new annotations

    func saveNewSampler(values: SamplerFormValues) async -> Bool {
        let provenance = AnnotationProvenance(
            placementMethod: .roomModelTap,
            classificationMethod: .userEntered,
            detectionMethod: .manual,
            estimated: false,
            trackingQualityAtPlacement: Self.roomModelTrackingQuality
        )
        return await saveNew { placement, transform in
            // A sampler's facing was shown and could be turned while placing, so it is a chosen facing,
            // also at exactly 0 radians (`SamplerFacingSource`).
            var own = provenance
            let yaw: Float? = placement.facing == nil ? nil : placement.yawRadians
            if yaw != nil { own.facing = .setByUser }
            let sampler = try await self.editor.addSampler(values: values, transform: transform, surfaceNormal: placement.normal, provenance: self.samplerProvenance(placedAt: placement.position, yaw: yaw, otherwise: own), now: Date())
            return .sampler(sampler.id)
        }
    }

    /// `size`: from the sliders or a common size (set by the user, task 37), used when the vent does
    /// not take what the app saw there (task 36, measured by the app).
    func saveNewHVAC(direction: VentDirectionStoredValues, notes: String, size: (width: Double, height: Double, source: VentSizeSource)? = nil) async -> Bool {
        guard case .hvac(let type) = placementSession?.goal else { return false }
        let seen = usesSeenCandidate ? seenCandidate : nil
        let saved = await saveNew(affectsAirflow: true) { placement, transform in
            // Task 36: with what the app saw, the vent keeps its place and takes that size and turn.
            let rectangle = seen.flatMap { HVACSeenCandidateFinder.rectangle(of: $0.candidate, at: placement.position, surfaceNormal: placement.normal) }
            let hvac = try await self.editor.addManualHVAC(
                type: type,
                transform: rectangle?.transform ?? transform,
                surfaceNormal: placement.normal,
                widthMeters: rectangle?.widthMeters ?? size?.width,
                heightMeters: rectangle?.heightMeters ?? size?.height,
                trackingQuality: Self.roomModelTrackingQuality,
                now: Date(),
                dischargePattern: direction.forType(type).dischargePattern,
                direction: direction.forType(type).direction,
                blowsBothWays: direction.forType(type).blowsBothWays,
                notes: notes,
                placementMethod: .roomModelTap,
                referencePhoto: rectangle == nil ? nil : seen?.referencePhoto,
                sizeSource: rectangle != nil ? .measuredByApp : size?.source
            )
            return .hvac(hvac.id)
        }
        if saved, let seen {
            await answerRecorder?.recordUsedSeenCandidate(seen.candidate, type: type, projectID: projectID, roomID: roomID)
        } else if saved, case .hvac(let id)? = selection {
            await onVentAddedByHand?(id)
        }
        if saved {
            seenCandidate = nil
            usesSeenCandidate = false
        }
        return saved
    }

    /// Task 36: what the app saw where the vent is being placed, for the form's offer.
    private func lookUpSeenCandidate(at position: SIMD3<Float>) async {
        guard let answerRecorder else { return }
        let seen = await answerRecorder.seenCandidate(near: position, projectID: projectID, roomID: roomID)
        guard placementForm == .hvac, placementSession?.placement?.position == position else { return }
        seenCandidate = seen
    }

    func saveNewReferencePoint(label: String) async -> Bool {
        await saveNew { _, transform in
            _ = try await self.editor.addReferencePoint(label: label, transform: transform, trackingQuality: Self.roomModelTrackingQuality, now: Date(), placementMethod: .roomModelTap)
            return nil
        }
    }

    /// One save through the editor. On success the ghost goes and what was saved is selected, so
    /// the inspector shows it; on failure the ghost and the form stay for another try.
    private func saveNew(affectsAirflow: Bool = false, _ add: @escaping (RoomModelPlacement, SpatialTransform) async throws -> ReviewSelection?) async -> Bool {
        guard let placement = placementSession?.placement else { return false }
        guard let transform = try? placement.transform() else {
            errorMessage = PlacementError.invalidTransform.errorDescription
            return false
        }
        placementSession?.isSaving = true
        await Self.debugWaitWhileSaving()
        var saved: ReviewSelection?
        let succeeded = await performEdit(affectsAirflow: affectsAirflow) { saved = try await add(placement, transform) }
        placementSession?.isSaving = false
        guard succeeded else { return false }
        cancelPlacement()
        selection = saved
        return true
    }

    /// UI tests only (`-reviewSlowPlacementSaves`): the write waits, so a test can try Cancel and
    /// the tabs while it runs.
    private static func debugWaitWhileSaving() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reviewSlowPlacementSaves") {
            try? await Task.sleep(for: .seconds(6))
        }
        #endif
    }

    // MARK: Moving

    private func saveMove(_ move: @escaping (RoomModelPlacement) async throws -> Void) async {
        guard let placement = placementSession?.placement else { return }
        placementSession?.isSaving = true
        await Self.debugWaitWhileSaving()
        let affectsAirflow: Bool
        if case .moveHVAC = placementSession?.goal { affectsAirflow = true } else { affectsAirflow = false }
        let succeeded = await performEdit(affectsAirflow: affectsAirflow) { try await move(placement) }
        placementSession?.isSaving = false
        if succeeded { cancelPlacement() }
    }

    private func moveSampler(id: UUID, to placement: RoomModelPlacement) async throws {
        let transform = try placement.transform()
        try await editor.relocateSampler(id: id, to: transform, surfaceNormal: placement.normal, trackingQuality: Self.roomModelTrackingQuality, now: Date(), placementMethod: .roomModelTap)
    }

    /// The vent keeps its type and size (task brief). Its pose follows the new surface: on a
    /// surface facing the same way the old in-plane rotation is carried across, otherwise it gets
    /// the plane-aligned pose of the new surface (`VentRelocation`).
    private func moveHVAC(id: UUID, to placement: RoomModelPlacement) async throws {
        guard let hvac = annotations.hvac.first(where: { $0.id == id }),
              let relocation = VentRelocation.relocate(hvac, to: placement.position, normal: placement.normal) else {
            throw PlacementError.invalidTransform
        }
        try await editor.relocateHVAC(id: id, to: relocation.transform, surfaceNormal: relocation.surfaceNormal, trackingQuality: Self.roomModelTrackingQuality, clearsSize: false, now: Date(), placementMethod: .roomModelTap)
    }
}
