#if DEBUG
import SwiftUI
import RealityKit
import IndoorAirMapperCore

/// DEBUG only: each furniture design at a typical size, or all of them in a grid, for checking the
/// drawings by eye, plus a timing of a 60 object room build.
struct FurniturePreviewView: View {
    static let allName = "all"
    /// Typical boxes, width x height x depth in meters.
    static let typicalSizes: [String: SIMD3<Float>] = [
        "storage": SIMD3(0.9, 1.9, 0.4), "refrigerator": SIMD3(0.8, 1.8, 0.7), "stove": SIMD3(0.76, 0.92, 0.65),
        "bed": SIMD3(1.6, 1.0, 2.1), "sink": SIMD3(0.9, 1.05, 0.6), "washerDryer": SIMD3(0.6, 0.85, 0.6),
        "toilet": SIMD3(0.4, 0.78, 0.7), "bathtub": SIMD3(1.6, 0.6, 0.75), "oven": SIMD3(0.6, 0.6, 0.6),
        "dishwasher": SIMD3(0.6, 0.85, 0.6), "table": SIMD3(1.6, 0.75, 0.9), "sofa": SIMD3(2.2, 0.85, 0.95),
        "chair": SIMD3(0.5, 0.9, 0.52), "fireplace": SIMD3(1.4, 1.2, 0.4), "television": SIMD3(1.2, 0.75, 0.25),
        "stairs": SIMD3(1.0, 1.8, 2.6), "object": SIMD3(0.6, 0.6, 0.6),
    ]

    @State private var selection = FurniturePreviewView.allName
    @State private var yaw: Float = -.pi / 6
    @State private var timing = "Not measured"

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("Category", selection: $selection) {
                    Text("All").tag(Self.allName)
                    ForEach(RoomObjectPresentation.knownCategories + ["object"], id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("furniturePreview.category")
                Spacer()
                Button("Measure 60 Objects") { timing = Self.measure() }
                    .accessibilityIdentifier("furniturePreview.measure")
            }
            Text(timing).font(.footnote.monospacedDigit()).accessibilityIdentifier("furniturePreview.timing")
            FurnitureStage(selection: selection, yaw: yaw)
                .background(Color(white: 0.94))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .gesture(DragGesture().onChanged { value in yaw = -.pi / 6 + Float(value.translation.width) * 0.01 })
                .accessibilityElement()
                .accessibilityLabel("Furniture Preview")
                // Task 141: the drag that turns the furniture, as steps.
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: yaw += .pi / 8
                    case .decrement: yaw -= .pi / 8
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("furniturePreview.stage")
        }
        .padding()
        .navigationTitle("Furniture Preview")
    }

    static func objects(for selection: String) -> [(category: String, size: SIMD3<Float>, position: SIMD3<Float>, attributes: [String])] {
        guard selection == allName else {
            return [(selection, typicalSizes[selection] ?? SIMD3(0.6, 0.6, 0.6), .zero, [])]
        }
        let categories = RoomObjectPresentation.knownCategories + ["object"]
        return categories.enumerated().map { index, category in
            let column = Float(index % 5), row = Float(index / 5)
            return (category, typicalSizes[category] ?? SIMD3(0.6, 0.6, 0.6), SIMD3((column - 2) * 3, 0, (row - 1.5) * 3), [])
        }
    }

    /// Builds a 60 object room the way the review does and reports the time and triangle count.
    static func measure() -> String {
        let categories = RoomObjectPresentation.knownCategories
        let start = Date()
        let root = Entity()
        for index in 0..<60 {
            let category = categories[index % categories.count]
            let size = (typicalSizes[category] ?? SIMD3(0.6, 0.6, 0.6)) * (0.9 + Float(index % 3) * 0.1)
            root.addChild(FurnitureRenderer.entity(for: FurnitureDesigner.model(category: category, size: size, attributes: [])))
        }
        let milliseconds = Date().timeIntervalSince(start) * 1000
        let triangles = FurnitureRenderer.triangleCount(of: root)
        var largest = 0
        for category in categories + ["object"] {
            let model = FurnitureRenderer.entity(for: FurnitureDesigner.model(category: category, size: typicalSizes[category] ?? SIMD3(0.6, 0.6, 0.6), attributes: []))
            largest = max(largest, FurnitureRenderer.triangleCount(of: model))
        }
        return String(format: "60 objects: %.0f ms, %d triangles; largest model %d triangles", milliseconds, triangles, largest)
    }
}

/// One RealityView for the whole screen; a new selection rebuilds the turntable's children in
/// place, because swapping in a fresh RealityView left it blank on the simulator.
private struct FurnitureStage: View {
    let selection: String
    let yaw: Float

    private static let cameraName = "furnitureCamera"
    private static let turntableName = "turntable"

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let camera = PerspectiveCamera()
            camera.name = Self.cameraName
            camera.camera.fieldOfViewInDegrees = 40
            content.add(camera)
            for (from, intensity) in [(SIMD3<Float>(2, 5, 4), Float(2600)), (SIMD3<Float>(-3, 2, 1), 1200)] {
                let light = DirectionalLight()
                light.light.intensity = intensity
                light.look(at: .zero, from: from, relativeTo: nil)
                content.add(light)
            }
            let turntable = Entity()
            turntable.name = Self.turntableName
            content.add(turntable)
        } update: { content in
            guard let turntable = content.entities.first(where: { $0.name == Self.turntableName }) else { return }
            if turntable.children.first?.name != "selection.\(selection)" {
                turntable.children.removeAll()
                let built = Self.build(selection)
                turntable.addChild(built.entity)
                content.entities.first { $0.name == Self.cameraName }?
                    .look(at: SIMD3<Float>(0, 0.3, 0), from: SIMD3<Float>(0, built.extent * 0.55, built.extent * 0.85), relativeTo: nil)
            }
            turntable.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        }
    }

    private static func build(_ selection: String) -> (entity: Entity, extent: Float) {
        let isAll = selection == FurniturePreviewView.allName
        let objects = FurniturePreviewView.objects(for: selection)
        let group = Entity()
        group.name = "selection.\(selection)"
        for object in objects {
            let holder = Entity()
            holder.position = object.position + SIMD3(0, object.size.y / 2, 0)
            holder.addChild(FurnitureRenderer.entity(for: FurnitureDesigner.model(category: object.category, size: object.size, attributes: object.attributes)))
            let label = ObjectIconRenderer.iconLabel(RoomObjectPresentation.forCategory(object.category), textHeight: isAll ? 0.18 : 0.06)
            label.position = SIMD3(0, object.size.y / 2 + (isAll ? 0.3 : 0.12), 0)
            label.components.set(BillboardComponent())
            holder.addChild(label)
            group.addChild(holder)
        }
        let extent = isAll ? Float(16) : max((objects.first?.size.max() ?? 1) * 2.6, 1.2)
        return (group, extent)
    }
}
#endif
