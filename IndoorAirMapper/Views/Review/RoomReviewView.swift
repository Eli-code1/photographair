import SwiftUI
import IndoorAirMapperCore

/// "ROOM REVIEW" (spec §53 to §59): the stored room in 3D with its samplers and vents, layer
/// toggles, an inspector for tapped markers, and the optional qualitative air movement estimate.
/// Pushed onto the main navigation stack, so it has no stack of its own.
struct RoomReviewView: View {
    let projectID: UUID
    let roomID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model: RoomReviewModel?
    @State private var segment: ReviewSegment = .room

    init(projectID: UUID, roomID: UUID) {
        self.projectID = projectID
        self.roomID = roomID
    }

    var body: some View {
        Group {
            if let model {
                ReviewContent(model: model, segment: $segment)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Room Review")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
            if let model {
                ToolbarItem(placement: .primaryAction) {
                    ReviewAddMenu(model: model)
                }
                ToolbarItem(placement: .primaryAction) {
                    ReviewShowMenu(model: model)
                }
            }
        }
        .task {
            guard model == nil else { return }
            let reviewModel = RoomReviewModel(
                projectID: projectID,
                roomID: roomID,
                store: environment.projectStore,
                estimator: environment.airflowEstimator,
                flags: environment.featureFlags
            )
            model = reviewModel
            await reviewModel.load()
        }
    }
}

private struct ReviewContent: View {
    @Bindable var model: RoomReviewModel
    @Binding var segment: ReviewSegment

    /// Below this width a side panel would squeeze the model, so the panel goes underneath instead.
    private static let stackedLayoutMaximumWidth: CGFloat = 1000
    private static let sidePanelMaximumWidth: CGFloat = 420

    private var scene: some View {
        ZStack {
            ReviewSceneView(model: model)
            ReviewSceneOverlay(model: model)
            ReviewSuggestionPlates(model: model)
            ReviewPlacementOverlay(model: model)
            #if DEBUG
            if ReviewPlacementProbeLayer.isEnabled {
                ReviewPlacementProbeLayer(model: model)
            }
            #endif
        }
    }

    private var segments: [ReviewSegment] {
        ReviewSegment.allCases.filter { $0 != .airflow || model.isAirflowAvailable }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $segment) {
                ForEach(segments) { item in
                    Text(item.rawValue).tag(item)
                        .accessibilityIdentifier("review.segment.\(item.rawValue)")
                }
            }
            .pickerStyle(.segmented)
            .disabled(!model.allowsTabSwitch)
            .onChange(of: segment) { old, new in model.switchTab(from: old, to: new) }
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            GeometryReader { geometry in
                if geometry.size.width < Self.stackedLayoutMaximumWidth {
                    // Portrait: the model gets the full width and most of the height.
                    VStack(spacing: 0) {
                        scene
                            .frame(height: geometry.size.height * 0.6)
                        Divider()
                        sidePanel
                    }
                } else {
                    HStack(spacing: 0) {
                        scene
                        Divider()
                        sidePanel
                            .frame(width: min(geometry.size.width * 0.34, Self.sidePanelMaximumWidth))
                    }
                }
            }
        }
        .alert(ReviewAirflowText.disclaimerTitle, isPresented: $model.isShowingAirflowDisclaimer) {
            Button(ReviewAirflowText.continueButton) { model.acknowledgeAirflowDisclaimer() }
                .accessibilityIdentifier("review.airflowDisclaimer.continue")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ReviewAirflowText.disclaimerMessage)
        }
        // While a placement form is open it shows the error itself.
        .alert("Something Went Wrong", isPresented: Binding(get: { model.errorMessage != nil && model.placementForm == nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sheet(item: $model.placementForm) { form in
            ReviewPlacementFormSheet(model: model, form: form)
        }
    }

    @ViewBuilder
    private var sidePanel: some View {
        if model.suggestionState != nil {
            ReviewSuggestionPanel(model: model)
        } else if let opening = model.selectedOpening {
            OpeningInspectorView(model: model, item: opening)
        } else if model.selection != nil {
            ReviewInspectorView(model: model)
        } else {
            switch segment {
            case .room: ReviewRoomPanel(model: model)
            case .samplers: ReviewSamplerListPanel(model: model)
            case .hvac: ReviewHVACListPanel(model: model)
            case .airflow: ReviewAirflowPanel(model: model)
            }
        }
    }
}

/// Camera buttons, the "No room scan yet" note, and the airflow legend, drawn over the 3D view.
private struct ReviewSceneOverlay: View {
    let model: RoomReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.isLoaded, !model.hasGeometry {
                Label("No room scan yet", systemImage: "cube.transparent")
                    .font(.headline)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("review.noScanNote")
            }
            if model.isCategoryVisible("airflow") {
                ReviewAirflowLegend()
                #if DEBUG
                    // Task 27: UI tests read how much is drawn from here, never from pixels.
                    .accessibilityValue(model.airflowDrawnDescription)
                #endif
            }
            // Shown over the model, so it is visible on every segment, and only while airflow is on.
            if model.airflowStatus == .failed {
                Label(ReviewAirflowText.failureNote, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .padding(10)
                    .frame(maxWidth: 340, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("review.airflowFailureNote")
            }
            Spacer()
            HStack(spacing: 10) {
                Button("Reset", systemImage: "arrow.counterclockwise") { model.resetCamera() }
                    .accessibilityIdentifier("review.resetButton")
                ReviewViewModeControl(model: model)
            }
            .buttonStyle(.bordered)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ReviewAirflowLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(ReviewAirflowText.heading).font(.headline)
            } icon: {
                Image(systemName: "arrow.right")
                    .foregroundStyle(Color(RenderStyle.airflow))
            }
            Text(ReviewAirflowText.legend)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: 340, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.airflowLegend")
    }
}

/// The spec §54 "Show" menu. The airflow toggle goes through the model so the disclaimer is asked first.
private struct ReviewShowMenu: View {
    @Bindable var model: RoomReviewModel

    var body: some View {
        Menu {
            ForEach(ReviewLayer.allCases.filter { $0 != .airflow }) { layer in
                Toggle(layer.title, isOn: Binding(
                    get: { model.visibility.isVisible(layer) },
                    set: { model.visibility.set(layer, visible: $0) }
                ))
            }
            if model.isAirflowAvailable {
                Toggle(ReviewLayer.airflow.title, isOn: Binding(
                    get: { model.isAirflowEnabled },
                    set: { model.setAirflowEnabled($0) }
                ))
            }
        } label: {
            Label("Show", systemImage: "eye")
        }
        .accessibilityIdentifier("review.showMenu")
    }
}
