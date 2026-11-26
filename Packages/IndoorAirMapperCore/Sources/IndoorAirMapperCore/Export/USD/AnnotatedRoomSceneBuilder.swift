import Foundation
import simd

/// Builds the 3D scene of one room with what was marked in it: the room from the scan, and the
/// samplers, vents, reference points, and measurements at their stored positions.
///
/// Everything is in the coordinate frame of the room scan, in meters, exactly as stored. Nothing
/// is moved to look better, except as the 3D review draws it: a sampler standing on what is under
/// it, and a vent laid onto its surface (below).
///
/// What is measured and what is only drawn:
/// - Positions of samplers, reference points, and measurement ends are as recorded; a vent's is
///   laid onto the surface it lies on (at most 15 cm away), as the 3D review draws it.
/// - Sizes of vents are as recorded. A vent without a recorded size is drawn with a stand-in size
///   and says so. A vent is drawn as the 3D review draws it (task b111, fix round 2): flat on the
///   wall, floor or ceiling it lies on, tilted as the scan measured it when it was saved with a
///   tilt (`plateTiltDegrees`), or at its recorded pose when it lies on no surface. `poseIs` says
///   which; the recorded pose is in annotations.json.
/// - Walls, floor, doors, windows, and furniture are the rectangles and boxes of the room scan.
/// - The shapes of samplers and furniture are illustrations. Samplers are drawn at true scale
///   from the part lists of the app, furniture as boxes of its size.
///
/// The room is drawn from the stored geometry and not taken from RoomPlan's own model file,
/// because a usdz cannot hold another usdz, and because a room whose model file is missing can
/// be drawn this way too.
enum AnnotatedRoomSceneBuilder {
    static let documentation = "Made by \(AppIdentity.name). "
        + "Positions are in meters, in the coordinate frame of the room scan: right-handed, +Y up. "
        + "The origin is where the iPad was when the scan of this room started. "
        + "Positions and vent sizes are measured; the shapes of samplers and furniture are illustrations, "
        + "and the poles under raised samplers are illustrations too: they are not recorded. "
        + "The red ball of a sampler is its recorded position. Its model is drawn with its air intake there, "
        + "or standing on the table or floor when it would otherwise be inside it. "
        + "A vent is drawn as the app's 3D review draws it: flat on the wall, floor or ceiling it lies on, or tilted as the scan measured it; its recorded pose is in annotations.json. "
        + "Doors and windows are drawn open or closed as recorded; which edge is the hinge and which way a door swings are guesses. "
        + "Walls, floor, doors, and windows are the flat rectangles of the room scan. "
        + "This file holds no airflow information."

    /// A scene without groups has nothing to draw: the room has no usable scan and nothing was
    /// placed in it.
    /// `openings` are the states of the doors and windows at this moment. Without them the
    /// states of the room scan and the answers given for the whole room are drawn.
    static func scene(room: RoomRecord, geometry: RoomGeometry?, annotations: RoomAnnotations, openings: RoomOpenings? = nil, appVersion: String, exportedAt: Date) -> USDScene {
        let openings = openings ?? RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: OpeningStateLog(roomID: room.id))
        var groups: [USDNode] = []
        func add(_ name: String, _ children: [USDNode]) {
            guard !children.isEmpty else { return }
            groups.append(USDNode(name: name, children: children))
        }
        add("Structure", structure(geometry, openings: openings))
        add("Furniture", furniture(geometry))
        add("Samplers", annotations.samplers.enumerated().map { sampler($1, number: $0 + 1, geometry: geometry) })
        add("Vents", annotations.hvac.enumerated().map { vent($1, number: $0 + 1, geometry: geometry) })
        add("ReferencePoints", annotations.referencePoints.enumerated().map { referencePoint($1, number: $0 + 1) })
        add("Measurements", annotations.measurements.enumerated().compactMap { measurement($1, number: $0 + 1) })

        return USDScene(
            rootName: "Room",
            displayName: room.name,
            documentation: documentation,
            layerData: [
                USDAttribute(name: "creator", value: AppIdentity.name),
                USDAttribute(name: "appVersion", value: appVersion),
                USDAttribute(name: "exportedAt", value: ISO8601DateFormatter().string(from: exportedAt)),
                USDAttribute(name: "roomID", value: room.id.uuidString),
                USDAttribute(name: "roomName", value: room.name),
                USDAttribute(name: "coordinateUnits", value: CoordinateUnits.meters),
                USDAttribute(name: "coordinateSystem", value: ExportVocabulary.coordinateSystem),
                USDAttribute(name: "roomSource", value: geometry.map { "room scan (\($0.source.rawValue))" } ?? "none, the room has no scan"),
                USDAttribute(name: "samplerAndFurnitureShapes", value: "illustrations"),
            ],
            children: groups
        )
    }

    // MARK: The room

    private static func structure(_ geometry: RoomGeometry?, openings: RoomOpenings) -> [USDNode] {
        guard let geometry else { return [] }
        var counts: [SurfaceKind: Int] = [:]
        return geometry.surfaces.compactMap { surface in
            let width = abs(surface.dimensions.x)
            let height = abs(surface.dimensions.y)
            guard width.isFinite, height.isFinite, width > Drawing.smallestSize, height > Drawing.smallestSize else { return nil }
            counts[surface.kind, default: 0] += 1
            let number = counts[surface.kind, default: 1]
            if let opening = opening(surface, number: number, openings: openings) { return opening }
            let look = look(of: surface.kind)
            let shape: USDShape = look.isPanel
                ? .box(size: SIMD3(width, height, Drawing.panelThickness), center: .zero)
                : .rectangle(width: width, height: height)
            let attributes = [
                USDAttribute(name: "kind", value: surface.kind.rawValue),
                USDAttribute(name: "widthMeters", value: USDAWriter.number(width)),
                USDAttribute(name: "heightMeters", value: USDAWriter.number(height)),
            ]
            return USDNode(
                name: "\(look.name)_\(number)",
                displayName: "\(look.name) \(number)",
                transform: surface.transform.simdMatrix,
                shape: shape,
                material: look.material,
                attributes: attributes
            )
        }
    }

    private static func look(of kind: SurfaceKind) -> (name: String, material: USDMaterial, isPanel: Bool) {
        switch kind {
        case .wall: return ("Wall", Materials.wall, false)
        case .floor: return ("Floor", Materials.floor, false)
        case .door: return ("Door", Materials.door, true)
        case .window: return ("Window", Materials.window, true)
        case .opening: return ("Opening", Materials.opening, true)
        }
    }

    private static func furniture(_ geometry: RoomGeometry?) -> [USDNode] {
        guard let geometry else { return [] }
        var number = 0
        return geometry.objects.compactMap { object in
            let size = simd_abs(object.dimensions.simd)
            guard SpatialMath.isFinite(size), size.min() > Drawing.smallestSize else { return nil }
            number += 1
            return USDNode(
                name: "Object_\(number)",
                displayName: object.category,
                transform: object.transform.simdMatrix,
                shape: .box(size: size, center: .zero),
                material: Materials.furniture,
                attributes: [USDAttribute(name: "category", value: object.category)]
            )
        }
    }

    // MARK: What was placed

    /// Fix round 2 (review finding 1): drawn exactly as Review in 3D draws it (`VentSurfaceSnap`): flat on the
    /// surface it lies on, or tilted as the scan measured it, or at its recorded pose when it lies on no surface.
    /// `poseIs` says which; the recorded pose is in annotations.json. Task 103: on screen Review in 3D also lifts the
    /// plate clear of its 2 cm surface slab and slides it out of a wall it runs into (`VentPlateDrawing`), only so it
    /// shows; the export keeps the pose on the surface, the plate on its room side as before.
    private static func vent(_ vent: HVACAnnotation, number: Int, geometry: RoomGeometry?) -> USDNode {
        let pose = VentSurfaceSnap.pose(for: vent, geometry: geometry)
        let poseIs: String = {
            guard let pose else { return "recorded" }
            return pose.tiltDegrees == nil ? "flat on its \(pose.surface.rawValue)" : "tilted on its \(pose.surface.rawValue) as the scan measured it"
        }()
        let recordedWidth = vent.widthMeters.map { Float($0) }.flatMap(usableSize)
        let recordedHeight = vent.heightMeters.map { Float($0) }.flatMap(usableSize)
        let sizeIsRecorded = recordedWidth != nil && recordedHeight != nil
        let width = recordedWidth ?? Drawing.standInVentSide
        let height = recordedHeight ?? Drawing.standInVentSide
        let title = ventTitle(vent.type)
        return USDNode(
            name: "Vent_\(number)",
            displayName: "\(title) \(number)",
            transform: (pose?.transform ?? vent.transform).simdMatrix,
            attributes: [
                USDAttribute(name: "ventID", value: vent.id.uuidString),
                USDAttribute(name: "type", value: vent.type.rawValue),
                USDAttribute(name: "detectionMethod", value: vent.detectionMethod.rawValue),
                USDAttribute(name: "sizeIs", value: sizeIsRecorded ? "recorded" : "stand-in, no size was recorded"),
                USDAttribute(name: "poseIs", value: poseIs),
            ] + (pose?.tiltDegrees.map { [USDAttribute(name: "plateTiltDegrees", value: String($0))] } ?? []),
            children: [
                USDNode(
                    name: "Face",
                    displayName: title,
                    // The vent lies in its local XY plane and faces the room along local Z. The
                    // plate is drawn on the room side of that plane, so it is not inside the wall.
                    shape: .box(size: SIMD3(width, height, Drawing.ventThickness), center: SIMD3(0, 0, Drawing.ventThickness / 2)),
                    material: Materials.vent(vent.type)
                ),
            ]
        )
    }

    private static func ventTitle(_ type: HVACType) -> String {
        switch type {
        case .supply: return "Supply vent"
        case .returnAir: return "Return vent"
        case .exhaust: return "Exhaust vent"
        case .unknown: return "Vent"
        }
    }

    private static func referencePoint(_ point: ReferencePointAnnotation, number: Int) -> USDNode {
        USDNode(
            name: "ReferencePoint_\(number)",
            displayName: point.label,
            transform: translation(point.transform.position),
            shape: .sphere(radius: Drawing.referencePointRadius),
            material: Materials.referencePoint,
            attributes: [USDAttribute(name: "label", value: point.label)]
        )
    }

    /// A thin rod between the two ends with a small ball on each. Nil when the two ends are in
    /// the same place, because a rod without length has no direction.
    private static func measurement(_ measurement: MeasurementAnnotation, number: Int) -> USDNode? {
        let a = measurement.pointA.simd
        let b = measurement.pointB.simd
        guard SpatialMath.isFinite(a), SpatialMath.isFinite(b) else { return nil }
        let length = simd_distance(a, b)
        guard length > Drawing.smallestSize else { return nil }
        var attributes = [USDAttribute(name: "distanceMeters", value: USDAWriter.number(length))]
        if let label = measurement.label {
            attributes.append(USDAttribute(name: "label", value: label))
        }
        let end = USDShape.sphere(radius: Drawing.measurementEndRadius)
        return USDNode(
            name: "Measurement_\(number)",
            displayName: measurement.label ?? "Measurement \(number)",
            attributes: attributes,
            children: [
                USDNode(name: "Line", transform: pose(alongYFrom: a, to: b), shape: .cylinder(radius: Drawing.measurementRadius, height: length), material: Materials.measurement),
                USDNode(name: "EndA", transform: translation(a), shape: end, material: Materials.measurement),
                USDNode(name: "EndB", transform: translation(b), shape: end, material: Materials.measurement),
            ]
        )
    }

    // MARK: Poses

    private static func usableSize(_ value: Float) -> Float? {
        value.isFinite && value > Drawing.smallestSize ? value : nil
    }

    static func translation(_ position: SIMD3<Float>) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4<Float>(position, 1)
        return matrix
    }

    /// The pose that puts a shape drawn along local Y between `a` and `b`, centered.
    private static func pose(alongYFrom a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_float4x4 {
        let y = simd_normalize(b - a)
        // Any direction that is not along the rod will do for the side. The axis the rod leans
        // on least is the safest choice.
        let helper: SIMD3<Float> = abs(y.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 0, 1)
        let z = simd_normalize(simd_cross(helper, y))
        let x = simd_cross(y, z)
        return simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4((a + b) / 2, 1))
    }
}
