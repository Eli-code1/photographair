import SwiftUI
import RealityKit
import IndoorAirMapperCore

/// What a sheet showing `SamplerInfoView` is presented from. The sheet content reads only this
/// value, never the state that presented it, so clearing that state while the sheet is still on
/// screen cannot leave the sheet reading a missing value.
struct SamplerInfoRequest: Identifiable {
    let description: SamplerModelDescription
    var id: String { description.kind.rawValue }

    /// Nil for sampler types the app has no model of.
    init?(samplerType: String?) {
        self.init(kind: SamplerCatalog.kind(forSamplerType: samplerType))
    }

    init?(kind: SamplerKind) {
        guard let description = SamplerCatalog.description(for: kind) else { return nil }
        self.description = description
    }
}

/// An illustration of one sampler model with its facts (Task 17). Present it with
/// `.sheet(item:)` and a `SamplerInfoRequest`.
struct SamplerInfoView: View {
    let description: SamplerModelDescription

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragYaw: Float = 0
    @State private var dragStartYaw: Float?

    /// Radians per second of the slow turntable.
    private static let turnRate = 0.35
    /// Radians of turn per point of finger travel.
    private static let dragSensitivity: Float = 0.01

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    modelView
                    Label("The orange marker shows the air intake.", systemImage: "circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .labelStyle(IntakeLegendStyle())
                    factsTable
                    section("Air intake", text: description.intakeDescription)
                    section("Placement", text: description.placementDescription)
                    Text("Illustration only. Sizes are approximate.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("samplerInfo.disclaimer")
                }
                .padding()
            }
            .navigationTitle(description.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("samplerInfo.close")
                }
            }
        }
    }

    private var modelView: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let turn = reduceMotion ? 0 : Float((context.date.timeIntervalSinceReferenceDate * Self.turnRate).truncatingRemainder(dividingBy: 2 * .pi))
            SamplerModelStage(description: description, yaw: turn + dragYaw)
        }
        .frame(height: 340)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.93), in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .onChanged { value in
                    let start = dragStartYaw ?? dragYaw
                    dragStartYaw = start
                    dragYaw = start + Float(value.translation.width) * Self.dragSensitivity
                }
                .onEnded { _ in dragStartYaw = nil }
        )
        .accessibilityElement()
        .accessibilityLabel("Illustration of the \(description.displayName). The air intake is marked in orange.")
        .accessibilityIdentifier("samplerInfo.model")
    }

    private var factsTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Facts").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Item")
                    Text("Value")
                    Text("Source")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                ForEach(description.facts, id: \.label) { fact in
                    GridRow {
                        Text(fact.label).fontWeight(.medium)
                        Text(fact.value)
                        Text(fact.source.rawValue).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("samplerInfo.facts")
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(text)
        }
    }
}

private struct IntakeLegendStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(Color(uiColor: RenderStyle.sampler)).font(.caption)
            configuration.title
        }
    }
}

/// The model on a turntable, seen by a fixed virtual camera. Only the turntable's rotation
/// changes after the first build.
private struct SamplerModelStage: View {
    let description: SamplerModelDescription
    let yaw: Float

    private static let turntableName = "turntable"
    /// The model's largest side on screen, in scene meters. True proportions are kept.
    private static let displayExtent: Float = 0.26

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = 40
            camera.look(at: SIMD3<Float>(0, 0.01, 0), from: SIMD3<Float>(0, 0.16, 0.62), relativeTo: nil)
            content.add(camera)

            let key = DirectionalLight()
            key.light.intensity = 3000
            key.look(at: .zero, from: SIMD3<Float>(1, 2, 2), relativeTo: nil)
            content.add(key)
            let fill = DirectionalLight()
            fill.light.intensity = 1200
            fill.look(at: .zero, from: SIMD3<Float>(-2, 1, -1), relativeTo: nil)
            content.add(fill)

            let turntable = Entity()
            turntable.name = Self.turntableName
            turntable.addChild(Self.makeModel(description))
            turntable.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            content.add(turntable)
        } update: { content in
            guard let turntable = content.entities.first(where: { $0.name == Self.turntableName }) else { return }
            turntable.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        }
    }

    /// The model centered on the turntable axis, with the intake marked by an orange dot and an
    /// "Air intake" label set outward from it, so the label turns with the intake it names.
    private static func makeModel(_ description: SamplerModelDescription) -> Entity {
        let scale = displayExtent / max(description.boundingSize.max(), 0.001)
        let holder = Entity()
        let model = SamplerModelFactory.makeEntity(for: description, scale: scale)
        let center = SIMD3<Float>(0, description.boundingSize.y / 2, 0) * scale
        model.position = -center
        holder.addChild(model)

        let intake = description.intakePoint * scale - center
        let marker = ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [RenderStyle.unlit(RenderStyle.sampler)])
        marker.position = intake
        holder.addChild(marker)

        // Outward from the model's center through the intake, tipped up so the label clears the model.
        let away = simd_length(intake) > 1e-4 ? simd_normalize(intake) : SIMD3<Float>(0, 1, 0)
        let labelPosition = intake + simd_normalize(away + SIMD3<Float>(0, 0.6, 0)) * 0.1
        if let leader = RenderStyle.tube(from: intake, to: labelPosition, mesh: .generateCylinder(height: 1, radius: 0.002), material: RenderStyle.unlit(RenderStyle.sampler)) {
            holder.addChild(leader)
        }
        let label = RenderStyle.label("Air intake", textHeight: 0.022)
        label.position = labelPosition
        holder.addChild(label)
        return holder
    }
}
