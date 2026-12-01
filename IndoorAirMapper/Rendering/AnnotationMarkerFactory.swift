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
/// Labels and marker heads live in a child named `screenScaledName`, pivoting on its own origin
/// (the annotation's exact anchor, or a true-scale sampler model's top). A screen may scale that child (never the root) so the marker keeps a readable size
/// on screen; the anchor and the stored position do not move when it does. Labels are named
/// `labelName` and carry a `BillboardComponent`; a screen may replace that with its own orientation.
@MainActor
enum AnnotationMarkerFactory {
    static let screenScaledName = "screenScaled"
    static let labelName = "label"
    /// Task 103: a vent's plate, so Review in 3D keeps the vent's label clear of it on screen.
    static let ventPlateName = "ventPlate"

    /// Vents with no recorded size are drawn at this placeholder size, with a lighter look.
    static let placeholderVentSideMeters: Float = VentPlateDrawing.placeholderSideMeters

    private static let stemHeight: Float = 0.30
    private static let samplerBoxSide: Float = 0.14
    static let co2SensorNamePrefix = "co2Sensor-"
    private static let co2SensorDotRadius: Float = 0.035
    static let co2SensorEdgeRadius: Float = 0.046

    static let trueScaleModelName = "trueScaleModel"
    static let selectionHighlightName = "selectionHighlight"
    /// A tap target is never smaller than this on any side, so the 11 cm Apollo stays easy to hit.
    private static let minimumTapSide: Float = 0.10

    /// For a known sampler type (AerosolSense, Apollo, OOTA) exactly one object: the model at true scale,
    /// upright, its front turned along the recorded surface, and its air intake exactly on the
    /// stored position, with the sampler ID above it. The same entity serves the 3D review and the
    /// live AR view. Any other type gets the spec §24 marker: a dot at the anchor, a stem, a small
    /// box marked "AS", and the sampler ID.
    ///
    /// With a room model the drawing follows `SamplerDrawingPlanner`: a model that would sink into
    /// the table or floor under it is drawn standing on that surface instead, and an untouched
    /// orientation faces the middle of the room. Without one (live AR) the intake sits exactly on
    /// the stored position. Either way the stored transform itself never changes.
    /// `showsFacingArrow`: the live AR view shows a set facing's arrow at all times, so the person
    /// setting the real device down can turn it the same way, sized to the device (task 147); the review shows its
    /// room sized arrow when selected.
    static func samplerMarker(for sampler: SamplerAnnotation, geometry: RoomGeometry? = nil, showsFacingArrow: Bool = false) -> Entity {
        let root = placedRoot(name: sampler.id.uuidString, matrix: sampler.transform.simdMatrix)
        // On a stand the model is the device on its tripod (an Apollo on its tripod mount, not its feet).
        guard let plan = SamplerDrawingPlanner.plan(for: sampler, geometry: geometry),
              let description = SamplerCatalog.description(for: plan, samplerType: sampler.samplerType) else {
            addGenericSamplerMarker(for: sampler, to: root)
            return root
        }

        // Everything below hangs in a rig that is world upright and turned to the plan's heading,
        // with its origin at the stored position; the raise lifts the drawing onto its surface.
        let modelRig = Entity()
        modelRig.name = trueScaleModelName
        modelRig.orientation = root.orientation.inverse * simd_quatf(angle: plan.yawRadians, axis: SIMD3<Float>(0, 1, 0))
        // The raise onto a surface, and on a wall the step back onto it, turned into the rig's frame.
        let offset = simd_quatf(angle: plan.yawRadians, axis: SIMD3<Float>(0, 1, 0)).inverse.act(plan.drawnOffset)
        let model = SamplerModelFactory.makeEntity(for: description)
        model.position = offset - description.intakePoint
        modelRig.addChild(model)
        root.addChild(modelRig)

        let base = plan.raiseMeters - description.intakePoint.y
        let top = base + description.boundingSize.y
        let upright = uprightRig(in: root)
        let head = screenScaledGroup(in: upright)
        head.position = SIMD3<Float>(0, top, 0)
        let label = RenderStyle.label(sampler.samplerID, drawsOnTop: true)
        label.position = SIMD3<Float>(0, 0.1, 0)
        head.addChild(label)
        makeGroupTappable(head)
        let footprint = max(description.boundingSize.x, description.boundingSize.z)
        // The arrow lies on the surface the device stands on: the floor under a tripod.
        let surfaceY = (plan.support?.topY ?? plan.drawnBaseY) - plan.storedPosition.y
        var arrow: Entity?
        if plan.facingIsSet {
            // Task 147: the live AR view (the only one that shows the arrow at all times) is seen from arm's length, so
            // its arrow fits the device; Review in 3D keeps the room sized one.
            let group = showsFacingArrow
                ? SamplerFacingArrow.make(start: SamplerFacingArrowSize.inTheCamera(for: description).start, surfaceY: surfaceY,
                                          style: .inTheCamera(RenderStyle.sampler, size: SamplerFacingArrowSize.inTheCamera(for: description)))
                : SamplerFacingArrow.make(start: SamplerFacingArrow.start(footprint: footprint), surfaceY: surfaceY, style: .filled(RenderStyle.sampler))
            // Raised on a stand: a second, small arrow at the device, so the facing reads where it is.
            if plan.stance == .onStand {
                group.addChild(SamplerFacingArrow.make(start: footprint / 2 + 0.03, surfaceY: plan.drawnIntake.y - plan.storedPosition.y - 0.02, style: .small(RenderStyle.sampler), showsWord: false))
            }
            arrow = group
        }
        modelRig.addChild(selectionHighlight(footprint: footprint, baseY: base, facingArrow: showsFacingArrow ? nil : arrow))
        if showsFacingArrow, let arrow { modelRig.addChild(arrow) }

        let bounds = model.visualBounds(relativeTo: modelRig)
        let isFinite = [bounds.extents, bounds.center].allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        let extents = isFinite ? simd_max(bounds.extents, SIMD3<Float>(repeating: minimumTapSide)) : SIMD3<Float>(repeating: minimumTapSide)
        makeTappable(root, rig: modelRig, size: extents, center: isFinite ? bounds.center : .zero)
        return root
    }

    /// Hidden until a screen selects the sampler: a soft ring under the model, a wedge on the same
    /// surface pointing the way the front faces (readable in the top view), and a small dot at the
    /// exact stored position, so selecting never recolors the model. Lives in the turned rig.
    /// With a set facing, `facingArrow` replaces the small wedge: the arrow with "Front".
    private static func selectionHighlight(footprint: Float, baseY: Float, facingArrow: Entity?) -> Entity {
        let highlight = Entity()
        highlight.name = selectionHighlightName
        highlight.isEnabled = false
        let radius = footprint * 0.75 + 0.02
        if let mesh = SamplerModelFactory.flatRing(innerRadius: radius - 0.012, outerRadius: radius) {
            let ring = ModelEntity(mesh: mesh, materials: [RenderStyle.unlit(RenderStyle.sampler, opacity: 0.85)])
            ring.position = SIMD3<Float>(0, baseY + RenderStyle.aboveSurfaceMeters, 0)
            highlight.addChild(ring)
        }
        if let facingArrow {
            highlight.addChild(facingArrow)
        } else if let mesh = SamplerModelFactory.flatWedge(length: 0.12, width: 0.10) {
            let wedge = ModelEntity(mesh: mesh, materials: [RenderStyle.unlit(RenderStyle.sampler, opacity: 0.9)])
            wedge.name = "facingWedge"
            wedge.position = SIMD3<Float>(0, baseY + RenderStyle.aboveSurfaceMeters, radius + 0.01)
            highlight.addChild(wedge)
        }
        let dot = ModelEntity(mesh: .generateSphere(radius: 0.005), materials: [RenderStyle.unlit(RenderStyle.samplerAnchor)])
        highlight.addChild(dot)
        return highlight
    }

    private static func addGenericSamplerMarker(for sampler: SamplerAnnotation, to root: Entity) {
        let rig = uprightRig(in: root)
        let head = screenScaledGroup(in: rig)
        let anchor = ModelEntity(mesh: .generateSphere(radius: 0.03), materials: [RenderStyle.unlit(RenderStyle.samplerAnchor)])
        head.addChild(anchor)
        let stem = ModelEntity(mesh: .generateCylinder(height: stemHeight, radius: 0.008), materials: [RenderStyle.lit(RenderStyle.sampler)])
        stem.name = "stem"
        stem.position = SIMD3<Float>(0, stemHeight / 2, 0)
        head.addChild(stem)
        let box = ModelEntity(mesh: .generateBox(size: samplerBoxSide, cornerRadius: 0.01), materials: [RenderStyle.lit(RenderStyle.sampler)])
        box.name = "headBox"
        box.position = SIMD3<Float>(0, stemHeight + samplerBoxSide / 2, 0)
        head.addChild(box)
        addBoxLettering("AS", to: box)
        let headTop = stemHeight + samplerBoxSide
        let label = RenderStyle.label(sampler.samplerID, drawsOnTop: true)
        label.position = SIMD3<Float>(0, headTop + 0.14, 0)
        head.addChild(label)
        makeGroupTappable(head)
        makeTappable(root, rig: rig, size: SIMD3<Float>(0.22, headTop + 0.1, 0.22), center: SIMD3<Float>(0, headTop / 2, 0))
    }

    /// A flat rectangle of the recorded vent size in the local XY plane of the stored transform,
    /// colored by type, with a type label a little way along the normal (local +Z, into the room).
    /// With the room model the plate is drawn flat on the surface the vent lies on (`VentSurfaceSnap`), and task 103:
    /// wholly in front of that surface and out of any wall it runs into (`VentPlateDrawing`), so a kept vent always shows.
    /// Review of task 103 (should-fix 1): `room` is built once per scene (`RoomSceneBuilder`), and the plate and its
    /// label come from one look at it.
    /// Task 104: `drawnOverRealThings`: while the camera hides what real walls and furniture cover (occlusion, on while
    /// the CO2 sensor is placed), the plate is drawn over them like its label, so the label never floats alone away
    /// from a vent hidden behind a toilet or under the floor's mesh.
    /// Review S7 of task 104: `inTheCamera` draws the vent at its saved place, turned as on its surface
    /// (`VentPlateDrawing.drawnInTheCamera`): the saved place came from the camera on the real grille, and the model's
    /// wall can lie several centimetres from the real one. Review in 3D draws the model, so it lays the vent on it.
    static func hvacMarker(for hvac: HVACAnnotation, room: VentPlateDrawing.Room = VentPlateDrawing.Room(geometry: nil),
                           drawnOverRealThings: Bool = false, inTheCamera: Bool = false) -> Entity {
        let plan = inTheCamera ? VentPlateDrawing.drawnInTheCamera(for: hvac, in: room) : VentPlateDrawing.drawn(for: hvac, in: room)
        let drawn = plan.transform.simdMatrix
        let root = placedRoot(name: hvac.id.uuidString, matrix: drawn)
        let isSizeRecorded = VentPlateDrawing.hasRecordedSize(hvac)
        let size = VentPlateDrawing.plateSize(of: hvac)
        let (safeWidth, safeHeight) = (size.x, size.y)

        let color = RenderStyle.hvacColor(hvac.type)
        var plateMaterial = RenderStyle.unlit(color, opacity: isSizeRecorded ? 0.95 : 0.4)
        if drawnOverRealThings { plateMaterial.readsDepth = false }
        let plate = ModelEntity(
            mesh: .generateBox(width: safeWidth, height: safeHeight, depth: size.z),
            materials: [plateMaterial]
        )
        plate.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: 0))
        plate.name = ventPlateName
        root.addChild(plate)
        if !isSizeRecorded {
            addOutline(to: root, width: safeWidth, height: safeHeight, color: color, drawnOverRealThings: drawnOverRealThings)
        }

        // Above the vent in world space, so a ceiling vent's own plate never hides its label from a
        // camera looking down into the room.
        // The plate keeps its recorded size; only the label is screen scaled.
        // Task 103: the label stands on the drawn plate's highest point (`VentPlateDrawing.labelAnchor`) and its
        // bottom stays a few points above it at any zoom, so it sits on its own vent in every view.
        let rig = uprightRig(in: root)
        let anchor = drawn.inverse * SIMD4<Float>(plan.labelAnchor, 1)
        rig.position = SIMD3<Float>(anchor.x, anchor.y, anchor.z)
        let head = screenScaledGroup(in: rig)
        // On top of the room, so furniture and walls never cut it.
        let label = RenderStyle.label(ReviewInspectorFormatter.markerLabel(for: hvac.type), drawsOnTop: true)
        label.position = SIMD3<Float>(0, VentPlateDrawing.labelMiddleAboveAnchor, 0)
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

        // Audit PIPE-5: a thin box along the line, so it doesn't swallow taps on what lies around it.
        let box = MeasurementTapTarget.box(from: pointA, to: pointB)
        let shape = ShapeResource.generateBox(size: box.size).offsetBy(rotation: box.rotation, translation: .zero)
        root.components.set(CollisionComponent(shapes: [shape]))
        root.components.set(InputTargetComponent())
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

    /// A placed CO2 sensor: a dot with a white edge at the exact saved place, and its name next to it.
    /// Read-only, so unlike every marker above it has no collision shape and a tap goes past it,
    /// and its root's name is no annotation UUID. The dot ignores depth like the labels: a sensor
    /// saved behind a monitor or inside a wall still shows, and turning the room tells where it is.
    /// The review then keeps the label beside the dot on screen (`CO2SensorLabelPlace`).
    static func co2SensorMarker(at position: SIMD3<Float>, spotIndex: Int) -> Entity {
        let root = placedRoot(name: "\(co2SensorNamePrefix)\(spotIndex)", matrix: simd_float4x4(translation: position))
        let head = screenScaledGroup(in: root)
        head.addChild(onTopDot(radius: co2SensorEdgeRadius, color: .white, order: 8))
        head.addChild(onTopDot(radius: co2SensorDotRadius, color: RenderStyle.co2Sensor, order: 9))
        let label = RenderStyle.label(CO2SessionText.sensorMarker, drawsOnTop: true)
        label.position = SIMD3<Float>(0, 0.14, 0)
        head.addChild(label)
        return root
    }

    private static func onTopDot(radius: Float, color: UIColor, order: Int32) -> ModelEntity {
        // Just under full opacity, to be drawn with the see-through walls and after them, as the
        // vent plates are. A fully solid dot gets the walls drawn over it and looks pale.
        var material = RenderStyle.unlit(color, opacity: 0.99)
        material.readsDepth = false
        let dot = ModelEntity(mesh: .generateSphere(radius: radius), materials: [material])
        dot.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: order))
        return dot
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
    private static func addOutline(to root: Entity, width: Float, height: Float, color: UIColor, drawnOverRealThings: Bool) {
        var material = RenderStyle.unlit(color)
        if drawnOverRealThings { material.readsDepth = false }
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
