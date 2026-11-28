import IndoorAirMapperCore
import SwiftUI
import UIKit
import simd

/// Task 104, the guide's first version (co2-placement-ar-design.md): leads the person from where they stand to the
/// CO2 sensor's spot with the room, not with words. Made once the spots are worked out; the AR view feeds it the
/// camera at most 15 times a second, and the renderer (`CO2GuideRenderer`) and the edge arrow read it. Every rule it
/// follows is in the package (`MonitorPlacementTarget`, `SensorSpotGuide`, `CO2GuidePhase`, `EdgePointer`,
/// `GuideRing`, `SensorGhost`); this only keeps the state of one visit. Nothing here touches the session.
@MainActor
@Observable
final class CO2GuideModel {
    /// The see-through sensor: where it stands, the level way from it to the person (its screen faces that way),
    /// and how it looks.
    struct Ghost: Equatable {
        enum Look: String { case green, grey, placed }
        var position: SIMD3<Float>
        var facing: SIMD3<Float>
        var look: Look
    }

    /// Task 108: the spots as the camera draws them, on the live tops (`MonitorSpotLiveTops.shown`): a patch whose real
    /// top isn't found yet has nothing to aim at. The list keeps the scan's order, so the targets' patches stay theirs.
    @ObservationIgnored private(set) var spots: MonitorPlacementSpots
    /// Review S3 of task 116: the targeting's own list, so a spot moved to where the sensor fits moves everywhere.
    var targets: [MonitorPlacementTarget] { targeting.targets }
    private(set) var targetIndex = 0
    private(set) var stage: CO2GuidePhase.Stage = .far
    /// Review M2 and S1: which spot, and when the person's choice moves it (`CO2GuideTargeting` in the package).
    @ObservationIgnored private var targeting: CO2GuideTargeting
    /// Rounded to whole points and a few degrees, so the screen redraws only when the arrow really moves.
    private(set) var arrow: EdgePointer.Pointer?
    /// Task 116: the big arrow when neither the floor arrows nor the spot are on the screen (`CO2GuideTurnCue`),
    /// rounded as the small one. The small one gives way to it.
    private(set) var turnCue: CO2GuideTurnCue.Cue?
    @ObservationIgnored private var turnCueTiming = CO2GuideTurnCueTiming()
    /// Second review S2 of task 116.
    @ObservationIgnored private var noRoomWait = GuideNoRoomWait()
    /// The ghost turned white: the sensor was placed.
    private(set) var isPlaced = false

    @ObservationIgnored private let geometry: RoomGeometry?
    @ObservationIgnored private var guide: SensorSpotGuide?
    @ObservationIgnored private var guideTask: Task<Void, Never>?
    @ObservationIgnored private(set) var way: SensorSpotWay?
    /// Goes up each time the way is made again or the floor under it is read anew, so the renderer rebuilds the strip.
    @ObservationIgnored private(set) var wayRevision = 0
    /// Review S2: the way is looked for away from the main thread, and a known no-way not again from the same place.
    @ObservationIgnored private var waySearch = SensorSpotWaySearch()
    /// Task 116: the way still leads through free floor on the current floor plan; only a way that doesn't is made
    /// again while the person stays on it.
    @ObservationIgnored private var wayIsOpen = true
    /// Task 116: the length of the way with its corners rounded, as the strip is drawn along it.
    @ObservationIgnored private var stripPathMeters: Float = 0
    /// Review S2 of task 116: the way with its corners rounded, as the strip is drawn; the person's progress is
    /// measured on it. Task 119: with the step on to the table's edge.
    @ObservationIgnored private var roundedWay: SensorSpotWay?
    /// Task 119: the points the strip is drawn along: the way, then a straight step on to just before the spot's table
    /// (`SensorSpotGuide.stripPoints`), so the arrows reach the table.
    @ObservationIgnored private(set) var stripPoints: [SIMD3<Float>]?
    /// Task 122: the parts of the strip where a chevron would lie on a wall or a piece of furniture
    /// (`SensorSpotGuide.chevronBlockedMeters`); no chevron is drawn there.
    @ObservationIgnored private(set) var stripBlockedMeters: [ClosedRange<Float>] = []
    /// Task 119: what the strip draws now (`GuideStrip`), the same for the camera screen, the big arrow and the
    /// recorder; never changed by the phase.
    @ObservationIgnored private(set) var strip = GuideStrip.hidden
    /// Task 119 (audit S1): where the route ends, where to stand to reach the spot, while the strip goes on past it.
    /// Task 122: nothing is drawn there (the owner didn't understand the mark); the last step's rule measures from it.
    var standHere: SIMD3<Float>? {
        guard let way, let stripPoints, stripPoints.count > way.points.count, strip.hiddenBecause == nil else { return nil }
        return way.points.last
    }
    /// Second review M1 of task 119: how far the person is from where to stand, seen from above.
    var personToStandMeters: Float? {
        guard let standHere, let lastPerson else { return nil }
        return simd_distance(SIMD2(standHere.x, standHere.z), SIMD2(lastPerson.x, lastPerson.z))
    }
    /// Review S2 of task 119: how far along the drawn way the route ends (where to stand); the last step past it is
    /// drawn over real things. Nil without a step on to the table.
    var standHereMeters: Float? {
        guard let way, let stripPoints, stripPoints.count > way.points.count, let end = way.points.last, let roundedWay else { return nil }
        return roundedWay.progress(of: end).meters
    }
    /// Task 119 (audit S4): the strip of the last route stays drawn while the new one is looked for (another spot, a
    /// new target), and the first search replaces it.
    @ObservationIgnored private var stripIsFromTheLastRoute = false
    /// Task 119 (audit S2): the floor readings where the strip is in view, and which point ahead is read next.
    @ObservationIgnored private var floorReadings = GuideFloorReadings()
    @ObservationIgnored private var floorReadIndex = 0
    /// Task 119 (audit S7): the sensor stands where the aim meets a surface, so the aim marker steps back to a small dot.
    private(set) var sensorStandsAtTheAim = false
    /// Task 119 (audit m9, review m6): VoiceOver hears "Good spot" each time the aim lands on the green again, paced.
    @ObservationIgnored private var goodLine = GuideGoodSpotLine()
    /// Review S7 of task 116: how far along the rounded way the faint copy of the strip is drawn, the part in the
    /// person's own space (up to the next wall or doorway).
    @ObservationIgnored private(set) var ownSpaceEndMeters: Float = 0
    @ObservationIgnored private var wayTask: Task<Void, Never>?
    @ObservationIgnored private var hasLoggedNoWay = false
    /// Review M1: the real floor the strip lies on (`GuideFloor`), from the scan's check and a live reading straight
    /// down while the person walks, in the scan's numbers. Nil until the floor plan is made.
    @ObservationIgnored private(set) var stripFloorY: Float?
    @ObservationIgnored private let scanFloor: ScanAlignmentResult?
    @ObservationIgnored private var liveFloorY: Float?
    @ObservationIgnored private var liveFloorReadAt: TimeInterval = -.infinity
    /// Review m9: the top of the hint panel in the window's points, so the edge arrow stays above it at any text size.
    @ObservationIgnored var panelTopPoints: Float?
    /// How far along the way the person is.
    @ObservationIgnored private(set) var progressMeters: Float = 0
    /// Seen from above, from the person to the spot.
    @ObservationIgnored private(set) var distanceMeters: Float?
    @ObservationIgnored private(set) var ghost: Ghost?
    /// The live surface under the spot, read at most once a second, for the recorder only. Review S1 of task 108: the
    /// spot stands on the green's agreed height (`MonitorSpotLiveTops.spot(for:)`), never on this one reading, which
    /// goes to the live tops as one more look.
    @ObservationIgnored private var loggedLiveTopY: Float?
    /// Task 108: the live tops of the green (`MonitorSpotLiveTops`), read by the camera screen.
    @ObservationIgnored private var liveTops: MonitorSpotLiveTops?
    @ObservationIgnored private var liveTopReadAt: TimeInterval = -.infinity
    /// Review S6 of task 116: the line VoiceOver last said for the arrows, the small one's side or the big one's label.
    @ObservationIgnored private var spokenLine: String?
    /// Review S3: the line waiting to be spoken while the pacing holds it back, the newest one.
    @ObservationIgnored private var waitingLine: String?
    /// What the arrows say now (the big arrow's label while it shows, else the small arrow's side).
    @ObservationIgnored private var currentLine: String?
    @ObservationIgnored private var sideTask: Task<Void, Never>?
    /// Where the person stood at the last look, for Another Spot.
    @ObservationIgnored private var lastPerson: SIMD3<Float>?
    @ObservationIgnored private var sidePacing = SpokenLinePacing()
    /// Review 1 of task 141, I3: the camera screen's one pacing, so a side line keeps the gap to every other spoken line.
    @ObservationIgnored var spokenLines: SpokenLineClock?
    #if DEBUG
    /// The iPad drive's made-up place of the person, in the scan's numbers. Nil everywhere else.
    @ObservationIgnored var debugPerson: SIMD3<Float>?
    #endif

    /// Review 2, m7: `targets` worked out away from the main thread with the zones; nil works them out here.
    init(zones: MonitorPlacementZones, geometry: RoomGeometry?, scanFloor: ScanAlignmentResult? = nil, targets: [MonitorPlacementTarget]? = nil) {
        spots = zones.spots
        let targets = targets ?? MonitorPlacementTarget.targets(of: zones.spots)
        targeting = CO2GuideTargeting(targets: targets)
        self.geometry = geometry
        self.scanFloor = scanFloor
        AppLog.record("sensor", "co2 guide targets=\(targets.count) first=\(targets.first.map { Self.facts($0, geometry: geometry) } ?? "none")")
        PlacementFeel.shared.recordOnce()
        makeGuide()
    }

    /// Review S2 of task 108: every spot's live top was refused, so the guide leads nowhere, as in a room with no spot.
    private(set) var leadsNowhere = false
    var target: MonitorPlacementTarget? {
        guard !leadsNowhere, targets.indices.contains(targetIndex) else { return nil }
        return targets[targetIndex]
    }
    /// Review S4: a room with no spot to lead to says to set the sensor on a table or shelf. Review m2 of task 108:
    /// "Finding the best spot" while the green under the target isn't drawn yet.
    var hint: String { message.texts[0] }
    var hintKind: MessageKind { message.kind }
    private var message: AppMessage {
        CO2GuidePhase.message(for: stage, target: target, greenIsShown: greenIsShownUnderTheTarget, isPlaced: isPlaced)
    }
    /// Review m2 and m5: the green under the target is drawn (always without live tops, and for the floor's spot).
    /// Task 116: with room for the whole sensor on it (`MonitorPlacementTarget.footing`).
    var greenIsShownUnderTheTarget: Bool {
        guard let target, liveTops != nil else { return true }
        return MonitorPlacementTarget.footing(of: target, in: spots) != nil
    }
    /// Task 116: where the strip starts along the rounded way: just ahead of the feet, and always on to its end
    /// (`GuideRibbon.startMeters`). Task 119: from the strip's state (`GuideStrip`).
    var stripStartMeters: Float { strip.startMeters }
    /// Another Spot shows only when it would go to another spot (review m4).
    var showsAnotherSpot: Bool { targeting.canGoToAnotherSpot && !isPlaced }
    /// Up close to any spot the aim marker judges the aim; far away the person follows the arrows. Always in a room
    /// with no spot to lead to.
    var judgesTheAim: Bool { targeting.judgesTheAim }
    /// Review S8: the spot on the real top (the live surface under it once read), where the ring and the pin stand.
    var spotOnTheTop: SIMD3<Float>? { target.map(spotOnTheLiveTop) }
    /// Review 2, M1: where the ghost stands now, so Place Here stores that point and no other.
    @ObservationIgnored private(set) var ghostPlace: SensorGhost.Place = .none
    /// Task 127 (A3): the ghost keeps its place until another has held for 0.3 s (`SensorGhostHold`).
    @ObservationIgnored private var ghostHold = SensorGhostHold()
    /// Task 127: the level hit the ghost stands on at the aim (the raw reading, as Place Here would store it), kept
    /// while it is held there after the cross left.
    @ObservationIgnored private(set) var ghostAimHit: SIMD3<Float>?
    /// Task 127 (A2): what the visit measured, for the recorder only (`CO2GuideVisitMeasures`).
    @ObservationIgnored private(set) var measures = CO2GuideVisitMeasures()
    @ObservationIgnored private var lastCheckNumber: Int?
    @ObservationIgnored private var lastCheck: PositionCheckMeasured?
    @ObservationIgnored private var greenProbedAt: TimeInterval = -.infinity
    @ObservationIgnored private var greenProbePoints: [SIMD3<Float>] = []
    @ObservationIgnored private var greenProbeRectangles: [MonitorPlacementPatch.Rectangle] = []
    @ObservationIgnored private var chevronsProbedAt: TimeInterval = -.infinity
    @ObservationIgnored private var lightReadAt: TimeInterval = -.infinity
    /// Review 1, Minor 4: when the reading under the spot was last accepted (not only asked for).
    @ObservationIgnored private var liveTopAcceptedAt: TimeInterval = -.infinity
    /// Review 1, Minor 7: the drawn chevrons, made again only when the strip changed.
    @ObservationIgnored private var chevronCache: (key: [Float], drawn: (trail: GuideChevronTrail, chevrons: [GuideChevronTrail.Chevron]))?
    @ObservationIgnored private var visitRecorded = false
    var placeHereTakes: SensorGhost.PlaceHere {
        SensorGhost.placeHereTakes(ghost == nil ? .none : ghostPlace, followsTheAim: ghostHold.followsTheAim,
                                   heldGhostOnScreen: ghost.map { held in lastCamera.map { Self.isOnScreen(held.position, camera: $0) } ?? false } ?? false)
    }
    /// Review 1 of task 127, I2: the camera of the last look, to tell whether a held ghost is on the screen.
    @ObservationIgnored private var lastCamera: ViewCamera?
    /// The open point of review 1: up close with the ghost on the spot, the newest look's cross on another level
    /// surface that never held (a soft bed), for the recorder when Place Here takes the spot.
    var unheldAim: SIMD3<Float>? { ghostPlace == .atTheSpot ? ghostHold.newestUnheldAim : nil }

    /// Review 1 of task 127, Minor 2: what was held is forgotten (the ghost was dropped, the target changed, or the
    /// numbers moved: a position check passed again, the true floor shift changed).
    func forgetTheHeldSensor() {
        ghostHold.forget()
        ghostAimHit = nil
    }

    static func isOnScreen(_ point: SIMD3<Float>, camera: ViewCamera) -> Bool {
        camera.project(point).map { $0.x >= 0 && $0.y >= 0 && $0.x <= camera.viewportSize.x && $0.y <= camera.viewportSize.y } ?? false
    }
    /// Review 2, M1: the ray straight down onto the top under the spot, for Place Here while the ghost stands there.
    var placeHereOriginUnderTheSpot: SIMD3<Float>? {
        guard placeHereTakes == .theTopUnderTheSpot, let spot = spotOnTheTop else { return nil }
        return spot + SIMD3(0, 0.3, 0)
    }
    /// Review 2 of task 127, I1: which ray Place Here casts, and so how its hit is judged.
    enum PlaceHereRay: Equatable {
        /// The fresh raycast at the middle of the screen; with a ghost under the cross, judged by
        /// `placeHereRay(afterTheCrossMet:)`.
        case theCross
        /// Straight down from the origin onto the top under the spot (`isUnderTheSpot`).
        case downUnderTheSpot(SIMD3<Float>)
        /// Straight down from the origin onto the surface under the held ghost (`isUnderTheGhost`).
        case downUnderTheGhost(SIMD3<Float>)
        /// The held ghost is off the screen: nothing is stored.
        case nothing
    }

    var placeHereRay: PlaceHereRay {
        switch placeHereTakes {
        case .theAim: return .theCross
        case .theTopUnderTheSpot: return placeHereOriginUnderTheSpot.map(PlaceHereRay.downUnderTheSpot) ?? .theCross
        case .theSurfaceUnderTheGhost: return placeHereOriginUnderTheGhost.map(PlaceHereRay.downUnderTheGhost) ?? .nothing
        case .nothing: return .nothing
        }
    }

    /// Review 2 of task 127, I1: the tap's own hit with the ghost under the cross counts only when it is level, can take
    /// the sensor, and is the ghost's surface by the hold's rule (the last look was up to a fifteenth of a second
    /// earlier, and a bed's edge reads the floor the next look). Nil: store the hit; otherwise the ray under the ghost.
    /// Review 3, Minor 1: a tap whose raycast met nothing (`hit` nil) takes the ray under the ghost too.
    func placeHereRay(afterTheCrossMet hit: RaycastHit?) -> PlaceHereRay? {
        guard ghost != nil, ghostPlace == .atTheAim, let ghostAimHit, let target else { return nil }
        guard let hit else { return .downUnderTheGhost(ghostAimHit + SIMD3(0, 0.3, 0)) }
        let (_, look) = ghostLook(hit, target: target)
        if SensorGhostHold.isOnTheSameSurface(look, as: ghostAimHit, patch: ghostHold.heldPatch) { return nil }
        return .downUnderTheGhost(ghostAimHit + SIMD3(0, 0.3, 0))
    }

    /// Task 127: the ray straight down onto the surface under the ghost, for Place Here while it is held where the aim
    /// was (the cross has just left that surface).
    var placeHereOriginUnderTheGhost: SIMD3<Float>? {
        guard placeHereTakes == .theSurfaceUnderTheGhost, let ghostAimHit else { return nil }
        return ghostAimHit + SIMD3(0, 0.3, 0)
    }

    /// Task 127: the surface found straight down for Place Here is the one the held ghost stands on.
    func isUnderTheGhost(_ hit: RaycastHit) -> Bool {
        guard let ghostAimHit else { return false }
        return SensorGhost.isUnderTheGhost(hit.position, normalY: hit.normal?.y ?? 0, ghost: ghostAimHit)
    }

    /// The top found straight down for Place Here is where the ghost stands. Review S5 of task 108: over a top drawn on
    /// its box (its real surface not found) the live surface counts as far from the box as the live tops look. Third
    /// round of task 112 (SF-5): so does a top still looked for, whose ghost stands on its box.
    func isUnderTheSpot(_ hit: RaycastHit) -> Bool {
        guard let spot = spotOnTheTop else { return false }
        let tolerance = targetHasNoLiveLevel ? MonitorSpotLiveTops.searchMeters : MonitorPlacementSpots.heightToleranceMeters
        return SensorGhost.isUnderTheSpot(hit.position, normalY: hit.normal?.y ?? 0, spot: spot, heightToleranceMeters: tolerance)
    }

    /// Review S1 of task 108: Place Here on the spot stores where the see-through sensor stands, on the green's agreed
    /// height once the target's top is found (second review S-new-1: the height of the part of the green the spot
    /// lies on), or a real surface the ray met a little higher (a book). Third round of task 112 (SF-5): while the top
    /// is still looked for, the real height the ray met over the box, or under it when another place agrees; on a top
    /// drawn on its box, never under a real surface the ray met (`MonitorSpotLiveTops.placeHere`).
    func onTheSpotsHeight(_ hit: RaycastHit) -> RaycastHit {
        guard let target, let liveTops else { return hit }
        let y = liveTops.placeHere(hit.position, on: target).y
        guard y != hit.position.y else { return hit }
        var matrix = hit.transform.simdMatrix
        matrix.columns.3.y = y
        guard let transform = try? SpatialTransform(validating: matrix) else { return hit }
        return RaycastHit(transform: transform, position: SIMD3(hit.position.x, y, hit.position.z), normal: hit.normal,
                          trackingQuality: hit.trackingQuality)
    }

    /// The target's top has no live level yet: still looked for, or drawn on its box.
    private var targetHasNoLiveLevel: Bool {
        guard let id = target?.objectID, let state = liveTops?.state(of: id) else { return false }
        switch state {
        case .looking, .onTheBox: return true
        case .found, .tooLow, .tooHigh: return false
        }
    }

    func cancel() {
        guideTask?.cancel()
        guideTask = nil
        wayTask?.cancel()
        wayTask = nil
        sideTask?.cancel()
        sideTask = nil
    }

    // MARK: - The spot

    /// "Another Spot": the path, pin and ring go to the next spot (`CO2GuideConstants.anotherSpotOrder`).
    func anotherSpot() {
        // Review M2: the aim still resting on the old spot's green doesn't take it straight back.
        guard targeting.anotherSpot(person: lastPerson, now: ProcessInfo.processInfo.systemUptime) else { return }
        targetChanged(reason: CO2GuideTargeting.Reason.anotherSpot.rawValue)
    }

    private func targetChanged(reason: String, evenTheSame: Bool = false) {
        let index = targeting.index
        guard index != targetIndex || evenTheSame, targets.indices.contains(index) else { return }
        let sameSpot = index == targetIndex
        targetIndex = index
        stage = targeting.stage
        loggedLiveTopY = nil
        forgetTheHeldSensor()
        liveTopReadAt = -.infinity
        AppLog.record("sensor", "co2 guide target \(index + 1) of \(targets.count) reason=\(reason) " + Self.facts(targets[index], geometry: geometry))
        makeGuide(keepingTheWay: sameSpot)
    }

    /// The floor plan of the room for this spot, away from the main thread. Task 116: for the same spot the way is
    /// kept while it still leads through free floor on the new plan.
    /// Second review m2: `replanning` keeps the old way drawn while the new route is looked for, then lets the first
    /// search replace it.
    private func makeGuide(keepingTheWay: Bool = false, replanning: Bool = false) {
        guideTask?.cancel()
        wayTask?.cancel()
        wayTask = nil
        guide = nil
        let kept = keepingTheWay ? way : nil
        if kept == nil {
            way = nil
            // Audit S4: the last route's strip stays until the new one is found, then fades out as it fades in.
            stripIsFromTheLastRoute = stripPoints != nil
        }
        waySearch = SensorSpotWaySearch()
        hasLoggedNoWay = false
        wayIsOpen = true
        guard let target else { return }
        let geometry = geometry
        // Review S3 of task 116: the route ends where the sensor goes.
        let spot = spotOnTheLiveTop(target)
        guideTask = Task { [weak self] in
            // Review of task 122: the kept way's strip on the new plan is worked out here too, away from the main thread.
            let (made, keptPlan) = await Task.detached(priority: .userInitiated) { () -> (SensorSpotGuide?, StripPlan?) in
                let guide = SensorSpotGuide(geometry: geometry, target: spot, targetObjectID: target.objectID)
                return (guide, kept.map { Self.stripPlan(for: $0, guide: guide) })
            }.value
            guard let self, !Task.isCancelled else { return }
            self.guide = made
            self.guideTask = nil
            // Task 119: a kept way's step on to the table, on the new plan.
            if let kept, self.way == kept { self.setStripPoints(keptPlan) }
            // No floor plan: no route will come, so the last one's strip goes.
            if made == nil, self.stripIsFromTheLastRoute { self.dropTheLastRoutesStrip() }
            if let kept, self.way == kept, replanning || !(made?.isOpen(kept) ?? false) {
                self.wayIsOpen = false
                if !replanning { AppLog.record("sensor", "co2 guide path blocked on the new floor plan") }
            }
            self.updateStripFloor()
            if made == nil { AppLog.record("sensor", "co2 guide no floor plan: the arrow and the pin lead in a straight line") }
        }
    }

    // MARK: - Every look

    /// `camera` is in the scan's numbers (the true floor shift taken off). `aim` is the marker's verdict on the
    /// middle of the screen, not yet steadied; `aimedHit` is the same raycast with its surface.
    func update(camera: ViewCamera, aim: MonitorAim?, aimedHit: RaycastHit?, now: TimeInterval, reduceMotion: Bool) {
        guard target != nil, !isPlaced else { return }
        lastCamera = camera
        var person = camera.position
        #if DEBUG
        if let debugPerson { person = debugPerson }
        #endif
        lastPerson = person
        // Task 135, fix round 2 (F3): every look too, so the return to the scan's spot ends its hold without a redraw.
        followTheFooting()
        let before = stage
        // The guide follows the person's choice: a rest on another spot's green makes it the target (M2, S1).
        let aimedPatch = aimedHit.flatMap { hit in spots.patches.firstIndex { $0.rectangles.contains { $0.contains(hit.position) } } }
        if let reason = targeting.update(person: person, aim: CO2GuideAimState(aim), aimedPatch: aimedPatch, now: now) {
            targetChanged(reason: reason.rawValue)
        }
        let distance = targeting.distance(from: person) ?? .infinity
        distanceMeters = distance
        let newStage = targeting.stage
        if newStage != before {
            stage = newStage
            AppLog.record("sensor", "co2 guide phase \(before.rawValue) to \(newStage.rawValue) distance=\(String(format: "%.2f", distance))")
            if newStage == .onGreen { PlacementFeel.shared.light() }
        }
        // Review m6 of task 119: "Good spot" each time the green is reached again, at most once every few seconds.
        if goodLine.update(onGreen: stage == .onGreen, now: now) { announceGoodSpot() }
        giveUpASpotWithNoRoom(camera: camera, now: now)
        updateWay(person: person, now: now)
        updateStrip()
        // Review S6 of task 116: the big arrow first, so the small one stays silent while it shows.
        updateTurnCue(camera: camera, person: person, now: now)
        updateArrow(camera: camera, person: person)
        updateGhost(aimedHit: aimedHit, person: person, now: now)
        recordWayLook(camera: camera, person: person, now: now)
    }

    /// Task 116: the big arrow, when neither the drawn strip nor the spot are on the screen, toward the strip (or the
    /// spot when no strip is needed). Its line is an `AppMessage` (`co2GuideTurnCue`).
    private func updateTurnCue(camera: ViewCamera, person: SIMD3<Float>, now: TimeInterval) {
        guard target != nil, !isPlaced else {
            turnCueTiming = CO2GuideTurnCueTiming()
            if turnCue != nil { turnCue = nil }
            return
        }
        // Task 119: the strip as drawn, from its start on to the table's edge.
        let line = strip.hiddenBecause == nil ? stripPoints.flatMap { points in
            GuideRibbon.drawing(along: points, fromMeters: strip.startMeters, toMeters: strip.endMeters, floorY: stripFloorY)?.middleLine
        } ?? [] : []
        var bottom = CO2GuideTurnCue.bottomInsetPoints
        if let panelTopPoints, panelTopPoints.isFinite, panelTopPoints > 0 {
            bottom = max(bottom, camera.viewportSize.y - panelTopPoints + CO2GuideTurnCue.diameterPoints / 2 + CO2GuideTurnCue.lineHeightPoints + 12)
        }
        // Review S5: a spot behind a wall of the scan isn't in view, wherever it projects. Review S1: a target behind
        // keeps the turn last shown until it is well past straight behind.
        let behindAWall = guide.map { !$0.hasClearView(from: person) } ?? false
        // Second review S1: a part of the strip behind a wall of the scan isn't in view.
        // Task 119: to the arrows while enough of them are drawn, else to the spot; the phase doesn't decide it, so it
        // doesn't flip with the phase near the green.
        // Task 119 (audit S10): what lies under the hint card or under Done isn't in view.
        let coveredBottom = panelTopPoints.map { max(camera.viewportSize.y - $0, 0) } ?? CO2GuideConstants.panelClearancePoints
        // Review of task 122: only the chevrons drawn count, so the parts with none are left out, measured from the
        // strip's start.
        let blocked = stripBlockedMeters.map { ($0.lowerBound - strip.startMeters)...($0.upperBound - strip.startMeters) }
        let visible = strip.hiddenBecause == nil
            ? GuideStrip.visibleMeters(fromMeters: strip.startMeters, toMeters: strip.endMeters, blocked: stripBlockedMeters) : 0
        let made = CO2GuideTurnCue.cue(camera: camera, strip: line, spot: spotOnTheTop,
                                       isClose: CO2GuideTurnCue.leadsToTheSpot(stripMeters: visible),
                                       spotIsBehindAWall: behindAWall, lastBehindTurn: turnCue?.behindTurn,
                                       stripIsInSight: { [guide] point in guide?.isInSight(point, from: person) ?? true }, bottomInset: bottom,
                                       coveredTopPoints: CO2GuideConstants.topClearancePoints, coveredBottomPoints: coveredBottom, blocked: blocked)
        // Second review m1: during the hold the cue is worked out for the held kind, so its words and direction agree.
        let rounded = turnCueTiming.update(made, now: now, heldKind: { [guide, spotOnTheTop, turnCue] kind in
            CO2GuideTurnCue.cue(camera: camera, strip: line, spot: spotOnTheTop, isClose: false, spotIsBehindAWall: behindAWall,
                                lastBehindTurn: turnCue?.behindTurn,
                                stripIsInSight: { point in guide?.isInSight(point, from: person) ?? true }, bottomInset: bottom,
                                coveredTopPoints: CO2GuideConstants.topClearancePoints, coveredBottomPoints: coveredBottom, kind: kind,
                                blocked: blocked)
        }).map { cue in
            CO2GuideTurnCue.Cue(kind: cue.kind, pointer: EdgePointer.Pointer(position: cue.pointer.position.rounded(.toNearestOrEven),
                                                                             angle: (cue.pointer.angle / 0.05).rounded() * 0.05, side: cue.pointer.side),
                                behindTurn: cue.behindTurn)
        }
        if rounded?.kind != turnCue?.kind {
            AppLog.record("sensor", "co2 guide turn cue \(rounded?.kind.rawValue ?? "none")")
        }
        if rounded != turnCue { turnCue = rounded }
    }

    /// The way again once the person has left it (task 116: more than 0.8 m off it, or it is blocked), at most once a
    /// second, away from the main thread (review S2). With no way found, not again until the person has moved 0.5 m
    /// (`SensorSpotWaySearch`).
    private func updateWay(person: SIMD3<Float>, now: TimeInterval) {
        guard let guide else { return }
        // Review S2: on the rounded way the strip is drawn along. Review S7: the faint strip's own space.
        // Audit m10: near where the person was on it, so a way that loops near itself doesn't make the start jump.
        if let roundedWay, !stripIsFromTheLastRoute { progressMeters = roundedWay.progress(of: person, near: progressMeters).meters }
        // Review m2 of task 119: from the person's place on the way as kept here (near where they were).
        if let stripPoints { ownSpaceEndMeters = guide.ownSpaceMeters(along: stripPoints, from: person, progressMeters: progressMeters) }
        // Task 116: only once the person has left the way (`CO2GuideConstants.routeLeaveMeters`) or it is blocked.
        guard waySearch.shouldSearch(person: person, way: way, wayIsOpen: wayIsOpen, now: now) else { return }
        waySearch.started(from: person, at: now)
        wayTask = Task { [weak self] in
            // Review of task 122: the strip and where no chevron may lie, with the way, away from the main thread.
            let (found, plan) = await Task.detached(priority: .userInitiated) { () -> (SensorSpotWay?, StripPlan?) in
                let way = guide.way(from: person)
                return (way, way.map { Self.stripPlan(for: $0, guide: guide) })
            }.value
            guard let self, !Task.isCancelled else { return }
            self.wayTask = nil
            self.waySearch.ended()
            let hadOne = self.way != nil
            // Task 116: no way from here (by the spot, or boxed in) keeps an open way there was, which still leads there.
            // Review m2: only while the person is still near it.
            let made = SensorSpotWaySearch.kept(found, old: self.wayIsOpen ? self.way : nil, person: self.lastPerson ?? person)
            // Review 2, S4: the same way again changes nothing drawn and says nothing.
            if made == self.way {
                if self.stripIsFromTheLastRoute { self.dropTheLastRoutesStrip() }
                return
            }
            self.way = made
            self.wayIsOpen = true
            // `made` is the way found here (the kept old way is the one already drawn, above).
            self.setStripPoints(made == found ? plan : made.map { Self.stripPlan(for: $0, guide: guide) })
            self.progressMeters = self.roundedWay.map { $0.progress(of: self.lastPerson ?? person).meters } ?? 0
            self.ownSpaceEndMeters = self.stripPoints.map { guide.ownSpaceMeters(along: $0, from: self.lastPerson ?? person) } ?? 0
            self.updateStrip()
            if let made {
                self.hasLoggedNoWay = false
                // Task 122: how far the spot is, so a way much shorter than that shows plainly, and whether it is the
                // straight line (no way through the free floor).
                let away = self.distanceMeters.map { String(format: "%.2f", $0) } ?? "none"
                AppLog.record("sensor", "co2 guide path made length=\(String(format: "%.2f", made.lengthMeters)) corners=\(max(made.points.count - 2, 0)) "
                              + "fromADoor=\(made.startsAtADoor) straight=\(made.isStraightLine) spotAway=\(away)")
            } else if hadOne || !self.hasLoggedNoWay {
                self.hasLoggedNoWay = true
                // Task 122: why there is no way: the spot is within reach, or the way is walled off.
                let why = guide.isWithinReach(self.lastPerson ?? person) ? "the spot is within reach" : "no way without crossing a wall, the big arrow points"
                AppLog.record("sensor", "co2 guide path none: \(why) spotAway=\(self.distanceMeters.map { String(format: "%.2f", $0) } ?? "none")")
            }
        }
    }

    /// Task 119: the strip's points for a way (with the step on to the table's edge). Task 122: and where along it no
    /// chevron may lie (on a wall or a piece of furniture). Review of task 122: made away from the main thread.
    struct StripPlan: Sendable {
        var points: [SIMD3<Float>]
        var blocked: [ClosedRange<Float>]
    }

    nonisolated static func stripPlan(for way: SensorSpotWay, guide: SensorSpotGuide?) -> StripPlan {
        let points = guide?.stripPoints(for: way) ?? way.points
        return StripPlan(points: points, blocked: guide?.chevronBlockedMeters(along: points) ?? [])
    }

    /// The strip of a plan, and the rounded way the person's progress is measured on.
    private func setStripPoints(_ plan: StripPlan?) {
        let points = plan?.points
        let wasTheLastRoutes = stripIsFromTheLastRoute
        stripIsFromTheLastRoute = false
        guard points != stripPoints || wasTheLastRoutes else { return }
        stripPoints = points
        stripBlockedMeters = plan?.blocked ?? []
        roundedWay = points.map { SensorSpotWay(points: GuideRibbon.rounded($0), chevrons: []) }
        stripPathMeters = roundedWay?.lengthMeters ?? 0
        wayRevision += 1
    }

    /// Audit S4: the new search found nothing (or there is no floor plan): the last route's strip goes.
    private func dropTheLastRoutesStrip() {
        setStripPoints(nil)
        progressMeters = 0
        ownSpaceEndMeters = 0
        updateStrip()
    }

    /// Task 119: what the strip draws now, from the person's place on it; the phase changes nothing.
    private func updateStrip() {
        // Review S3: with the last look's state, for the hysteresis at the strip's end.
        strip = GuideStrip.state(routeMeters: stripPoints == nil ? nil : stripPathMeters, progressMeters: progressMeters,
                                 ownSpaceEndMeters: ownSpaceEndMeters, stage: stage, hasSpot: target != nil, isPlaced: isPlaced, last: strip)
    }

    // MARK: - The real floor (review M1)

    /// A reading straight down, at most once a second while the strip is drawn, in the scan's numbers. Task 119 (audit
    /// S2): over a point of the strip ahead (0.6, 1.0 and 1.4 m past its start in turn), where the camera sees the floor,
    /// not under the iPad, from the iPad's height.
    static let floorReadAheadMeters: [Float] = [0.6, 1.0, 1.4]
    func wantsLiveFloor(now: TimeInterval) -> SIMD3<Float>? {
        guard guide != nil, let roundedWay, strip.hiddenBecause == nil, !isPlaced, let lastPerson, now - liveFloorReadAt >= 1 else { return nil }
        liveFloorReadAt = now
        floorReadIndex = (floorReadIndex + 1) % Self.floorReadAheadMeters.count
        let along = min(strip.startMeters + Self.floorReadAheadMeters[floorReadIndex], strip.endMeters)
        let point = roundedWay.lookAhead(from: roundedWay.points[0], meters: along)
        return SIMD3(point.x, lastPerson.y, point.z)
    }

    func liveFloor(_ hit: RaycastHit?) {
        guard let hit, let normal = hit.normal, normal.y > 0.9 else { return }
        // Review 2, m2: a reading on a bed or a desk keeps the last good one. Task 119 (audit S2): the middle of the last
        // few readings that agree with the scan's floor within 2 cm.
        if let guide, let floor = floorReadings.add(hit.position.y, modelFloorY: guide.floorY, scan: scanFloor) { liveFloorY = floor }
        updateStripFloor()
    }

    /// The strip's floor, when it moves by 2 mm or more. Task 119 (audit S2): the camera screen glides the strip to it
    /// instead of making it again; logged when it moves a centimetre.
    private func updateStripFloor() {
        guard let guide else { return }
        let floor = GuideFloor.y(modelFloorY: guide.floorY, scan: scanFloor, liveFloorY: liveFloorY)
        guard stripFloorY.map({ abs($0 - floor) >= 0.002 }) ?? true else { return }
        if stripFloorY.map({ abs($0 - floor) >= 0.01 }) ?? true {
            AppLog.record("sensor", "co2 guide floor dy=\(String(format: "%.3f", floor - guide.floorY)) live=\(liveFloorY.map { abs($0 - floor) < 1e-6 } ?? false)")
        }
        stripFloorY = floor
    }

    private func updateArrow(camera: ViewCamera, person: SIMD3<Float>) {
        guard let target else { return }
        let aimAt = guide?.arrowTarget(from: person, way: way) ?? target.position
        // Review m8 and m9: below Done at the top, above the panel at the bottom at any text size.
        var bottom = CO2GuideConstants.panelClearancePoints
        if let panelTopPoints, panelTopPoints.isFinite, panelTopPoints > 0 {
            bottom = max(bottom, camera.viewportSize.y - panelTopPoints + CO2GuideConstants.arrowDiameterPoints / 2 + 12)
        }
        let pointer = EdgePointer.pointer(camera: camera, target: aimAt, bottomInset: bottom,
                                          topInset: CO2GuideConstants.topClearancePoints).map { pointer in
            EdgePointer.Pointer(position: pointer.position.rounded(.toNearestOrEven),
                                angle: (pointer.angle / 0.05).rounded() * 0.05, side: pointer.side)
        }
        if pointer != arrow { arrow = pointer }
        // Review S6 of task 116: while the big arrow shows, VoiceOver says only its label; the small arrow under it
        // is silent.
        currentLine = turnCue.map(CO2GuideTurnCue.label(for:)) ?? pointer.map { CO2GuideText.direction($0.side) }
        if let line = currentLine {
            if line == spokenLine {
                // Review 2, S3: back to the line last said: the one waiting is dropped, so it can be said again later.
                if waitingLine != nil {
                    sideTask?.cancel()
                    sideTask = nil
                    waitingLine = nil
                }
            } else if line != waitingLine {
                announce(line)
            }
        } else {
            spokenLine = nil
            waitingLine = nil
            sideTask?.cancel()
            sideTask = nil
            // Review 2, S3: the spot was on the screen; the same side is new again next time.
            sidePacing.spoke(nil, at: ProcessInfo.processInfo.systemUptime)
        }
    }

    /// Task 119 (audit m9): "Good spot" once when the aim lands on the green, paced as the side lines are, so VoiceOver
    /// hears what the check mark shows.
    private func announceGoodSpot() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        guard let spokenLines else {
            UIAccessibility.post(notification: .announcement, argument: SensorSpotText.good)
            return
        }
        // Review 1 of task 141, I3: after the gap to the line spoken last, if the aim is still on the green.
        Task { [weak self] in
            while let wait = self?.spokenLines?.gapWait(), wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard let self, self.stage == .onGreen else { return }
            spokenLines.speakNow(SensorSpotText.good)
        }
    }

    /// VoiceOver says the side when it changes, paced as the aim line is. Review S3: a side the pacing holds back
    /// waits and is spoken then, the newest one, and counts as said only once it was.
    private func announce(_ line: String) {
        sideTask?.cancel()
        sideTask = nil
        waitingLine = nil
        guard UIAccessibility.isVoiceOverRunning else {
            spokenLine = line
            return
        }
        guard let wait = sidePacing.wait(before: line, at: ProcessInfo.processInfo.systemUptime) else {
            spokenLine = line
            return
        }
        waitingLine = line
        sideTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            // Review 1 of task 141, I3: and the gap to every other line of the screen.
            while !Task.isCancelled, let gap = self?.spokenLines?.gapWait(), gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
            guard let self, !Task.isCancelled else { return }
            guard self.currentLine == line else {
                if self.waitingLine == line { self.waitingLine = nil }
                self.sideTask = nil
                return
            }
            self.sidePacing.spoke(line, at: ProcessInfo.processInfo.systemUptime)
            self.spokenLine = line
            self.waitingLine = nil
            self.sideTask = nil
            if let spokenLines = self.spokenLines { spokenLines.speakNow(line) } else { UIAccessibility.post(notification: .announcement, argument: line) }
        }
    }

    /// Review S6: up close the ghost stands where the aim meets a level surface from the first look, which is where
    /// Place Here puts the sensor (the same raycast at the middle of the screen); green only when all of it is on
    /// green. While the aim meets no level surface it stands on the spot to show where to go, and Place Here then
    /// takes the top straight down under the spot (review 2, M1), so it always stores where the ghost stands.
    /// Task 127 (A3): the ghost holds still. It changes place (the aim or the spot, or another surface at the aim)
    /// only once the new place has held 0.3 s (`SensorGhostHold`), and never goes to the floor while the spot is on a
    /// top (`SensorGhost.aimCanTakeTheSensor`). Held where the aim was, it stays there and Place Here takes the surface
    /// straight down under it.
    private func updateGhost(aimedHit: RaycastHit?, person: SIMD3<Float>, now: TimeInterval) {
        guard let target else {
            ghost = nil
            ghostPlace = .none
            forgetTheHeldSensor()
            if sensorStandsAtTheAim { sensorStandsAtTheAim = false }
            return
        }
        let (levelHit, look) = ghostLook(aimedHit, target: target)
        let movesBefore = ghostHold.moves
        ghostPlace = ghostHold.update(look, now: now)
        // Audit S7: the sensor at the aim says where it would go, so the aim marker steps back. Task 127: by the held
        // place, so the marker doesn't flicker either.
        let atTheAim = ghostPlace == .atTheAim
        if atTheAim != sensorStandsAtTheAim { sensorStandsAtTheAim = atTheAim }
        if ghostPlace != .atTheAim { ghostAimHit = nil }
        defer { recordGhostLook(now: now, moved: ghostHold.moves != movesBefore) }
        switch ghostPlace {
        case .none:
            ghost = nil
        case .atTheAim:
            // Task 127: held where the aim was (the cross has just left its surface): it stands still, turned to the person.
            guard ghostHold.followsTheAim, let hit = levelHit else { break }
            ghostAimHit = hit.position
            // Review 2, m5: the fit along the top under the aim, and the ghost drawn square to it. Review S5 of task
            // 108: over a top drawn on its box, judged on the green under the real surface the aim meets.
            let judged = liveTops?.onItsBox(hit.position) ?? hit.position
            let fit = SensorGhost.fit(at: judged, in: spots)
            let fits = fit?.fits == true || (target.isMarkedSpot && spots.fallback?.contains(judged) == true)
            let facing = SensorGhost.squareFacing(toward: Self.facing(from: hit.position, to: person), alongX: fit?.alongX ?? target.alongX)
            // Second review m2 of task 119: over a top drawn on its box, the ghost stands where it is judged (on the
            // box's green), as Place Here stores it there.
            // Task 122: never a green glow on the floor (a room with no tops has its marked spot there).
            let green = SensorGhost.glowsGreen(fitsTheGreen: fits, onTheFloor: target.isOnTheFloor)
            ghost = Ghost(position: judged, facing: facing, look: green ? .green : .grey)
        case .atTheSpot:
            let facing = SensorGhost.squareFacing(toward: Self.facing(from: target.position, to: person), alongX: target.alongX)
            // Review m5 of task 108: grey, like the ghost off the green, until the top's green shows.
            let green = SensorGhost.glowsGreen(fitsTheGreen: greenIsShownUnderTheTarget, onTheFloor: target.isOnTheFloor)
            ghost = Ghost(position: spotOnTheLiveTop(target), facing: facing, look: green ? .green : .grey)
        }
        logSensorHeights()
    }

    /// Task 127: one look's level hit that can take the sensor (`SensorGhost.aimCanTakeTheSensor`), and the look for
    /// the hold: which drawn patch the aim is on (one surface, review 1 I1), and whether it is the target's own green,
    /// which waits together with the spot (I2).
    private func ghostLook(_ aimedHit: RaycastHit?, target: MonitorPlacementTarget) -> (RaycastHit?, SensorGhostHold.Look) {
        let floorY = stripFloorY ?? geometry?.floorY
        let levelHit = aimedHit.flatMap { hit -> RaycastHit? in
            guard (hit.normal?.y ?? 0) > 0.9 else { return nil }
            let judged = liveTops?.onItsBox(hit.position) ?? hit.position
            return SensorGhost.aimCanTakeTheSensor(aimY: hit.position.y, floorY: floorY, targetIsOnTheFloor: target.isOnTheFloor,
                                                   onDrawnGreen: SensorGhost.isOnDrawnGreen(judged, in: spots)) ? hit : nil
        }
        let judgedAim = levelHit.map { liveTops?.onItsBox($0.position) ?? $0.position }
        let aimPatch = judgedAim.flatMap { point in spots.patches.firstIndex { $0.rectangles.contains { $0.contains(point) } } }
        let onTheTargetsGreen = judgedAim.map { point in
            aimPatch.map { $0 == target.patchIndex } ?? (target.isMarkedSpot && spots.fallback?.contains(point) == true)
        } ?? false
        return (levelHit, SensorGhostHold.Look(SensorGhost.place(stage: stage, aimIsOnALevelSurface: levelHit != nil),
                                               aim: levelHit?.position, patch: aimPatch, onTheTargetsGreen: onTheTargetsGreen))
    }

    /// Task 122: the recorder says where the sensor's base stands, where the green is drawn and the live top they use,
    /// above the scan's floor (in the scan's numbers, before the visit's true floor shift), when the base moves by
    /// half a centimetre or more.
    @ObservationIgnored private var loggedSensorBaseY: Float?
    private func logSensorHeights() {
        guard let ghost, !isPlaced else { return }
        let heights = SensorGhost.heights(at: ghost.position, spots: spots)
        guard loggedSensorBaseY.map({ abs($0 - heights.base) >= 0.005 }) ?? true else { return }
        loggedSensorBaseY = heights.base
        let floor = geometry?.floorY ?? 0
        func above(_ y: Float?) -> String { y.map { String(format: "%.3f", $0 - floor) } ?? "none" }
        AppLog.record("sensor", "co2 guide sensor heights aboveFloor base=\(above(heights.base)) green=\(above(heights.green)) "
                      + "liveTop=\(above(heights.top)) reading=\(above(ghost.position.y)) at=\(ghostPlace.rawValue)")
    }

    /// Review S1 of task 108: the height the green of that top is drawn at (its agreed live height, or its box until
    /// then), the same number for the ring, the pin, the see-through sensor and Place Here. Task 116: where the whole
    /// sensor lies on the drawn green (`MonitorPlacementTarget.footing`), moved in when part of it is left out past the
    /// top's real edge.
    private func spotOnTheLiveTop(_ target: MonitorPlacementTarget) -> SIMD3<Float> {
        if liveTops != nil, let footing = MonitorPlacementTarget.footing(of: target, in: spots) { return footing }
        return liveTops?.spot(for: target) ?? target.position
    }

    /// Task 108: the green moved onto a live top, or a top was refused. The ghost, the ring and the pin follow; a target
    /// whose top is too low or too high for a sensor gives way to the next spot that isn't.
    /// Review S2: when every spot's top is refused the guide leads nowhere (no arrow, pin, ring or see-through
    /// sensor) and says to set the sensor on a table or shelf; once a top is allowed again it leads there.
    func liveTopsChanged(_ live: MonitorSpotLiveTops, shown: MonitorPlacementSpots) {
        liveTops = live
        spots = shown
        defer { followTheFooting() }
        // Task 116: a spot whose drawn green has no room for the whole sensor (part of it left out past the top's real
        // edge) is refused too (`MonitorSpotLiveTops.refuses(_:shown:)`).
        // Task 135, fix round 1 (m3): a spot given up for no room stays refused while its green is the same.
        guard !isPlaced, let reason = targeting.leaveARefusedSpot({ live.refuses($0, shown: shown) },
                                                                person: lastPerson, now: ProcessInfo.processInfo.systemUptime,
                                                                greenOf: greenOf(shown)) else { return }
        switch reason {
        case .everyLiveTopRefused:
            leadsNowhere = true
            stage = targeting.stage
            ghost = nil
            ghostPlace = .none
            forgetTheHeldSensor()
            arrow = nil
            makeGuide()
            AppLog.record("sensor", "co2 guide every live top refused: no spot to lead to")
        case .liveTopAllowed:
            leadsNowhere = false
            targetChanged(reason: reason.rawValue, evenTheSame: true)
        case .liveTopRefused, .anotherSpot, .aimRested:
            targetChanged(reason: reason.rawValue)
        }
    }

    /// Review S3 of task 116: when the spot moved on its top to where the whole sensor lies on drawn green, the target
    /// moves there and the route is made again to end there, so the pin, the sensor, the big arrow, Place Here and the
    /// route agree. Task 135: at the same update, however short the move (`MonitorPlacementTarget.followedSpot`); the
    /// way is looked for again past `footingMovesRouteMeters`, else kept with its last step aimed anew.
    private func followTheFooting() {
        // Second review m3: the decision is the package's (`MonitorPlacementTarget.followedSpot`).
        // Fix round 2 (F3): the targeting moves it, back to the scan's spot only after the sensor fitted there a second.
        guard !isPlaced, !leadsNowhere, let target, liveTops != nil,
              let footing = targeting.followTheFooting(in: spots, now: ProcessInfo.processInfo.systemUptime) else { return }
        let searchesAgain = MonitorPlacementTarget.footingMovesTheRoute(from: target.position, to: footing)
        AppLog.record("sensor", "co2 guide spot moved to where the sensor fits dx=\(String(format: "%.2f", simd_distance(SIMD2(target.position.x, target.position.z), SIMD2(footing.x, footing.z)))) wayAgain=\(searchesAgain)")
        // Second review m2: the old strip stays until the new route is ready.
        makeGuide(keepingTheWay: true, replanning: searchesAgain)
    }

    /// Task 135, fix round 1 (m3): each target's drawn green in `shown`, by its index.
    private func greenOf(_ shown: MonitorPlacementSpots) -> (Int) -> [MonitorPlacementPatch.Rectangle] {
        let targets = targets
        return { index in
            guard targets.indices.contains(index), let patch = targets[index].patchIndex, shown.patches.indices.contains(patch) else { return [] }
            return shown.patches[patch].rectangles
        }
    }

    /// Task 135, fix round 1 (m6): the patches whose spot the guide refuses, so the aim marker gives no "Good spot" there.
    var refusedPatches: Set<Int> { Set(targeting.refused.compactMap { targets.indices.contains($0) ? targets[$0].patchIndex : nil }) }

    /// Second review S2 of task 116: a spot whose drawn green has no room for the sensor is given up after
    /// `GuideNoRoomWait.seconds` with it on the screen, whatever is still to be read.
    private func giveUpASpotWithNoRoom(camera: ViewCamera, now: TimeInterval) {
        guard !isPlaced, !leadsNowhere, let target, let liveTops, let patchIndex = target.patchIndex,
              spots.patches.indices.contains(patchIndex) else { noRoomWait = GuideNoRoomWait(); return }
        let noRoom = !spots.patches[patchIndex].rectangles.isEmpty && MonitorPlacementTarget.footing(of: target, in: spots) == nil
        let spot = spotOnTheLiveTop(target)
        let inView = camera.project(spot).map { $0.x >= 0 && $0.y >= 0 && $0.x <= camera.viewportSize.x && $0.y <= camera.viewportSize.y } ?? false
        guard noRoomWait.update(noRoom: noRoom, topInView: inView, now: now) else { return }
        noRoomWait = GuideNoRoomWait()
        let shown = spots
        // Task 135, fix round 1 (m3): given up until its green changes, so the aim can't take it back at the next redraw.
        targeting.giveUp(targeting.index, green: shown.patches[patchIndex].rectangles)
        guard let reason = targeting.leaveARefusedSpot({ liveTops.refuses($0, shown: shown) },
                                                        person: lastPerson, now: ProcessInfo.processInfo.systemUptime,
                                                        greenOf: greenOf(shown)) else { return }
        AppLog.record("sensor", "co2 guide spot with no room for the sensor given up")
        switch reason {
        case .everyLiveTopRefused:
            leadsNowhere = true
            stage = targeting.stage
            ghost = nil
            ghostPlace = .none
            forgetTheHeldSensor()
            arrow = nil
            makeGuide()
        case .liveTopAllowed, .liveTopRefused, .anotherSpot, .aimRested:
            targetChanged(reason: reason.rawValue)
        }
    }

    /// The ghost, the ring and the pin stand on the real table, not on the scan's box: the live surface under the
    /// spot, from the session's raycast straight down (`Raycasting.raycast(origin:direction:)`), at most once a
    /// second (review S8: far away too, for the pin; up close it is read again as the person comes near).
    func wantsLiveTop(now: TimeInterval) -> SIMD3<Float>? {
        guard !isPlaced, let target, now - liveTopReadAt >= 1 else { return nil }
        liveTopReadAt = now
        return target.position + SIMD3(0, 0.3, 0)
    }

    /// For the recorder: the reading under the spot, within 10 cm of the box top again (review S1). The reading itself
    /// goes to the live tops as one look; the spot's height is the green's.
    func liveTop(_ hit: RaycastHit?) {
        guard let target, let hit, let normal = hit.normal, normal.y > 0.9,
              abs(hit.position.y - target.position.y) <= MonitorPlacementSpots.heightToleranceMeters else { return }
        if loggedLiveTopY.map({ abs($0 - hit.position.y) > 0.005 }) ?? true {
            AppLog.record("sensor", "co2 guide live top dy=\(String(format: "%.3f", hit.position.y - target.position.y))")
        }
        loggedLiveTopY = hit.position.y
        liveTopAcceptedAt = ProcessInfo.processInfo.systemUptime
    }

    // MARK: - The recorder's visit measures (task 127, A2)

    /// The drawn green of the target (its patch's rectangles on the live top, or the marked spot's square on a top).
    private var targetGreen: [MonitorPlacementPatch.Rectangle] {
        guard let target, !target.isOnTheFloor else { return [] }
        if let index = target.patchIndex { return spots.patches.indices.contains(index) ? spots.patches[index].rectangles : [] }
        return spots.fallback.map { [$0.rectangle] } ?? []
    }

    /// 4c: one look of the ghost, with the surface straight under it when known: the aim's reading at the aim, the
    /// reading under the spot (at most a second old) at the spot.
    private func recordGhostLook(now: TimeInterval, moved: Bool) {
        guard let ghost, !isPlaced else {
            measures.ghost.look(at: now, position: nil, moved: false, surfaceY: nil)
            return
        }
        let base = SensorGhost.heights(at: ghost.position, spots: spots).base
        let surface: Float?
        switch ghostPlace {
        case .atTheAim: surface = ghostAimHit?.y
        case .atTheSpot: surface = now - liveTopAcceptedAt <= 1.5 ? loggedLiveTopY : nil
        case .none: surface = nil
        }
        measures.ghost.look(at: now, position: SIMD3(ghost.position.x, base, ghost.position.z), moved: moved, surfaceY: surface)
    }

    /// 4d: the chevrons drawn now, on the real floor.
    /// Review 1, Minor 7: made again only when the strip, its start or end, or its floor changed.
    private func drawnChevrons() -> (trail: GuideChevronTrail, chevrons: [GuideChevronTrail.Chevron])? {
        guard let stripPoints, strip.hiddenBecause == nil, !isPlaced else { return nil }
        let key: [Float] = [Float(wayRevision), (strip.startMeters * 100).rounded(), (strip.endMeters * 100).rounded(), ((stripFloorY ?? 0) * 1000).rounded()]
        if let chevronCache, chevronCache.key == key { return chevronCache.drawn }
        let trail = GuideChevronTrail(points: stripPoints, floorY: stripFloorY, blocked: stripBlockedMeters)
        let drawn = (trail, trail.chevrons(fromMeters: strip.startMeters, toMeters: strip.endMeters, atSeconds: nil))
        chevronCache = (key, drawn)
        return drawn
    }

    /// 4d: time more than an arm's length from the spot with nothing on the screen that shows the way.
    private func recordWayLook(camera: ViewCamera, person: SIMD3<Float>, now: TimeInterval) {
        // Review 1, Minor 7: the chevrons and the spot are looked at only when they can decide it.
        guard GuideArrowMeasures.showsNoWay(spotMeters: distanceMeters, chevronOnScreen: false, edgeArrow: arrow != nil,
                                            bigArrow: turnCue != nil, spotInView: false) else {
            measures.wayLook(at: now, showsNoWay: false)
            return
        }
        let chevronOnScreen = drawnChevrons()?.chevrons.contains { Self.isOnScreen($0.center, camera: camera) } ?? false
        let spotInView = !chevronOnScreen && (spotOnTheTop.map { Self.isOnScreen($0, camera: camera) && (guide?.hasClearView(from: person) ?? true) } ?? false)
        measures.wayLook(at: now, showsNoWay: !chevronOnScreen && !spotInView)
    }

    /// 4a: a position check of the visit ended; the error it leaves at the spot, logged once per check.
    func positionChecked(_ measured: PositionCheckMeasured?) {
        guard let measured, measured.number != lastCheckNumber else { return }
        lastCheckNumber = measured.number
        lastCheck = measured
        guard let spot = spotOnTheTop else {
            AppLog.record("sensor", "co2 guide spot error at the spot unknown: no spot yet (check \(measured.number))")
            return
        }
        guard let error = SpotErrorAtTheSpot.at(spot, estimate: measured.estimate, samplesMiddle: measured.samplesMiddle) else {
            // Review 1, Minor 3: an earlier check's error doesn't stand for this one.
            measures.spotError = nil
            AppLog.record("sensor", "co2 guide spot error at the spot unknown: check \(measured.number) couldn't measure it")
            return
        }
        measures.spotError = error
        AppLog.record("sensor", error.recordLine)
    }

    /// 4b: once a second while the target's green is on the screen and within 2.5 m, the points to probe straight
    /// down (`GreenSupport.gridPoints`), from 30 cm over each.
    func wantsGreenProbe(now: TimeInterval, camera: ViewCamera) -> [SIMD3<Float>]? {
        guard !isPlaced, CO2GuideMeasureConstants.probeIsDue(now: now, lastOwn: greenProbedAt, lastOther: chevronsProbedAt), let distanceMeters,
              distanceMeters <= CO2GuideMeasureConstants.greenProbeMeters else { return nil }
        let green = targetGreen
        let points = GreenSupport.gridPoints(of: green)
        guard !points.isEmpty else { return nil }
        let middle = points.reduce(SIMD3<Float>(repeating: 0), +) / Float(points.count)
        guard let seen = camera.project(middle), seen.x >= 0, seen.y >= 0, seen.x <= camera.viewportSize.x, seen.y <= camera.viewportSize.y else { return nil }
        greenProbedAt = now
        greenProbePoints = points
        greenProbeRectangles = green
        return points.map(GreenSupport.origin(over:))
    }

    /// 4b: the probes' answers (in the order asked), and ARKit's horizontal planes now.
    func greenProbed(_ hits: [RaycastHit?], planes: [LevelPlane]) {
        guard hits.count == greenProbePoints.count, !greenProbePoints.isEmpty else { return }
        let level = hits.map { hit in hit.flatMap { ($0.normal?.y ?? 0) > 0.9 ? $0.position : nil } }
        let result = GreenSupport.judge(points: greenProbePoints, hits: level)
        measures.greenProbed(result)
        let n = { (value: Float, digits: Int) in String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value) }
        // Task 135: what each ray met, so a low support says whether the green hangs off, lies under something or
        // the rays met nothing.
        var line = "co2 guide green on the top support=\(n(result.share, 2)) (\(result.supported) of \(result.probed)) "
            + "overhang=\(result.overhangMeters.map { n($0, 2) } ?? "all") m away=\(distanceMeters.map { n($0, 2) } ?? "none") m "
            + "over=\(result.over) missed=\(result.missed) dy=\(GreenSupport.heightsLine(points: greenProbePoints, hits: level))"
        if let plane = GreenAgainstThePlane.compare(greenProbeRectangles, planes: planes) {
            line += " plane=\(plane.plane.kind) inside=\(n(plane.insideShare, 2)) offDepth=\(n(plane.alongDepthMeters, 3)) m "
                + "offWidth=\(n(plane.alongWidthMeters, 3)) m planeDy=\(n(plane.dyMeters, 3)) m planeSize=\(n(plane.plane.width, 2))x\(n(plane.plane.depth, 2)) m"
        } else {
            line += " plane=none"
        }
        AppLog.record("sensor", line)
    }

    /// 4d: once a second while chevrons are drawn, the room model's verdict on them, and up to 8 of them to probe
    /// straight down from the iPad's height.
    func wantsChevronProbe(now: TimeInterval) -> [SIMD3<Float>]? {
        guard CO2GuideMeasureConstants.probeIsDue(now: now, lastOwn: chevronsProbedAt, lastOther: greenProbedAt), let drawn = drawnChevrons(), !drawn.chevrons.isEmpty,
              let lastPerson else { return nil }
        chevronsProbedAt = now
        if let guide {
            let clearance = guide.arrowClearance(of: drawn.chevrons, on: drawn.trail)
            measures.chevronsMeasured(clearance)
            if clearance.pastWalls > 0 { AppLog.record("sensor", clearance.recordLine) }
        }
        return GuideArrowMeasures.probed(drawn.chevrons, progressMeters: progressMeters).map { SIMD3($0.center.x, lastPerson.y, $0.center.z) }
    }

    /// 4d: the probes' answers: a chevron whose probe met something over the floor reading lies on it.
    func chevronsProbed(_ hits: [RaycastHit?]) {
        guard let floor = stripFloorY else { return }
        let on = hits.filter { GuideArrowMeasures.liesOnSomething(hitY: $0?.position.y, floorY: floor) }.count
        measures.chevronsProbed(onSomething: on)
        if on > 0 { AppLog.record("sensor", "co2 guide arrows on something live=\(on) of \(hits.count)") }
    }

    /// The light, once a second, for the visit's line.
    func noteLight(_ lumens: Float?, now: TimeInterval) {
        guard now - lightReadAt >= 1 else { return }
        lightReadAt = now
        measures.light(lumens)
    }

    /// 4f: the camera screen closes: the ghost's summary, the arrows' and the visit's line, once.
    /// Task 131, review 1: `testWalk` adds `testWalk=on` at the end of the visit line (`TestWalk.visitLine`).
    func recordTheVisit(_ comeBack: ComeBackMeasures, build: Int?, copy: CO2GuideVisitMeasures.Copy?, testWalk: Bool = false) {
        guard !visitRecorded else { return }
        visitRecorded = true
        // The error at the spot where the guide led in the end.
        if let lastCheck, let spot = spotOnTheTop {
            measures.spotError = SpotErrorAtTheSpot.at(spot, estimate: lastCheck.estimate, samplesMiddle: lastCheck.samplesMiddle)
        }
        AppLog.record("sensor", measures.ghost.summaryLine)
        let n = { (value: Float?) in value.map { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "none" }
        AppLog.record("sensor", "co2 guide arrows summary leastWall=\(n(measures.leastWallClearanceMeters)) m leastFurniture=\(n(measures.leastFurnitureClearanceMeters)) m "
                      + "mostOnSomething=\(measures.arrowsOnFurniture.map(String.init) ?? "none") mostPastWalls=\(measures.arrowsPastWalls.map(String.init) ?? "none") "
                      + "noWayShown=\(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), measures.noWayShownSeconds)) s")
        AppLog.record("sensor", TestWalk.visitLine(measures.visitScoreLine(build: build, copy: copy, foundSeconds: comeBack.foundAfterSeconds, placingOpenSeconds: comeBack.placingOpenedAfterSeconds), walkIsOn: testWalk))
    }

    // MARK: - Placed

    /// Place Here: the ghost turns solid white with a check mark for half a second.
    func placed(at position: SIMD3<Float>) {
        guard !isPlaced else { return }
        isPlaced = true
        arrow = nil
        turnCue = nil
        if sensorStandsAtTheAim { sensorStandsAtTheAim = false }
        updateStrip()
        currentLine = nil
        sideTask?.cancel()
        sideTask = nil
        ghost = Ghost(position: position, facing: ghost?.facing ?? SIMD3(0, 0, 1), look: .placed)
        PlacementFeel.shared.success()
        AppLog.record("sensor", "co2 guide placed stage=\(stage.rawValue) target=\(targetIndex + 1) of \(targets.count)")
    }

    /// The level way from `point` to `person`.
    static func facing(from point: SIMD3<Float>, to person: SIMD3<Float>) -> SIMD3<Float> {
        let flat = SIMD3<Float>(person.x - point.x, 0, person.z - point.z)
        return simd_length(flat) > 1e-4 ? simd_normalize(flat) : SIMD3(0, 0, 1)
    }

    /// For the flight recorder only.
    /// Task 122: with the top's kind and how high its spot is over the floor, so a marked spot on a tall cabinet shows.
    static func facts(_ target: MonitorPlacementTarget, geometry: RoomGeometry? = nil) -> String {
        let kind = target.objectID.flatMap { id in geometry?.objects.first { $0.id == id } }.map(\.category) ?? "none"
        let high = geometry?.floorY.map { String(format: "%.2f", target.position.y - $0) } ?? "none"
        return "on=\(target.isOnTheFloor ? "floor" : (target.isMarkedSpot ? "markedTop" : "patch")) room=\(String(format: "%.3f", target.roomMeters)) "
            + "area=\(String(format: "%.2f", target.areaSquareMeters)) top=\(kind) aboveFloor=\(high)"
    }
}
