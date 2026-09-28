import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Builds one tappable RealityKit entity per annotation. Shared by the 3D review and the live AR
/// view (Task 12), so it only creates plain `Entity` and `ModelEntity` values and knows nothing
/// about the screen that shows them.
///
/// Every root entity is named with the annotation's UUID string, placed with the annotation's
/// stored transform exactly (never snapped or nudged, spec §176), and carries collision and
/// input target components so a tap can find it.
///
/// Labels and marker heads live in a child named `screenScaledName`, pivoting on the annotation's
/// exact anchor. A screen may scale that child (never the root) so the marker keeps a readable size
/// on screen; the anchor and the stored position do not move when it does. Labels are named
/// `labelName` and carry a `BillboardComponent`; a screen may replace that with its own orientation.
@MainActor
enum AnnotationMarkerFactory {
    static let screenScaledName = "screenScaled"
    static let labelName = "label"

    /// Vents with no recorded size are drawn at this placeholder size, with a lighter look.
    static let placeholderVentSideMeters: Float = 0.4

    private static let stemHeight: Float = 0.30
    private static let samplerBoxSide: Float = 0.14

    static let trueScaleModelName = "trueScaleModel"

    /// Spec §24: a point at the exact anchor, a stem, a head, and the sampler ID. For a known
    /// sampler type the head is a small copy of that model (Task 17); otherwise a small box marked "AS".
    ///
    /// `includesTrueScaleModel` adds the model at its real size with its air intake exactly on
    /// the anchor, for the 3D review. The live AR view leaves it off, because the real sampler is
    /// right there in the camera image.
    static func samplerMarker(for sampler: SamplerAnnotation, includesTrueScaleModel: Bool = false) -> Entity {
        let root = placedRoot(name: sampler.id.uuidString, matrix: sampler.transform.simdMatrix)
        let description = SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: sampler.samplerType))
        if includesTrueScaleModel, let description {
            addTrueScaleModel(description, for: sampler, to: root)
        }
        let rig = uprightRig(in: root)
        let head = screenScaledGroup(in: rig)

        // Smaller over a true-scale model, whose air intake sits exactly on the anchor, so the dot
        // marks the intake without hiding it.
        let anchorRadius: Float = includesTrueScaleModel && description != nil ? 0.012 : 0.03
        let anchor = ModelEntity(mesh: .generateSphere(radius: anchorRadius), materials: [RenderStyle.unlit(RenderStyle.samplerAnchor)])
        head.addChild(anchor)

        let stem = ModelEntity(mesh: .generateCylinder(height: stemHeight, radius: 0.008), materials: [RenderStyle.lit(RenderStyle.sampler)])
        stem.position = SIMD3<Float>(0, stemHeight / 2, 0)
        head.addChild(stem)

        let headTop: Float
        if let description {
            headTop = addModelHead(description, to: head)
        } else {
            let box = ModelEntity(mesh: .generateBox(size: samplerBoxSide, cornerRadius: 0.01), materials: [RenderStyle.lit(RenderStyle.sampler)])
            box.position = SIMD3<Float>(0, stemHeight + samplerBoxSide / 2, 0)
            head.addChild(box)
            addBoxLettering("AS", to: box)
            headTop = stemHeight + samplerBoxSide
        }

        let label = RenderStyle.label(sampler.samplerID)
        label.position = SIMD3<Float>(0, headTop + 0.14, 0)
        head.addChild(label)
        makeGroupTappable(head)

        makeTappable(root, rig: rig, size: SIMD3<Float>(0.22, headTop + 0.1, 0.22), center: SIMD3<Float>(0, headTop / 2, 0))
        return root
    }

    /// An illustration only: it hangs off the root without touching the stored transform. It stands
    /// upright with its front turned along the recorded surface, and its intake on the anchor.
    /// It carries its own collision box so a tap on the model selects the sampler too.
    private static func addTrueScaleModel(_ description: SamplerModelDescription, for sampler: SamplerAnnotation, to root: Entity) {
        let yaw = SamplerModelPlacement.facingYaw(surfaceNormal: sampler.surfaceNormal?.simd, transform: sampler.transform.simdMatrix)
        let rig = Entity()
        rig.name = trueScaleModelName
        rig.orientation = root.orientation.inverse * simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        let model = SamplerModelFactory.makeEntity(for: description)
        model.position = -description.intakePoint
        rig.addChild(model)
        root.addChild(rig)

        let bounds = model.visualBounds(relativeTo: rig)
        if bounds.extents.x.isFinite, bounds.extents.max() > 0 {
            rig.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: bounds.extents).offsetBy(translation: bounds.center)]))
        }
    }

    /// The model is scaled so its largest side matches the generic box, stays upright, and is
    /// placed so its air intake sits on the top of the stem: the stem runs from the exact anchor
    /// to the intake, the point that matters scientifically. An orange dot marks that point.
    /// Returns the height of the model's top above the anchor.
    private static func addModelHead(_ description: SamplerModelDescription, to head: Entity) -> Float {
        let scale = samplerBoxSide / max(description.boundingSize.max(), 0.001)
        let model = SamplerModelFactory.makeEntity(for: description, scale: scale)
        let intakeOnStem = SIMD3<Float>(0, stemHeight, 0)
        model.position = intakeOnStem - description.intakePoint * scale
        head.addChild(model)

        let intakeDot = ModelEntity(mesh: .generateSphere(radius: 0.016), materials: [RenderStyle.unlit(RenderStyle.sampler)])
        intakeDot.name = SamplerModelFactory.intakeName
        intakeDot.position = intakeOnStem
        head.addChild(intakeDot)
        return model.position.y + description.boundingSize.y * scale
    }

    /// A flat rectangle of the recorded vent size in the local XY plane of the stored transform,
    /// colored by type, with a type label a little way along the normal (local +Z, into the room).
    static func hvacMarker(for hvac: HVACAnnotation) -> Entity {
        let root = placedRoot(name: hvac.id.uuidString, matrix: hvac.transform.simdMatrix)
        let recorded = recordedSize(of: hvac)
        let isSizeRecorded = recorded != nil
        let (safeWidth, safeHeight) = recorded ?? (placeholderVentSideMeters, placeholderVentSideMeters)

        let color = RenderStyle.hvacColor(hvac.type)
        let plate = ModelEntity(
            mesh: .generateBox(width: safeWidth, height: safeHeight, depth: 0.03),
            materials: [RenderStyle.unlit(color, opacity: isSizeRecorded ? 0.95 : 0.4)]
        )
        root.addChild(plate)
        if !isSizeRecorded {
            addOutline(to: root, width: safeWidth, height: safeHeight, color: color)
        }

        // Above the vent in world space, so a ceiling vent's own plate never hides its label from a
        // camera looking down into the room.
        // The plate keeps its recorded size; only the label is screen scaled.
        let rig = uprightRig(in: root)
        let head = screenScaledGroup(in: rig)
        let label = RenderStyle.label(ReviewInspectorFormatter.markerLabel(for: hvac.type))
        label.position = SIMD3<Float>(0, 0.22, 0)
        head.addChild(label)
        makeGroupTappable(head)

        makeTappable(root, rig: nil, size: SIMD3<Float>(safeWidth, safeHeight, 0.08), center: .zero)
        return root
    }

    /// A line between the two measured points with the distance as its label. The root sits at the
    /// midpoint because a measurement has two points and no transform of its own.
    static func measurementMarker(for measurement: MeasurementAnnotation) -> Entity {
        let pointA = measurement.pointA.simd
        let pointB = measurement.pointB.simd
        let midpoint = (pointA + pointB) / 2
        let root = placedRoot(name: measurement.id.uuidString, matrix: simd_float4x4(translation: midpoint))

        let material = RenderStyle.unlit(RenderStyle.measurement)
        if let line = RenderStyle.tube(from: pointA - midpoint, to: pointB - midpoint, mesh: .generateCylinder(height: 1, radius: 0.006), material: material) {
            root.addChild(line)
        }
        for end in [pointA, pointB] {
            let dot = ModelEntity(mesh: .generateSphere(radius: 0.02), materials: [material])
            dot.position = end - midpoint
            root.addChild(dot)
        }
        let distance = LocalizedNumberParser.formatMeters(measurement.distanceMeters)
        let text = measurement.label.map { "\($0): \(distance)" } ?? distance
        let head = screenScaledGroup(in: root)
        let label = RenderStyle.label(text, textHeight: 0.07)
        label.position = SIMD3<Float>(0, 0.12, 0)
        head.addChild(label)
        makeGroupTappable(head)

        let span = simd_abs(pointB - pointA)
        makeTappable(root, rig: nil, size: simd_max(span, SIMD3<Float>(repeating: 0.08)), center: .zero)
        return root
    }

    static func referencePointMarker(for point: ReferencePointAnnotation) -> Entity {
        let root = placedRoot(name: point.id.uuidString, matrix: point.transform.simdMatrix)
        let rig = uprightRig(in: root)
        let head = screenScaledGroup(in: rig)
        let dot = ModelEntity(mesh: .generateSphere(radius: 0.035), materials: [RenderStyle.unlit(RenderStyle.referencePoint)])
        head.addChild(dot)
        let label = RenderStyle.label(point.label, textHeight: 0.07)
        label.position = SIMD3<Float>(0, 0.14, 0)
        head.addChild(label)
        makeGroupTappable(head)
        makeTappable(root, rig: rig, size: SIMD3<Float>(repeating: 0.12), center: .zero)
        return root
    }

    // MARK: Helpers

    /// The child a screen may scale. It sits at its parent's origin, which is the exact anchor.
    private static func screenScaledGroup(in parent: Entity) -> Entity {
        let group = Entity()
        group.name = screenScaledName
        parent.addChild(group)
        return group
    }

    /// A collision box around the scaled head, so a tap still finds a marker whose head a screen has
    /// enlarged. It scales with the group; the root's own collision box keeps the unscaled size.
    private static func makeGroupTappable(_ group: Entity) {
        let bounds = group.visualBounds(relativeTo: group)
        guard bounds.extents.x.isFinite, bounds.extents.max() > 0 else { return }
        let shape = ShapeResource.generateBox(size: simd_max(bounds.extents, SIMD3<Float>(repeating: 0.05))).offsetBy(translation: bounds.center)
        group.components.set(CollisionComponent(shapes: [shape]))
    }

    /// Nil when either side is missing or not a drawable length, so the vent gets the placeholder look.
    private static func recordedSize(of hvac: HVACAnnotation) -> (Float, Float)? {
        guard let width = hvac.widthMeters.map(Float.init), let height = hvac.heightMeters.map(Float.init),
              width.isFinite, height.isFinite, width > 0.01, height > 0.01 else { return nil }
        return (width, height)
    }

    private static func placedRoot(name: String, matrix: simd_float4x4) -> Entity {
        let root = Entity()
        root.name = name
        root.transform = Transform(matrix: matrix)
        return root
    }

    /// A child that cancels the stored rotation, so a sampler's stem points to world up and its
    /// label sits above it however the stored transform is oriented. The anchor stays at the
    /// root's origin, so the exact stored position is unchanged.
    private static func uprightRig(in root: Entity) -> Entity {
        let rig = Entity()
        rig.orientation = root.orientation.inverse
        root.addChild(rig)
        return rig
    }

    private static func addBoxLettering(_ text: String, to box: ModelEntity) {
        let mesh = MeshResource.generateText(text, extrusionDepth: 0.001, font: .systemFont(ofSize: 0.06, weight: .heavy), containerFrame: .zero, alignment: .center, lineBreakMode: .byClipping)
        let bounds = mesh.bounds
        // One copy per side face, so "AS" is readable from any direction around the box.
        for quarterTurns in 0..<4 {
            let face = Entity()
            face.orientation = simd_quatf(angle: Float(quarterTurns) * .pi / 2, axis: SIMD3<Float>(0, 1, 0))
            let letters = ModelEntity(mesh: mesh, materials: [RenderStyle.unlit(.white)])
            letters.position = SIMD3<Float>(-bounds.center.x, -bounds.center.y, samplerBoxSide / 2 + 0.002)
            face.addChild(letters)
            box.addChild(face)
        }
    }

    /// Four thin bars around a placeholder-size vent, so it reads as "size not recorded" rather than
    /// as a real rectangle of that size.
    private static func addOutline(to root: Entity, width: Float, height: Float, color: UIColor) {
        let material = RenderStyle.unlit(color)
        let bar: Float = 0.012
        let edges: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(0, height / 2, 0.02), SIMD3(width, bar, bar)),
            (SIMD3(0, -height / 2, 0.02), SIMD3(width, bar, bar)),
            (SIMD3(width / 2, 0, 0.02), SIMD3(bar, height, bar)),
            (SIMD3(-width / 2, 0, 0.02), SIMD3(bar, height, bar)),
        ]
        for (position, size) in edges {
            let edge = ModelEntity(mesh: .generateBox(size: size), materials: [material])
            edge.position = position
            root.addChild(edge)
        }
    }

    /// The collision box is expressed in the root's space; when the visible parts live in an
    /// upright rig, the box is rotated the same way so the tap target matches what is drawn.
    private static func makeTappable(_ root: Entity, rig: Entity?, size: SIMD3<Float>, center: SIMD3<Float>) {
        let rotation = rig?.orientation ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        let shape = ShapeResource.generateBox(size: size).offsetBy(rotation: rotation, translation: rotation.act(center))
        root.components.set(CollisionComponent(shapes: [shape]))
        root.components.set(InputTargetComponent())
    }
}

extension simd_float4x4 {
    init(translation: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4<Float>(translation, 1)
    }
}
