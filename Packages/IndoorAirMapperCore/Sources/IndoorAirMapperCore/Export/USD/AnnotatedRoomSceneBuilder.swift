import Foundation
import simd

/// Builds the 3D scene of one room with what was marked in it: the room from the scan, and the
/// samplers, vents, reference points, and measurements at their stored positions.
///
/// Everything is in the coordinate frame of the room scan, in meters, exactly as stored. Nothing
/// is moved to look better.
///
/// What is measured and what is only drawn:
/// - Positions of samplers, vents, reference points, and measurement ends are as recorded.
/// - Sizes and orientations of vents are as recorded. A vent without a recorded size is drawn
///   with a stand-in size and says so.
/// - Walls, floor, doors, windows, and furniture are the rectangles and boxes of the room scan.
/// - The body of a sampler is an illustration: a box of the size of the device, not its shape.
///
/// The room is drawn from the stored geometry and not taken from RoomPlan's own model file,
/// because a usdz cannot hold another usdz, and because a room whose model file is missing can
/// be drawn this way too.
enum AnnotatedRoomSceneBuilder {
    /// Sizes that are choices for the drawing, not measurements. All in meters.
    enum Drawing {
        /// Doors, windows, and openings lie in the plane of their wall. Drawn this thick, they
        /// stand out on both sides of it instead of flickering in it.
        static let panelThickness: Float = 0.04
        static let ventThickness: Float = 0.02
        /// A vent whose size was never recorded.
        static let standInVentSide: Float = 0.30
        static let samplerPositionRadius: Float = 0.025
        static let samplerPoleRadius: Float = 0.01
        /// A sampler whose body ends less than this above what is under it stands on it.
        static let smallestSamplerPoleMeters: Float = 0.05
        static let referencePointRadius: Float = 0.03
        static let measurementRadius: Float = 0.005
        static let measurementEndRadius: Float = 0.012
        static let wallOpacity: Float = 0.35
        static let windowOpacity: Float = 0.45
        static let openingOpacity: Float = 0.15
        static let furnitureOpacity: Float = 0.9
        /// Below this a size or a distance is treated as none.
        static let smallestSize: Float = 1e-4
    }

    /// The body of a sampler as a box, from the outer size of the device.
    enum SamplerBody {
        static let apollo = SIMD3<Float>(0.1105, 0.119, 0.0635)
        static let aerosolSense = SIMD3<Float>(0.356, 0.368, 0.330)
        static let other = SIMD3<Float>(0.12, 0.12, 0.12)

        /// By the name of the type, whatever its case. Any type that is not known gets the
        /// stand-in size.
        static func size(forType type: String?) -> SIMD3<Float> {
            let name = (type ?? "").lowercased()
            if name.contains("apollo") { return apollo }
            if name.contains("aerosolsense") || name.contains("aerosol sense") { return aerosolSense }
            return other
        }

        /// The recorded position is where the sampler takes in air, which is at the top of the
        /// device. So the box hangs below the position, with its top face centered on it.
        static func shape(forType type: String?) -> USDShape {
            let size = size(forType: type)
            return .box(size: size, center: SIMD3(0, -size.y / 2, 0))
        }
    }

    enum Materials {
        static let wall = USDMaterial(name: "Wall", color: SIMD3(0.80, 0.80, 0.80), opacity: Drawing.wallOpacity)
        static let floor = USDMaterial(name: "Floor", color: SIMD3(0.62, 0.62, 0.62))
        static let door = USDMaterial(name: "Door", color: SIMD3(0.55, 0.36, 0.20))
        static let window = USDMaterial(name: "Window", color: SIMD3(0.55, 0.80, 0.95), opacity: Drawing.windowOpacity)
        static let opening = USDMaterial(name: "Opening", color: SIMD3(0.35, 0.35, 0.35), opacity: Drawing.openingOpacity)
        static let furniture = USDMaterial(name: "Furniture", color: SIMD3(0.78, 0.68, 0.50), opacity: Drawing.furnitureOpacity)
        static let samplerBody = USDMaterial(name: "SamplerBody", color: SIMD3(0.95, 0.55, 0.10))
        static let samplerPosition = USDMaterial(name: "SamplerPosition", color: SIMD3(0.85, 0.10, 0.10))
        static let samplerPole = USDMaterial(name: "SamplerPole", color: SIMD3(0.25, 0.25, 0.27))
        static let supply = USDMaterial(name: "SupplyVent", color: SIMD3(0.15, 0.45, 0.95))
        static let returnAir = USDMaterial(name: "ReturnVent", color: SIMD3(0.85, 0.20, 0.25))
        static let exhaust = USDMaterial(name: "ExhaustVent", color: SIMD3(0.55, 0.30, 0.80))
        static let unknownVent = USDMaterial(name: "UnknownVent", color: SIMD3(0.45, 0.45, 0.45))
        static let measurement = USDMaterial(name: "Measurement", color: SIMD3(0.95, 0.85, 0.10))
        static let referencePoint = USDMaterial(name: "ReferencePoint", color: SIMD3(0.10, 0.65, 0.35))

        static func vent(_ type: HVACType) -> USDMaterial {
            switch type {
            case .supply: return supply
            case .returnAir: return returnAir
            case .exhaust: return exhaust
            case .unknown: return unknownVent
            }
        }
    }

    static let documentation = "Made by Indoor Air Mapper. "
        + "Positions are in meters, in the coordinate frame of the room scan: right-handed, +Y up. "
        + "The origin is where the iPad was when the scan of this room started. "
        + "Walls, floor, doors, windows, and furniture are the rectangles and boxes of the room scan. "
        + "Positions of samplers and vents, and sizes of vents, are as recorded in the app. "
        + "The bodies of samplers are illustrations of the size of the device, not of its shape, "
        + "and the poles under raised samplers are illustrations too: they are not recorded. "
        + "This file holds no airflow information."

    /// True when there is anything to draw: a room from a scan, or something that was placed.
    static func hasContent(geometry: RoomGeometry?, annotations: RoomAnnotations) -> Bool {
        let hasRoom = !(geometry?.surfaces.isEmpty ?? true) || !(geometry?.objects.isEmpty ?? true)
        return hasRoom
            || !annotations.samplers.isEmpty
            || !annotations.hvac.isEmpty
            || !annotations.referencePoints.isEmpty
            || !annotations.measurements.isEmpty
    }

    static func scene(room: RoomRecord, geometry: RoomGeometry?, annotations: RoomAnnotations, appVersion: String, exportedAt: Date) -> USDScene {
        var groups: [USDNode] = []
        func add(_ name: String, _ children: [USDNode]) {
            guard !children.isEmpty else { return }
            groups.append(USDNode(name: name, children: children))
        }
        add("Structure", structure(geometry))
        add("Furniture", furniture(geometry))
        add("Samplers", annotations.samplers.enumerated().map { sampler($1, number: $0 + 1, geometry: geometry) })
        add("Vents", annotations.hvac.enumerated().map { vent($1, number: $0 + 1) })
        add("ReferencePoints", annotations.referencePoints.enumerated().map { referencePoint($1, number: $0 + 1) })
        add("Measurements", annotations.measurements.enumerated().compactMap { measurement($1, number: $0 + 1) })

        return USDScene(
            rootName: "Room",
            displayName: room.name,
            documentation: documentation,
            layerData: [
                USDAttribute(name: "creator", value: "Indoor Air Mapper"),
                USDAttribute(name: "appVersion", value: appVersion),
                USDAttribute(name: "exportedAt", value: ISO8601DateFormatter().string(from: exportedAt)),
                USDAttribute(name: "roomID", value: room.id.uuidString),
                USDAttribute(name: "roomName", value: room.name),
                USDAttribute(name: "coordinateUnits", value: CoordinateUnits.meters),
                USDAttribute(name: "coordinateSystem", value: ExportVocabulary.coordinateSystem),
                USDAttribute(name: "roomSource", value: geometry.map { "room scan (\($0.source.rawValue))" } ?? "none, the room has no scan"),
                USDAttribute(name: "samplerBodies", value: "illustration of the size of the device"),
            ],
            children: groups
        )
    }

    // MARK: The room

    private static func structure(_ geometry: RoomGeometry?) -> [USDNode] {
        guard let geometry else { return [] }
        var counts: [SurfaceKind: Int] = [:]
        return geometry.surfaces.compactMap { surface in
            let width = abs(surface.dimensions.x)
            let height = abs(surface.dimensions.y)
            guard width.isFinite, height.isFinite, width > Drawing.smallestSize, height > Drawing.smallestSize else { return nil }
            counts[surface.kind, default: 0] += 1
            let number = counts[surface.kind, default: 1]
            let look = look(of: surface.kind)
            let shape: USDShape = look.isPanel
                ? .box(size: SIMD3(width, height, Drawing.panelThickness), center: .zero)
                : .rectangle(width: width, height: height)
            var attributes = [
                USDAttribute(name: "kind", value: surface.kind.rawValue),
                USDAttribute(name: "widthMeters", value: USDAWriter.number(width)),
                USDAttribute(name: "heightMeters", value: USDAWriter.number(height)),
            ]
            if let doorIsOpen = surface.doorIsOpen {
                attributes.append(USDAttribute(name: "doorIsOpen", value: doorIsOpen ? "true" : "false"))
            }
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

    /// Upright at the recorded position. Only the position is taken from the record, because
    /// how the device was turned is not something the app measures.
    private static func sampler(_ sampler: SamplerAnnotation, number: Int, geometry: RoomGeometry?) -> USDNode {
        var attributes = [USDAttribute(name: "samplerID", value: sampler.samplerID)]
        if let type = sampler.samplerType {
            attributes.append(USDAttribute(name: "samplerType", value: type))
        }
        attributes.append(USDAttribute(name: "positionIs", value: "recorded"))
        attributes.append(USDAttribute(name: "bodyIs", value: "illustration"))
        let position = sampler.transform.position
        var children = [
            USDNode(name: "Position", displayName: "\(sampler.samplerID) position", shape: .sphere(radius: Drawing.samplerPositionRadius), material: Materials.samplerPosition),
            USDNode(name: "Body", displayName: "\(sampler.samplerID) body", shape: SamplerBody.shape(forType: sampler.samplerType), material: Materials.samplerBody),
        ]
        let bodyHeight = SamplerBody.size(forType: sampler.samplerType).y
        if let pole = pole(underBodyOfHeight: bodyHeight, at: position, geometry: geometry) {
            children.append(pole)
        }
        return USDNode(
            name: "Sampler_\(number)",
            displayName: sampler.samplerID,
            transform: translation(position),
            attributes: attributes,
            children: children
        )
    }

    /// Samplers often stand on tripods, and the app does not record the tripod. A sampler whose
    /// body ends up in the air gets a thin pole down to what is under it, as in the 3D review of
    /// the app, so that it does not look as if it floated. The sampler itself is never moved to
    /// a surface: its position is what was recorded.
    ///
    /// Nil when the sampler stands on something, when its body reaches into a piece of
    /// furniture, and when the room has nothing under it to stand on.
    private static func pole(underBodyOfHeight bodyHeight: Float, at position: SIMD3<Float>, geometry: RoomGeometry?) -> USDNode? {
        guard let geometry, SpatialMath.isFinite(position) else { return nil }
        let underside = SIMD3<Float>(position.x, position.y - bodyHeight, position.z)
        guard let support = heightOfWhatIsUnder(underside, geometry: geometry) else { return nil }
        let length = underside.y - support
        guard length >= Drawing.smallestSamplerPoleMeters else { return nil }
        return USDNode(
            name: "Pole",
            displayName: "Stand (illustration)",
            // In the frame of the sampler, whose origin is the recorded position.
            transform: translation(SIMD3(0, -bodyHeight - length / 2, 0)),
            shape: .cylinder(radius: Drawing.samplerPoleRadius, height: length),
            material: Materials.samplerPole,
            attributes: [USDAttribute(name: "poleIs", value: "illustration, not recorded")]
        )
    }

    /// The height of the highest thing straight under `point`: the top of a piece of furniture
    /// or the floor. Nil when there is neither, and when `point` is inside a piece of furniture.
    private static func heightOfWhatIsUnder(_ point: SIMD3<Float>, geometry: RoomGeometry) -> Float? {
        var heights: [Float] = []
        if let floor = geometry.floorY, floor.isFinite, floor <= point.y {
            heights.append(floor)
        }
        for object in geometry.objects {
            let size = simd_abs(object.dimensions.simd)
            let pose = object.transform.simdMatrix
            guard SpatialMath.isFinite(size), size.min() > Drawing.smallestSize, abs(pose.determinant) > Drawing.smallestSize else { continue }
            let local = pose.inverse * SIMD4<Float>(point, 1)
            guard abs(local.x) <= size.x / 2, abs(local.z) <= size.z / 2 else { continue }
            // Furniture from a room scan stands upright, so its top is a level plane.
            let top = (pose * SIMD4<Float>(local.x, size.y / 2, local.z, 1)).y
            let bottom = (pose * SIMD4<Float>(local.x, -size.y / 2, local.z, 1)).y
            if point.y < top, point.y > bottom { return nil }
            if top <= point.y { heights.append(top) }
        }
        return heights.max()
    }

    private static func vent(_ vent: HVACAnnotation, number: Int) -> USDNode {
        let recordedWidth = vent.widthMeters.map { Float($0) }.flatMap(usableSize)
        let recordedHeight = vent.heightMeters.map { Float($0) }.flatMap(usableSize)
        let sizeIsRecorded = recordedWidth != nil && recordedHeight != nil
        let width = recordedWidth ?? Drawing.standInVentSide
        let height = recordedHeight ?? Drawing.standInVentSide
        let title = ventTitle(vent.type)
        return USDNode(
            name: "Vent_\(number)",
            displayName: "\(title) \(number)",
            transform: vent.transform.simdMatrix,
            attributes: [
                USDAttribute(name: "ventID", value: vent.id.uuidString),
                USDAttribute(name: "type", value: vent.type.rawValue),
                USDAttribute(name: "detectionMethod", value: vent.detectionMethod.rawValue),
                USDAttribute(name: "sizeIs", value: sizeIsRecorded ? "recorded" : "stand-in, no size was recorded"),
            ],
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

    private static func translation(_ position: SIMD3<Float>) -> simd_float4x4 {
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
