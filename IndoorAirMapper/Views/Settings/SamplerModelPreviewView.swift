#if DEBUG
import SwiftUI
import RealityKit
import IndoorAirMapperCore

/// DEBUG only: each sampler model large on a plain background, for checking the illustrations
/// by eye. Drag to turn it, or jump to one of the fixed views used for review screenshots.
struct SamplerModelPreviewView: View {
    enum ViewAngle: String, CaseIterable, Identifiable {
        case front, threeQuarter, side, back
        var id: String { rawValue }
        var title: String {
            switch self {
            case .front: return "Front"
            case .threeQuarter: return "Three-quarter"
            case .side: return "Side"
            case .back: return "Back"
            }
        }
        /// Turn of the model about world up, so the camera sees the named face.
        var yaw: Float {
            switch self {
            case .front: return 0
            case .threeQuarter: return -.pi / 5
            case .side: return -.pi / 2
            case .back: return .pi
            }
        }
    }

    @State private var kind: SamplerKind = .apollo
    @State private var yaw: Float = 0
    @State private var dragStartYaw: Float?

    private static let kinds: [SamplerKind] = [.apollo, .aerosolSense]

    var body: some View {
        VStack(spacing: 12) {
            Picker("Model", selection: $kind) {
                ForEach(Self.kinds, id: \.self) { kind in
                    Text(SamplerCatalog.description(for: kind)?.displayName ?? kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("samplerPreview.kind")

            HStack {
                ForEach(ViewAngle.allCases) { angle in
                    Button(angle.title) { yaw = angle.yaw }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("samplerPreview.view.\(angle.rawValue)")
                }
            }

            if let description = SamplerCatalog.description(for: kind) {
                SamplerPreviewStage(description: description, yaw: yaw)
                    .id(kind)
                    .background(Color(white: 0.94))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                let start = dragStartYaw ?? yaw
                                dragStartYaw = start
                                yaw = start + Float(value.translation.width) * 0.01
                            }
                            .onEnded { _ in dragStartYaw = nil }
                    )
                    .accessibilityElement()
                    .accessibilityLabel(description.displayName)
                    .accessibilityIdentifier("samplerPreview.model")
                let size = description.boundingSize * 100
                Text(String(format: "%@: %.1f x %.1f x %.1f cm (w x h x d), %d triangles", description.displayName, size.x, size.y, size.z, SamplerModelFactory.triangleCount(of: SamplerModelFactory.makeEntity(for: description))))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("samplerPreview.info")
            }
        }
        .padding()
        .navigationTitle("Sampler Model Preview")
    }
}

private struct SamplerPreviewStage: View {
    let description: SamplerModelDescription
    let yaw: Float

    private static let turntableName = "turntable"
    /// The model's largest side in scene meters; true proportions are kept.
    private static let displayExtent: Float = 0.3

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = 35
            camera.look(at: SIMD3<Float>(0, 0, 0), from: SIMD3<Float>(0, 0.18, 0.62), relativeTo: nil)
            content.add(camera)

            for (from, intensity) in [(SIMD3<Float>(1, 2, 2), Float(2800)), (SIMD3<Float>(-2, 1, 1), 1400), (SIMD3<Float>(0, 1, -2), 900)] {
                let light = DirectionalLight()
                light.light.intensity = intensity
                light.look(at: .zero, from: from, relativeTo: nil)
                content.add(light)
            }

            let turntable = Entity()
            turntable.name = Self.turntableName
            let scale = Self.displayExtent / max(description.boundingSize.max(), 0.001)
            let model = SamplerModelFactory.makeEntity(for: description, scale: scale)
            let bounds = SamplerCatalog.boundingBox(of: description.parts)
            model.position = -(bounds.min + bounds.max) / 2 * scale
            turntable.addChild(model)
            turntable.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            content.add(turntable)
        } update: { content in
            content.entities.first { $0.name == Self.turntableName }?.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        }
    }
}
#endif
