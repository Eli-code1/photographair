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
/// `sensorClearer` (Reduce Transparency), `placed`.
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
    }

    static let room: Room? = {
        guard let geometry = try? geometry() else { return nil }
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        guard let target = MonitorPlacementTarget.targets(of: zones.spots).first else { return nil }
        let person = SIMD3<Float>(0.8, 1.3, 2.4)
        let guide = SensorSpotGuide(geometry: geometry, target: target.position, targetObjectID: target.objectID)
        let way = guide?.way(from: person)
        let ownSpace = way.flatMap { way in guide?.ownSpaceMeters(along: way.points, from: person) } ?? 0
        return Room(geometry: geometry, zones: zones, target: target, way: way, person: person, ownSpaceMeters: ownSpace)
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

    /// Where the camera stands and looks for each view, and whether the guide is in its close phase there.
    static func pose(_ view: String, room: Room) -> (eye: SIMD3<Float>, look: SIMD3<Float>, isClose: Bool) {
        let spot = room.target.position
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
    /// The grey sensor: on the desk's end by the door, which is not green.
    static let greyZ: Float = 2.9

    static func strip(_ room: Room) -> GuideRibbonDrawing? {
        room.way.flatMap { GuideRibbon.drawing(along: $0.points, fromMeters: stripStart, floorY: 0) }
    }

    static func cue(_ view: String, room: Room, size: CGSize) -> CO2GuideTurnCue.Cue? {
        guard !view.hasPrefix("sensor"), view != "placed" else { return nil }
        let camera = camera(view, room: room, size: size)
        return CO2GuideTurnCue.cue(camera: camera, strip: strip(room)?.middleLine ?? [], spot: room.target.position,
                                   isClose: pose(view, room: room).isClose)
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
        // The strip and its faint copy, far views only.
        if !view.hasPrefix("sensor"), view != "placed", let drawing = CO2GuideHarnessScene.strip(room),
           let mesh = CO2GuideRenderer.mesh(for: drawing), let texture = CO2GuideRenderer.chevronTexture {
            let strip = ModelEntity(mesh: mesh, materials: [CO2GuideRenderer.chevronMaterial(texture)])
            strip.components.set(OpacityComponent(opacity: 0.9))
            world.addChild(strip)
            if let way = room.way,
               let faint = GuideRibbon.drawing(along: way.points, fromMeters: CO2GuideHarnessScene.stripStart, toMeters: room.ownSpaceMeters, floorY: 0),
               let faintMesh = CO2GuideRenderer.mesh(for: faint) {
                let hidden = ModelEntity(mesh: faintMesh, materials: [CO2GuideRenderer.chevronMaterial(texture, overRealThings: true)])
                hidden.components.set(OpacityComponent(opacity: CO2GuideRenderer.hiddenStripOpacity))
                world.addChild(hidden)
            }
        }
        // The sensor at the spot, or off the green by the desk's edge, its screen toward the person.
        if view.hasPrefix("sensor") || view == "placed" {
            let look: CO2GuideModel.Ghost.Look = view == "sensorGrey" ? .grey : (view == "placed" ? .placed : .green)
            let parts = CO2GuideRenderer.makeSensor(look: look, reduceTransparency: view == "sensorClearer")
            var position = room.target.position
            // On the desk's end by the door, off the green: grey.
            if view == "sensorGrey" { position.z = CO2GuideHarnessScene.greyZ }
            let eye = CO2GuideHarnessScene.pose(view, room: room).eye
            let facing = SensorGhost.squareFacing(toward: CO2GuideModel.facing(from: position, to: eye), alongX: room.target.alongX)
            parts.sensor.position = position + SIMD3(0, MonitorPlacementSpots.drawingLiftMeters + 0.002, 0)
            parts.sensor.orientation = simd_quatf(angle: atan2(facing.x, facing.z), axis: SIMD3(0, 1, 0))
            world.addChild(parts.sensor)
        }
        return world
    }
}
#endif
