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
/// - The shapes of samplers and furniture are illustrations: boxes of their size, not their shape.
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
        + "The red ball of a sampler is its recorded position. Its body is drawn under that position, "
        + "or standing on the table or floor when it would otherwise be inside it. "
        + "Walls, floor, doors, and windows are the flat rectangles of the room scan. "
        + "This file holds no airflow information."

    /// A scene without groups has nothing to draw: the room has no usable scan and nothing was
    /// placed in it.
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
    /// how the device was turned is not something the app measures. The body is drawn under the
    /// position or, when that would put it into a table or the floor, standing on that surface.
    private static func sampler(_ sampler: SamplerAnnotation, number: Int, geometry: RoomGeometry?) -> USDNode {
        var attributes = [USDAttribute(name: "samplerID", value: sampler.samplerID)]
        if let type = sampler.samplerType {
            attributes.append(USDAttribute(name: "samplerType", value: type))
        }
        let position = sampler.transform.position
        let bodyHeight = SamplerBody.size(forType: sampler.samplerType).y
        let underside = bodyUnderside(ofHeight: bodyHeight, at: position, geometry: geometry)
        attributes.append(USDAttribute(name: "positionIs", value: "recorded"))
        attributes.append(USDAttribute(
            name: "bodyIs",
            value: underside.standsOnSurface ? "illustration, drawn standing on the surface under the recorded position" : "illustration"
        ))
        var children = [
            USDNode(name: "Position", displayName: "\(sampler.samplerID) position", shape: .sphere(radius: Drawing.samplerPositionRadius), material: Materials.samplerPosition),
            USDNode(
                name: "Body",
                displayName: "\(sampler.samplerID) body",
                shape: SamplerBody.shape(forType: sampler.samplerType, undersideBelowPosition: underside.belowPosition),
                material: Materials.samplerBody
            ),
        ]
        // A body that stands on a surface needs nothing under it.
        if !underside.standsOnSurface, let pole = pole(underBodyOfHeight: bodyHeight, at: position, geometry: geometry) {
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
