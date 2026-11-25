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

    let spots: MonitorPlacementSpots
    let targets: [MonitorPlacementTarget]
    private(set) var targetIndex = 0
    private(set) var stage: CO2GuidePhase.Stage = .far
    /// Rounded to whole points and a few degrees, so the screen redraws only when the arrow really moves.
    private(set) var arrow: EdgePointer.Pointer?
    /// The ghost turned white: the sensor was placed.
    private(set) var isPlaced = false

    @ObservationIgnored private var phase = CO2GuidePhase()
    @ObservationIgnored private let geometry: RoomGeometry?
    @ObservationIgnored private var guide: SensorSpotGuide?
    @ObservationIgnored private var guideTask: Task<Void, Never>?
    @ObservationIgnored private(set) var way: SensorSpotWay?
    /// Goes up each time the way is made again, so the renderer rebuilds the strip.
    @ObservationIgnored private(set) var wayRevision = 0
    @ObservationIgnored private var wayTriedAt: TimeInterval = -.infinity
    /// How far along the way the person is.
    @ObservationIgnored private(set) var progressMeters: Float = 0
    /// Seen from above, from the person to the spot.
    @ObservationIgnored private(set) var distanceMeters: Float?
    @ObservationIgnored private(set) var ghost: Ghost?
    /// The live surface under the spot, read at most once a second while close.
    @ObservationIgnored private var liveTopY: Float?
    @ObservationIgnored private var liveTopReadAt: TimeInterval = -.infinity
    @ObservationIgnored private var spokenSide: EdgePointer.Side?
    /// Where the person stood at the last look, for Another Spot.
    @ObservationIgnored private var lastPerson: SIMD3<Float>?
    @ObservationIgnored private var sidePacing = SpokenLinePacing()
    #if DEBUG
    /// The iPad drive's made-up place of the person, in the scan's numbers. Nil everywhere else.
    @ObservationIgnored var debugPerson: SIMD3<Float>?
    #endif

    init(zones: MonitorPlacementZones, geometry: RoomGeometry?) {
        spots = zones.spots
        targets = MonitorPlacementTarget.targets(of: zones.spots)
        self.geometry = geometry
        AppLog.record("sensor", "co2 guide targets=\(targets.count) first=\(targets.first.map(Self.facts) ?? "none")")
        PlacementFeel.shared.recordOnce()
        makeGuide()
    }

    var target: MonitorPlacementTarget? { targets.indices.contains(targetIndex) ? targets[targetIndex] : nil }
    var hint: String { CO2GuidePhase.hint(for: stage, target: target) }
    var hintKind: MessageKind { CO2GuidePhase.message(for: stage, target: target).kind }
    /// Another Spot shows only with two spots or more.
    var showsAnotherSpot: Bool { targets.count > 1 && !isPlaced }
    /// Up close the aim marker judges the aim; far away the person follows the arrows.
    var judgesTheAim: Bool { phase.judgesTheAim }

    func cancel() {
        guideTask?.cancel()
        guideTask = nil
    }

    // MARK: - The spot

    /// "Another Spot": the path, pin and ring go to the next spot (`CO2GuideConstants.anotherSpotOrder`).
    func anotherSpot() {
        let next = MonitorPlacementTarget.next(after: targetIndex, in: targets, person: lastPerson)
        setTarget(next, reason: "anotherSpot")
    }

    private func setTarget(_ index: Int, reason: String) {
        guard index != targetIndex, targets.indices.contains(index) else { return }
        targetIndex = index
        liveTopY = nil
        liveTopReadAt = -.infinity
        AppLog.record("sensor", "co2 guide target \(index + 1) of \(targets.count) reason=\(reason) " + Self.facts(targets[index]))
        makeGuide()
    }

    /// The floor plan of the room for this spot, away from the main thread.
    private func makeGuide() {
        guideTask?.cancel()
        guide = nil
        way = nil
        wayRevision += 1
        wayTriedAt = -.infinity
        guard let target else { return }
        let geometry = geometry
        guideTask = Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) {
                SensorSpotGuide(geometry: geometry, target: target.position, targetObjectID: target.objectID)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.guide = made
            self.guideTask = nil
            if made == nil { AppLog.record("sensor", "co2 guide no floor plan: the arrow and the pin lead in a straight line") }
        }
    }

    // MARK: - Every look

    /// `camera` is in the scan's numbers (the true floor shift taken off). `aim` is the marker's verdict on the
    /// middle of the screen, not yet steadied; `aimedHit` is the same raycast with its surface.
    func update(camera: ViewCamera, aim: MonitorAim?, aimedHit: RaycastHit?, now: TimeInterval, reduceMotion: Bool) {
        guard let target, !isPlaced else { return }
        var person = camera.position
        #if DEBUG
        if let debugPerson { person = debugPerson }
        #endif
        lastPerson = person
        let distance = simd_distance(SIMD2(person.x, person.z), SIMD2(target.position.x, target.position.z))
        distanceMeters = distance
        let before = stage
        let newStage = phase.update(distanceMeters: distance, aim: CO2GuideAimState(aim), now: now)
        if newStage != before {
            stage = newStage
            AppLog.record("sensor", "co2 guide phase \(before.rawValue) to \(newStage.rawValue) distance=\(String(format: "%.2f", distance))")
            if newStage == .onGreen { PlacementFeel.shared.light() }
        }
        // The guide follows the person's choice: a rest on another green patch makes it the target.
        if newStage == .onGreen, let point = aimedHit?.position,
           let patch = spots.patches.firstIndex(where: { $0.rectangles.contains { $0.contains(point) } }),
           patch != target.patchIndex, let index = targets.firstIndex(where: { $0.patchIndex == patch }) {
            setTarget(index, reason: "aimRested")
        }
        updateWay(person: person, now: now)
        updateArrow(camera: camera, person: person)
        updateGhost(aimedHit: aimedHit, person: person)
    }

    /// The way again once the person strays 0.5 m from it, at most once a second.
    private func updateWay(person: SIMD3<Float>, now: TimeInterval) {
        guard let guide else { return }
        if let way {
            let progress = way.progress(of: person)
            progressMeters = progress.meters
            guard progress.offMeters > CO2GuideConstants.pathRemakeOffMeters else { return }
        }
        guard now - wayTriedAt >= CO2GuideConstants.pathRemakeSeconds else { return }
        wayTriedAt = now
        let made = guide.way(from: person)
        let hadOne = way != nil
        way = made
        wayRevision += 1
        progressMeters = made.map { $0.progress(of: person).meters } ?? 0
        if let made {
            AppLog.record("sensor", "co2 guide path made length=\(String(format: "%.2f", made.lengthMeters)) corners=\(max(made.points.count - 2, 0)) fromADoor=\(made.startsAtADoor)")
        } else if hadOne || wayRevision <= 2 {
            AppLog.record("sensor", "co2 guide path none: the arrow and the pin lead in a straight line")
        }
    }

    private func updateArrow(camera: ViewCamera, person: SIMD3<Float>) {
        guard let target else { return }
        let aimAt = guide?.arrowTarget(from: person, way: way) ?? target.position
        let pointer = EdgePointer.pointer(camera: camera, target: aimAt, bottomInset: CO2GuideConstants.panelClearancePoints).map { pointer in
            EdgePointer.Pointer(position: pointer.position.rounded(.toNearestOrEven),
                                angle: (pointer.angle / 0.05).rounded() * 0.05, side: pointer.side)
        }
        if pointer != arrow { arrow = pointer }
        if let side = pointer?.side, side != spokenSide { announce(side) }
        if pointer == nil { spokenSide = nil }
    }

    /// VoiceOver says the side when it changes, paced as the aim line is.
    private func announce(_ side: EdgePointer.Side) {
        spokenSide = side
        guard UIAccessibility.isVoiceOverRunning else { return }
        let line = CO2GuideText.direction(side)
        let now = ProcessInfo.processInfo.systemUptime
        guard let wait = sidePacing.wait(before: line, at: now), wait == 0 else { return }
        sidePacing.spoke(line, at: now)
        UIAccessibility.post(notification: .announcement, argument: line)
    }

    private func updateGhost(aimedHit: RaycastHit?, person: SIMD3<Float>) {
        guard let target else { ghost = nil; return }
        switch stage {
        case .far:
            ghost = nil
        case .close:
            ghost = Ghost(position: spotOnTheLiveTop(target), facing: Self.facing(from: target.position, to: person), look: .green)
        case .onGreen, .offGreen:
            // The ghost follows the aim, snapped flat onto the live surface; green only when all of it is on green.
            if let hit = aimedHit, let normal = hit.normal, normal.y > 0.9 {
                let fits = SensorGhost.fits(at: hit.position, alongX: target.alongX, in: spots)
                    || (target.isMarkedSpot && spots.fallback?.contains(hit.position) == true)
                ghost = Ghost(position: hit.position, facing: Self.facing(from: hit.position, to: person), look: fits ? .green : .grey)
            } else {
                ghost = Ghost(position: spotOnTheLiveTop(target), facing: Self.facing(from: target.position, to: person), look: .green)
            }
        }
    }

    private func spotOnTheLiveTop(_ target: MonitorPlacementTarget) -> SIMD3<Float> {
        var position = target.position
        if let liveTopY { position.y = liveTopY }
        return position
    }

    /// The ghost stands on the real table, not on the scan's box: the live surface under the spot, from the
    /// session's raycast straight down (`Raycasting.raycast(origin:direction:)`), at most once a second up close.
    func wantsLiveTop(now: TimeInterval) -> SIMD3<Float>? {
        guard stage != .far, let target, now - liveTopReadAt >= 1 else { return nil }
        liveTopReadAt = now
        return target.position + SIMD3(0, 0.3, 0)
    }

    func liveTop(_ hit: RaycastHit?) {
        guard let target, let hit, let normal = hit.normal, normal.y > 0.9,
              abs(hit.position.y - target.position.y) <= MonitorPlacementSpots.heightToleranceMeters else { return }
        if liveTopY.map({ abs($0 - hit.position.y) > 0.005 }) ?? true {
            AppLog.record("sensor", "co2 guide live top dy=\(String(format: "%.3f", hit.position.y - target.position.y))")
        }
        liveTopY = hit.position.y
    }

    // MARK: - Placed

    /// Place Here: the ghost turns solid white with a check mark for half a second.
    func placed(at position: SIMD3<Float>) {
        guard !isPlaced else { return }
        isPlaced = true
        arrow = nil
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
    static func facts(_ target: MonitorPlacementTarget) -> String {
        "on=\(target.isOnTheFloor ? "floor" : (target.isMarkedSpot ? "markedTop" : "patch")) room=\(String(format: "%.3f", target.roomMeters)) area=\(String(format: "%.2f", target.areaSquareMeters))"
    }
}
