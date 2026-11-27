import IndoorAirMapperCore
import RealityKit
import SwiftUI
import simd

#if DEBUG
/// Task 116, UI tests only (`-co2GuideHarness -co2GuideScene <view>`): the guide's room pieces drawn by the real
/// renderer's parts (the chevron strip, its faint copy, the green from `SensorZoneRenderer`, the sensor from
/// `CO2GuideRenderer.makeSensor`) in a made-up room seen through a virtual camera, since the simulator has no camera.
/// The room: 6 by 5 m, a dining table in its middle between the person and a desk at the far wall, the green on the
/// desk except its end by a door. The big arrow over it comes from the package (`CO2GuideTurnCue`) for the same camera.
///
/// Views: `facing` (the person looks along the route), `awayFromArrows` (turned away from it, far from the spot),
/// `awayFromSpot` (close to the desk, turned away from it), `sensorGreen`, `sensorGrey` (off the green),
/// `sensorClearer` (Reduce Transparency), `placed`. Task 119: `walkFar`, `walk1m`, `walkHalf`, `walkAtTable` (the person
/// walking to the desk, 1 m and 0.5 m from its edge, and at the route's end), with `-co2GuideSeconds <s>` for a moment
/// of the chevrons' motion (0.4 s when left out).
enum CO2GuideHarnessScene {
    static let argument = "-co2GuideScene"
    static let verticalFOVDegrees: Float = 60

    struct Room {
        let geometry: RoomGeometry
        let zones: MonitorPlacementZones
        let target: MonitorPlacementTarget
        let way: SensorSpotWay?
        let person: SIMD3<Float>
        /// Review S7: how far along the way the faint strip goes, the person's own space.
        let ownSpaceMeters: Float
        /// Task 119: the floor plan, and the points the strip is drawn along (the way, then on to the desk's edge).
        let guide: SensorSpotGuide?
        let stripPoints: [SIMD3<Float>]
    }

    static let room: Room? = {
        guard let geometry = try? geometry() else { return nil }
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        guard let target = MonitorPlacementTarget.targets(of: zones.spots).first else { return nil }
        let person = SIMD3<Float>(0.8, 1.3, 2.4)
        let guide = SensorSpotGuide(geometry: geometry, target: target.position, targetObjectID: target.objectID)
        let way = guide?.way(from: person)
        let ownSpace = way.flatMap { way in guide?.ownSpaceMeters(along: way.points, from: person) } ?? 0
        let stripPoints = way.map { way in guide?.stripPoints(for: way) ?? way.points } ?? []
        return Room(geometry: geometry, zones: zones, target: target, way: way, person: person, ownSpaceMeters: ownSpace,
                    guide: guide, stripPoints: stripPoints)
    }()

    private static func geometry() throws -> RoomGeometry {
        func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform { try SpatialTransform(translation: SIMD3(x, y, z)) }
        func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) throws -> RoomSurface {
            let middle = (a + b) / 2
            let along = b - a
            return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                               dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
        }
        var floorMatrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        floorMatrix.columns.3 = SIMD4(3, 0, 2.5, 1)
        let floor = RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floorMatrix), dimensions: CodableVector3(x: 6, y: 5, z: 0))
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 5), SIMD2(0, 5)]
        let walls = try corners.indices.map { try wall(corners[$0], corners[($0 + 1) % 4]) }
        // A door in the far wall beside the desk, so the desk's end by it isn't green (a sensor there is grey).
        let door = RoomSurface(kind: .door, transform: try transform(6, 1.0, 4.0).rotatedAboutWorldY(radians: -.pi / 2),
                               dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0))
        let table = RoomObject(category: "table", transform: try transform(3, 0.375, 2.5), dimensions: CodableVector3(x: 1.8, y: 0.75, z: 1.0))
        let desk = RoomObject(category: "table", transform: try transform(5.65, 0.375, 2.5), dimensions: CodableVector3(x: 0.6, y: 0.75, z: 1.2))
        return RoomGeometry(source: .fixture, surfaces: walls + [floor, door], objects: [table, desk], capturedAt: Date(timeIntervalSince1970: 0))
    }

    /// Task 119: the desk's edge seen from above, the spot's table (an upright box in the made-up room).
    static func distanceToTheDesk(_ point: SIMD3<Float>, room: Room) -> Float {
        guard let desk = room.geometry.objects.first(where: { $0.id == room.target.objectID }) else { return .infinity }
        let half = simd_abs(desk.dimensions.simd) / 2
        let offset = simd_abs(SIMD2(point.x - desk.transform.position.x, point.z - desk.transform.position.z)) - SIMD2(half.x, half.z)
        return simd_length(simd_max(offset, .zero))
    }

    /// Task 119: how far along the drawn way the person (the iPad held a little ahead of the body) stands in a walking
    /// view: the start, the first place 1 m or 0.5 m from the desk's edge, or at the desk (0.22 m from its edge, the
    /// iPad over the floor just before it).
    static func walkProgress(_ view: String, room: Room) -> Float? {
        let trail = GuideChevronTrail(points: room.stripPoints, floorY: 0)
        guard trail.totalMeters > 0 else { return nil }
        let target: Float
        switch view {
        case "walkFar": return 0
        case "walk1m": target = 1.0
        case "walkHalf": target = 0.5
        case "walkAtTable": target = 0.22
        default: return nil
        }
        var along: Float = 0
        while along < trail.totalMeters {
            if let place = trail.place(at: along), distanceToTheDesk(place.point, room: room) <= target { return along }
            along += 0.02
        }
        return trail.totalMeters
    }

    /// Task 119: the person (the iPad, at chest height) at a walking view's place.
    static func walkPerson(_ view: String, room: Room) -> SIMD3<Float>? {
        guard let progress = walkProgress(view, room: room), progress > 0 else { return walkProgress(view, room: room).map { _ in room.person } }
        let trail = GuideChevronTrail(points: room.stripPoints, floorY: 0)
        guard let place = trail.place(at: progress) else { return nil }
        return SIMD3(place.point.x, 1.3, place.point.z)
    }

    /// Task 119: what the strip draws for the person in a view (`GuideStrip`), as the camera screen works it out.
    static func strip(_ view: String, room: Room) -> GuideStrip {
        let person = walkPerson(view, room: room) ?? room.person
        let trail = GuideChevronTrail(points: room.stripPoints, floorY: 0)
        let progress = SensorSpotWay(points: trail.points, chevrons: []).progress(of: person).meters
        let ownSpace = room.guide?.ownSpaceMeters(along: room.stripPoints, from: person) ?? trail.totalMeters
        let distance = simd_distance(SIMD2(person.x, person.z), SIMD2(room.target.position.x, room.target.position.z))
        return GuideStrip.state(routeMeters: room.stripPoints.isEmpty ? nil : trail.totalMeters, progressMeters: progress,
                                ownSpaceEndMeters: ownSpace, stage: distance < CO2GuideConstants.closeEnterMeters ? .close : .far,
                                hasSpot: true, isPlaced: false)
    }

    /// Where the camera stands and looks for each view, and whether the guide is in its close phase there.
    static func pose(_ view: String, room: Room) -> (eye: SIMD3<Float>, look: SIMD3<Float>, isClose: Bool) {
        let spot = room.target.position
        if view.hasPrefix("walk"), let person = walkPerson(view, room: room) {
            // Looking down along the arrows toward the desk, as a person walking there holds the iPad.
            let trail = GuideChevronTrail(points: room.stripPoints, floorY: 0)
            let progress = walkProgress(view, room: room) ?? 0
            let ahead = trail.place(at: min(progress + 1.1, trail.totalMeters))?.point ?? spot
            let look = view == "walkAtTable" ? SIMD3(spot.x, 0.35, spot.z) : SIMD3(ahead.x, 0, ahead.z)
            let distance = simd_distance(SIMD2(person.x, person.z), SIMD2(spot.x, spot.z))
            return (person, look, distance < CO2GuideConstants.closeEnterMeters)
        }
        switch view {
        case "awayFromArrows": return (room.person, SIMD3(-2, 0.7, 2.6), false)
        case "awayFromSpot": return (SIMD3(4.6, 1.3, 2.5), SIMD3(2.6, 0.7, 4.2), true)
        case "sensorGrey":
            // Looking at the sensor just past the green's edge.
            let grey = SIMD3<Float>(spot.x, spot.y + 0.03, Self.greyZ)
            return (SIMD3(grey.x - 0.75, 1.25, grey.z - 0.2), grey, true)
        case "sensorGreen", "sensorClearer", "placed":
            return (SIMD3(spot.x - 0.75, 1.25, spot.z - 0.35), SIMD3(spot.x, spot.y + 0.03, spot.z), true)
        default:
            let ahead = room.way?.lookAhead(from: room.person, meters: 2.2) ?? spot
            return (room.person, SIMD3(ahead.x, 0, ahead.z), false)
        }
    }

    static func camera(_ view: String, room: Room, size: CGSize) -> ViewCamera {
        let pose = pose(view, room: room)
        return ViewCamera.looking(from: pose.eye, at: pose.look, verticalFOVRadians: verticalFOVDegrees * .pi / 180,
                                  viewportSize: SIMD2(Float(size.width), Float(size.height)))
    }

    static var stripStart: Float { GuideRibbon.startAheadMeters }
    /// Task 119: the moment of the chevrons' motion shown (`-co2GuideSeconds`).
    static var seconds: Double { CO2GuideHarness.value(after: "-co2GuideSeconds").flatMap(Double.init) ?? 0.4 }
    /// The grey sensor: on the desk's end by the door, which is not green.
    static let greyZ: Float = 2.9

    static func cue(_ view: String, room: Room, size: CGSize) -> CO2GuideTurnCue.Cue? {
        guard !view.hasPrefix("sensor"), view != "placed" else { return nil }
        let camera = camera(view, room: room, size: size)
        let state = strip(view, room: room)
        let line = state.hiddenBecause == nil
            ? GuideRibbon.drawing(along: room.stripPoints, fromMeters: state.startMeters, toMeters: state.endMeters, floorY: 0)?.middleLine ?? [] : []
        // Task 119: to the arrows while enough of them are drawn, as the camera screen decides it.
        return CO2GuideTurnCue.cue(camera: camera, strip: line, spot: room.target.position,
                                   isClose: view == "awayFromSpot" || CO2GuideTurnCue.leadsToTheSpot(stripMeters: state.drawnMeters))
    }
}

/// The made-up room through a virtual camera.
struct CO2GuideHarnessSceneView: View {
    let view: String
    let room: CO2GuideHarnessScene.Room

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let pose = CO2GuideHarnessScene.pose(view, room: room)
            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = CO2GuideHarnessScene.verticalFOVDegrees
            camera.look(at: pose.look, from: pose.eye, relativeTo: nil)
            content.add(camera)
            content.add(Self.build(view, room: room))
        }
        .background(Color(white: 0.42))
        .accessibilityIdentifier("co2GuideHarness.scene")
    }

    @MainActor
    private static func build(_ view: String, room: CO2GuideHarnessScene.Room) -> Entity {
        let world = Entity()
        let floor = ModelEntity(mesh: .generatePlane(width: 6, depth: 5), materials: [RenderStyle.unlit(UIColor(white: 0.52, alpha: 1))])
        floor.position = SIMD3(3, 0, 2.5)
        world.addChild(floor)
        for object in room.geometry.objects {
            let size = simd_abs(object.dimensions.simd)
            let shades: [CGFloat] = [0.85, 1.0, 0.7, 0.5, 0.75, 0.8]
            let box = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: 0, splitFaces: true),
                                  materials: shades.map { RenderStyle.unlit(UIColor(red: 0.55 * $0, green: 0.42 * $0, blue: 0.30 * $0, alpha: 1)) })
            box.position = object.transform.position
            world.addChild(box)
        }
        // The green, as the camera screen draws it.
        world.addChild(SensorZoneRenderer.root(for: room.zones))
        // The whole chevrons and their faint copy (task 119), as the camera screen draws them, not for the sensor views.
        if !view.hasPrefix("sensor"), view != "placed", !room.stripPoints.isEmpty {
            let state = CO2GuideHarnessScene.strip(view, room: room)
            let trail = GuideChevronTrail(points: room.stripPoints, floorY: 0)
            let seconds = CO2GuideHarnessScene.seconds
            let main = Entity()
            main.name = CO2GuideRenderer.chevronsName
            let faint = Entity()
            faint.name = CO2GuideRenderer.hiddenChevronsName
            let step = Entity()
            step.name = CO2GuideRenderer.stepChevronsName
            if state.hiddenBecause == nil {
                // Review S2: the last step past where to stand over real things, as the camera screen draws it.
                let stepFrom = room.way.flatMap { way in way.points.last.map { SensorSpotWay(points: trail.points, chevrons: []).progress(of: $0).meters } }
                    .flatMap { room.stripPoints.count > (room.way?.points.count ?? 0) ? $0 : nil } ?? .infinity
                let all = trail.chevrons(fromMeters: state.startMeters, toMeters: state.endMeters, atSeconds: seconds)
                CO2GuideRenderer.place(all.filter { $0.fromMeters < stepFrom }, in: main, opacity: state.opacity, overRealThings: false, order: .chevrons)
                CO2GuideRenderer.place(all.filter { $0.fromMeters >= stepFrom }, in: step, opacity: state.opacity, overRealThings: true, order: .stepChevrons)
                CO2GuideRenderer.place(trail.chevrons(fromMeters: state.startMeters, toMeters: state.faintEndMeters, atSeconds: seconds)
                                        .filter { $0.fromMeters < stepFrom },
                                       in: faint, opacity: state.faintOpacity, overRealThings: true, order: .faint)
                // Audit S1: where to stand, at the route's end.
                if let end = room.way?.points.last, room.stripPoints.count > (room.way?.points.count ?? 0) {
                    let mark = CO2GuideRenderer.makeStandMark()
                    mark.position = SIMD3(end.x, GuideRibbon.liftMeters - 0.002, end.z)
                    mark.components.set(OpacityComponent(opacity: GuideStandMark.opacity))
                    world.addChild(mark)
                }
            }
            world.addChild(main)
            world.addChild(step)
            world.addChild(faint)
        }
        // The sensor at the spot, or off the green by the desk's edge, its screen toward the person.
        // Task 119: at the desk the sensor at the spot takes over from the arrows.
        if view.hasPrefix("sensor") || view == "placed" || view == "walkAtTable" {
            let look: CO2GuideModel.Ghost.Look = view == "sensorGrey" ? .grey : (view == "placed" ? .placed : .green)
            let parts = CO2GuideRenderer.makeSensor(look: look, reduceTransparency: view == "sensorClearer")
            var position = room.target.position
            // On the desk's end by the door, off the green: grey.
            if view == "sensorGrey" { position.z = CO2GuideHarnessScene.greyZ }
            let eye = CO2GuideHarnessScene.pose(view, room: room).eye
            let facing = SensorGhost.squareFacing(toward: CO2GuideModel.facing(from: position, to: eye), alongX: room.target.alongX)
            // Audit M2: the camera screen's own rule: on the drawn green it stands on the green.
            parts.sensor.position = SensorGhost.standingPoint(position, spots: room.zones.spots)
            // The glow at its base at its brightest moment.
            parts.glow.components.set(OpacityComponent(opacity: SensorGhost.baseGlowOpacity(seconds: 0, reduceMotion: true,
                                                                                            reduceTransparency: view == "sensorClearer")))
            parts.sensor.orientation = simd_quatf(angle: atan2(facing.x, facing.z), axis: SIMD3(0, 1, 0))
            world.addChild(parts.sensor)
        }
        return world
    }
}
#endif
