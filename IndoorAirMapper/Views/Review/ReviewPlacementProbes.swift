#if DEBUG
import SwiftUI
import simd
import IndoorAirMapperCore

/// Debug builds only, with `-reviewPlacementProbes`: invisible accessibility elements at the
/// projected screen points of known spots on the room model, so UI tests tap real model points
/// instead of guessed coordinates. A probe appears only when a tap there really hits the spot it
/// names (nothing in front of it). They do not take touches; a tap at their position goes through
/// the real gesture view.
struct ReviewPlacementProbeLayer: View {
    static let launchArgument = "-reviewPlacementProbes"
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    let model: RoomReviewModel

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach(probes(size: geometry.size), id: \.identifier) { probe in
                    Color.clear
                        .frame(width: 8, height: 8)
                        .position(probe.point)
                        .accessibilityElement()
                        .accessibilityLabel(probe.identifier)
                        .accessibilityIdentifier(probe.identifier)
                        .allowsHitTesting(false)
                }
                // Task 45: how each piece of furniture is drawn, by category, for UI tests.
                Color.clear
                    .frame(width: 4, height: 4)
                    .accessibilityElement()
                    .accessibilityLabel("furniture look")
                    .accessibilityValue(furnitureLookSummary)
                    .accessibilityIdentifier("review.debug.furnitureLook")
                    .allowsHitTesting(false)
                // Task 55: the stored transform of every sampler, so a UI test sees whether a
                // gesture saved a turn.
                Color.clear
                    .frame(width: 4, height: 4)
                    .accessibilityElement()
                    .accessibilityLabel("sampler transforms")
                    .accessibilityValue(samplerTransformSummary)
                    .accessibilityIdentifier("review.debug.samplerTransforms")
                    .allowsHitTesting(false)
                // Task b111: how each vent's plate is drawn, so a UI test sees a tilted one.
                Color.clear
                    .frame(width: 4, height: 4)
                    .accessibilityElement()
                    .accessibilityLabel("vent plates")
                    .accessibilityValue(ventPlateSummary)
                    .accessibilityIdentifier("review.debug.ventPlates")
                    .allowsHitTesting(false)
                VStack {
                    Spacer()
                    // Task 103: close views of the first window and the first floor vent, the same every run, for
                    // the before and after pictures and the screen tests.
                    HStack {
                        Button("Window") { lookAtWindow(fromOutside: false) }
                            .accessibilityIdentifier("review.debug.lookAtWindow")
                        Button("Window Outside") { lookAtWindow(fromOutside: true) }
                            .accessibilityIdentifier("review.debug.lookAtWindowOutside")
                        Button("Floor Vent") { lookAtFloorVent() }
                            .accessibilityIdentifier("review.debug.lookAtFloorVent")
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                    HStack {
                        Button("Look Up From Inside") { lookUpFromInside() }
                            .accessibilityIdentifier("review.debug.lookUpFromInside")
                        // Task 103: the room from outside its far walls and from inside its far corner, to judge
                        // what shows through the see-through walls.
                        Button("Outside Back") { lookAtRoom(fromInside: false) }
                            .accessibilityIdentifier("review.debug.lookFromOutsideBack")
                        Button("Far Corner") { lookAtRoom(fromInside: true) }
                            .accessibilityIdentifier("review.debug.lookFromFarCorner")
                        Button("Wall Vent Outside") { lookAtWallVentFromOutside() }
                            .accessibilityIdentifier("review.debug.lookAtWallVentOutside")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.bottom, 64)
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// "chair hidden 8, storage normal 1, table normal 1": category, drawing, count, sorted.
    private var furnitureLookSummary: String {
        let drawings = model.furnitureDrawings
        var counts: [String: Int] = [:]
        for object in model.geometry?.objects ?? [] {
            counts["\(object.category) \((drawings[object.id] ?? .normal).rawValue)", default: 0] += 1
        }
        return counts.keys.sorted().map { "\($0) \(counts[$0] ?? 0)" }.joined(separator: ", ")
    }

    /// "AE-104 1.000 0.000 ...": each sampler's id and its matrix, sorted by id.
    private var samplerTransformSummary: String {
        model.annotations.samplers
            .map { sampler in ([sampler.samplerID] + sampler.transform.matrix.map { String(format: "%.3f", $0) }).joined(separator: " ") }
            .sorted()
            .joined(separator: "; ")
    }

    /// "Return 1 tilt=30; Supply 1 flat; ...": each vent's name and how its plate is drawn, sorted by name.
    private var ventPlateSummary: String {
        let hvac = model.annotations.hvac
        return hvac.map { vent in
            let tilt = VentSurfaceSnap.pose(for: vent, geometry: model.geometry)?.tiltDegrees
            return "\(ReviewInspectorFormatter.ventName(vent.id, in: hvac)) \(tilt.map { "tilt=\($0)" } ?? "flat")"
        }
        .sorted()
        .joined(separator: "; ")
    }

    private struct Probe {
        var identifier: String
        var point: CGPoint
    }

    private func probes(size: CGSize) -> [Probe] {
        guard model.isLoaded, let geometry = model.geometry, size.width > 0, size.height > 0 else { return [] }
        var result: [Probe] = []
        for (category, identifier) in [("table", "review.probe.tableTop"), ("storage", "review.probe.storageTop")] {
            guard let object = geometry.objects.first(where: { $0.category == category }) else { continue }
            let top = object.transform.simdMatrix * SIMD4<Float>(0, object.dimensions.y / 2, 0, 1)
            if let probe = probe(identifier, at: SIMD3<Float>(top.x, top.y, top.z), size: size, geometry: geometry, expects: { if case .object(category, _, .top) = $0 { return true } else { return false } }) {
                result.append(probe)
            }
        }
        let floorPoint = SIMD3<Float>(-2.5, geometry.floorY ?? 0, -1.5)
        if let probe = probe("review.probe.floor", at: floorPoint, size: size, geometry: geometry, expects: { if case .surface(.floor, _) = $0 { return true } else { return false } }) {
            result.append(probe)
        }
        // One element per saved sampler that has a stand drawn under it, at the pole's middle.
        for (samplerID, pole) in model.savedStandPoles {
            if let normalized = model.project((pole.top + pole.bottom) / 2) {
                result.append(Probe(identifier: "review.stand.\(samplerID)", point: screenPoint(normalized, size: size)))
            }
        }
        if let ceilingY = geometry.ceilingY {
            let target = model.camera.target
            if let probe = probe("review.probe.ceiling", at: SIMD3<Float>(target.x, ceilingY, target.z), size: size, geometry: geometry, expects: { $0 == .ceiling }) {
                result.append(probe)
            }
        }
        // Task 45: the ghost, where a finger grabs it, and a second spot of the floor to drag it to.
        if let ghost = model.placementSession?.placement, let normalized = model.project(ghost.position) {
            result.append(Probe(identifier: "review.probe.ghost", point: screenPoint(normalized, size: size)))
            if let base = model.project(ghost.hit.position) {
                result.append(Probe(identifier: "review.probe.ghostBase", point: screenPoint(base, size: size)))
            }
        }
        // Toward the far corner, as the other floor probe: the framed 3D camera looks over the
        // walls near it only at points on that side.
        let otherFloor = SIMD3<Float>(-1, geometry.floorY ?? 0, -2)
        if let probe = probe("review.probe.floorOther", at: otherFloor, size: size, geometry: geometry, expects: { if case .surface(.floor, _) = $0 { return true } else { return false } }) {
            result.append(probe)
        }
        // Task 45: an empty spot of the ceiling, reached by a tap with "Ceiling" chosen, from any view.
        if let ceilingY = geometry.ceilingY {
            let spot = SIMD3<Float>(1, ceilingY, -1)
            if let normalized = model.project(spot), abs(normalized.x) < 0.95, abs(normalized.y) < 0.95 {
                let ray = model.ray(throughNormalized: normalized)
                if case .hit(let hit) = PlacementTargeting.target(origin: ray.origin, direction: ray.direction, surface: .ceiling, geometry: geometry, isPlanView: model.viewMode == .top),
                   simd_distance(hit.position, spot) < 0.05 {
                    result.append(Probe(identifier: "review.probe.ceilingPlan", point: screenPoint(normalized, size: size)))
                }
            }
        }
        if let miss = missPoint(geometry: geometry) {
            result.append(Probe(identifier: "review.probe.miss", point: screenPoint(miss, size: size)))
        }
        return result
    }

    private func probe(_ identifier: String, at world: SIMD3<Float>, size: CGSize, geometry: RoomGeometry, expects: (RoomModelHitTarget) -> Bool) -> Probe? {
        guard let normalized = model.project(world), abs(normalized.x) < 0.95, abs(normalized.y) < 0.95 else { return nil }
        let ray = model.ray(throughNormalized: normalized)
        guard let hit = RoomModelRaycaster.raycast(origin: ray.origin, direction: ray.direction, in: geometry),
              expects(hit.target), simd_distance(hit.position, world) < 0.05 else { return nil }
        return Probe(identifier: identifier, point: screenPoint(normalized, size: size))
    }

    /// The first point on a coarse grid, from the top left, whose ray hits nothing.
    private func missPoint(geometry: RoomGeometry) -> SIMD2<Float>? {
        let steps: [Float] = stride(from: -0.85, through: 0.85, by: 0.17).map { $0 }
        for y in steps.reversed() {
            for x in steps {
                let point = SIMD2<Float>(x, y)
                let ray = model.ray(throughNormalized: point)
                if RoomModelRaycaster.raycast(origin: ray.origin, direction: ray.direction, in: geometry) == nil { return point }
            }
        }
        return nil
    }

    private func screenPoint(_ normalized: SIMD2<Float>, size: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(normalized.x + 1) / 2 * size.width, y: CGFloat(1 - normalized.y) / 2 * size.height)
    }

    /// Inside the room, just below the ceiling, looking slightly up: where a person reaches the
    /// ceiling with orbit and zoom. The target is 0.15 m under the ceiling (was 0.6 m), so the
    /// ceiling probe above it lies low enough on screen to stay clear of the placement banner,
    /// which grew with the surface choice (task 45); the ceiling spot itself is the same.
    private func lookUpFromInside() {
        guard let geometry = model.geometry, let low = geometry.boundsMin, let high = geometry.boundsMax, let ceilingY = geometry.ceilingY else { return }
        let center = (low + high) / 2
        model.debugSetCamera(OrbitCamera(target: SIMD3<Float>(center.x, ceilingY - 0.15, center.z), distance: 2, azimuthRadians: .pi / 4, elevationRadians: -5 * .pi / 180))
    }

    /// Task 103: the room from the side opposite the camera now (tap Reset first): from outside past its far walls, or
    /// from inside its far corner (closer than the corner, so the camera stays in the room), a little above eye height.
    private func lookAtRoom(fromInside: Bool) {
        guard let low = model.geometry?.boundsMin, let high = model.geometry?.boundsMax else { return }
        let middle = (low + high) / 2
        let halfDiagonal = simd_length(SIMD2<Float>(high.x - low.x, high.z - low.z)) / 2
        let azimuth = model.camera.azimuthRadians + .pi
        let towardCamera = SIMD3<Float>(sin(azimuth), 0, cos(azimuth))
        let eyeHeight = low.y + 1.2
        if fromInside {
            // Aimed past the middle toward the opposite corner, so the camera stands just inside its own corner.
            let target = SIMD3<Float>(middle.x, eyeHeight, middle.z) - towardCamera * (halfDiagonal * 0.5)
            model.debugSetCamera(OrbitCamera(target: target, distance: halfDiagonal * 1.27, azimuthRadians: azimuth, elevationRadians: 12 * .pi / 180))
        } else {
            model.debugSetCamera(OrbitCamera(target: SIMD3<Float>(middle.x, eyeHeight, middle.z), distance: halfDiagonal * 4, azimuthRadians: azimuth, elevationRadians: 25 * .pi / 180))
        }
    }

    /// Task 103: the first vent on a wall, from outside that wall, 30 degrees off square: its plate is seen through
    /// the wall it is on.
    private func lookAtWallVentFromOutside() {
        guard let geometry = model.geometry, let vent = model.annotations.hvac.first(where: { abs($0.surfaceNormal?.y ?? 1) < 0.3 }) else { return }
        let position = vent.transform.position
        let azimuth = azimuthIntoRoom(from: position, geometry: geometry) + .pi + 30 * .pi / 180
        model.debugSetCamera(OrbitCamera(target: position, distance: 4.5, azimuthRadians: azimuth, elevationRadians: 10 * .pi / 180))
    }

    /// Task 103: the first window from 40 degrees off square, from the room's side or from outside.
    private func lookAtWindow(fromOutside: Bool) {
        guard let geometry = model.geometry, let window = geometry.surfaces.first(where: { $0.kind == .window }) else { return }
        let azimuth = azimuthIntoRoom(from: window.transform.position, geometry: geometry) + (fromOutside ? .pi : 0) + 40 * .pi / 180
        model.debugSetCamera(OrbitCamera(target: window.transform.position, distance: 4.2, azimuthRadians: azimuth, elevationRadians: 12 * .pi / 180))
    }

    /// Task 103: the first vent that faces up out of the floor, from the room's side and above.
    private func lookAtFloorVent() {
        guard let geometry = model.geometry, let vent = model.annotations.hvac.first(where: { ($0.surfaceNormal?.y ?? 0) > 0.7 }) else { return }
        let position = vent.transform.position
        let azimuth = azimuthIntoRoom(from: position, geometry: geometry) + 30 * .pi / 180
        model.debugSetCamera(OrbitCamera(target: position, distance: 1.8, azimuthRadians: azimuth, elevationRadians: 40 * .pi / 180))
    }

    /// The orbit angle that puts the camera on the room's side of `point`: toward the middle of the room.
    private func azimuthIntoRoom(from point: SIMD3<Float>, geometry: RoomGeometry) -> Float {
        guard let low = geometry.boundsMin, let high = geometry.boundsMax else { return 0 }
        let middle = (low + high) / 2
        return atan2(middle.x - point.x, middle.z - point.z)
    }
}
#endif
