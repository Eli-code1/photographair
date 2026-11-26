import SwiftUI
import IndoorAirMapperCore

/// "ROOM REVIEW" (spec §53 to §59): the stored room in 3D with its samplers and vents, layer
/// toggles, an inspector for tapped markers, and the optional qualitative air movement estimate.
/// Pushed onto the main navigation stack, so it has no stack of its own.
struct RoomReviewView: View {
    let projectID: UUID
    let roomID: UUID
    /// Task 103: opened by Add a Vent on Possible Vents, so the screen starts placing a vent (its air question is in
    /// the form after Place Here, as for Add > Vent > Not Sure).
    let startsAddingVent: Bool

    @Environment(AppEnvironment.self) private var environment
    @State private var model: RoomReviewModel?
    @State private var segment: ReviewSegment = .room
    /// Build 79: the room's CO2 readings, for the fresh air on the Airflow tab.
    @State private var sensors: RoomSensorModel?

    init(projectID: UUID, roomID: UUID, startsAddingVent: Bool = false) {
        self.projectID = projectID
        self.roomID = roomID
        self.startsAddingVent = startsAddingVent
        // Opened to add a vent: the Vents tab from the start. Switching to it after loading counted as a tab switch,
        // which cancels a placing, so the screen opened on the Vents tab not placing anything.
        _segment = State(initialValue: startsAddingVent ? .hvac : .room)
    }

    var body: some View {
        Group {
            if let model {
                ReviewContent(model: model, sensors: sensors, segment: $segment)
            } else {
                ProgressView()
            }
        }
        // Design D (review D, J1, J2): the title names the room, and the standard Back leads out
        // (the screen is pushed).
        .navigationTitle(ReviewListText.title(roomName: model?.room?.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
            let recorder = HVACAnswerRecorder(environment: environment)
            let projectID = projectID, roomID = roomID
            reviewModel.onVentAddedByHand = { await recorder.recordAddedByHand(.id($0), projectID: projectID, roomID: roomID) }
            reviewModel.answerRecorder = recorder
            model = reviewModel
            await reviewModel.load()
            if startsAddingVent, reviewModel.canPlaceOnModel {
                reviewModel.beginPlacement(.hvac(VentAirAnswerRule.typeBeforeAiming(.cannotTell)))
                AppLog.record("hvac", "review opened to add a vent from possible vents room=\(roomID.uuidString)")
            } else if startsAddingVent {
                // Review of task 103 (minor 9): the flight recorder says why no placing began (the room's scan file
                // couldn't be read, so there is no model to place on).
                AppLog.record("hvac", "review opened to add a vent from possible vents but the room model can't be placed on room=\(roomID.uuidString)")
            }
            sensors = await roomSensors()
        }
    }

    /// The room screen's CO2 model when it's open under this screen (it always is, but a drive of the screens
    /// may open this one alone); otherwise one that only reads, and writes only from a reading opened here.
    private func roomSensors() async -> RoomSensorModel {
        if let open = OpenRoomSensors.model(roomID: roomID) { return open }
        let syncEngine = environment.syncEngine
        let model = RoomSensorModel(projectID: projectID, roomID: roomID, store: environment.projectStore, scanner: environment.co2Sensors, listens: false) {
            syncEngine.roomChanged()
        }
        await model.load()
        return model
    }
}

private struct ReviewContent: View {
    @Bindable var model: RoomReviewModel
    let sensors: RoomSensorModel?
    @Binding var segment: ReviewSegment
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Below this width a side panel would squeeze the model, so the panel goes underneath instead.
    private static let stackedLayoutMaximumWidth: CGFloat = 1000
    private static let sidePanelMaximumWidth: CGFloat = 420

    /// On an iPhone the placing banner sits in the panel under the 3D view, so it never covers the room.
    private var placesInPanel: Bool { horizontalSizeClass == .compact }

    private var scene: some View {
        ZStack {
            ReviewSceneView(model: model)
            #if DEBUG
            // Under every control: the room's box is a large element, and over a button it made
            // the button count as covered for UI tests.
            ReviewRoomFramingProbe(model: model)
            ReviewSuggestionArrowProbes(model: model)
            #endif
            ReviewSceneOverlay(model: model)
            ReviewSuggestionPlates(model: model)
            ReviewPlacementOverlay(model: model, showsBanner: !placesInPanel)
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
                // One layout that changes its direction, so turning the iPad keeps the same 3D view.
                // Two separate stacks made SwiftUI build a new RealityView on each turn, and the new
                // one stayed empty until something in the room changed (the owner's landscape picture).
                let stacked = geometry.size.width < Self.stackedLayoutMaximumWidth
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                // Task 85: on an iPhone the list under the model gets half the height, so a few
                // rows can be read without scrolling.
                let sceneShare: CGFloat = horizontalSizeClass == .compact ? 0.5 : 0.6
                layout {
                    // Portrait: the model gets the full width and most of the height.
                    scene
                        .frame(height: stacked ? geometry.size.height * sceneShare : nil)
                    Divider()
                    sidePanel
                        .frame(width: stacked ? nil : min(geometry.size.width * 0.34, Self.sidePanelMaximumWidth))
                }
            }
        }
        // While a placement form is open it shows the error itself.
        .alert(model.errorTitle, isPresented: Binding(get: { model.errorMessage != nil && model.placementForm == nil }, set: { if !$0 { model.errorMessage = nil; model.errorTitle = AlertTitles.changeNotSaved } })) {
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
        } else if placesInPanel, let session = model.placementSession {
            ReviewPlacementPanel(model: model, session: session)
        } else if let opening = model.selectedOpening {
            OpeningInspectorView(model: model, item: opening)
        } else if model.selection != nil {
            ReviewInspectorView(model: model)
        } else {
            switch segment {
            case .room: ReviewRoomPanel(model: model)
            case .samplers: ReviewSamplerListPanel(model: model)
            case .hvac: ReviewHVACListPanel(model: model)
            case .airflow: ReviewAirflowPanel(model: model, sensors: sensors)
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
                Label(model.scanCouldNotBeRead ? ReviewScreenText.scanNotRead : "No room scan yet", systemImage: "cube.transparent")
                    .font(.headline)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("review.noScanNote")
            }
            if model.isCategoryVisible("airflow") {
                // Task 27: UI tests read how much is drawn from the legend, never from pixels.
                #if DEBUG
                ReviewAirflowLegend(
                    showsTemperatureLine: model.hasSupply,
                    saysRoomNotEstimated: model.airflowEstimate?.roomNotEstimated == true,
                    drawnDescription: model.airflowDrawnDescription
                )
                #else
                ReviewAirflowLegend(showsTemperatureLine: model.hasSupply, saysRoomNotEstimated: model.airflowEstimate?.roomNotEstimated == true)
                #endif
            }
            // Shown over the model, so it is visible on every segment, and only while airflow is on.
            if model.airflowStatus == .failed {
                // For information: everything else in the review works. No sign (task 39).
                Text(ReviewAirflowText.failureNote)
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

/// Whether the airflow legend is folded, kept for the rest of the launch so it stays as the person left it.
/// It starts open the first time the Airflow legend is shown in a launch.
@MainActor
enum ReviewAirflowLegendMemory {
    /// Task 35: starts folded to the one line that it is an estimate, so it does not cover the
    /// room; a tap opens the rest.
    static var isFolded = true
}

struct ReviewAirflowLegend: View {
    /// Task 34: shown when the room has a supply, whose air may be warm or cool.
    var showsTemperatureLine = false
    /// Task 68: fewer than a third of the room could be estimated. One calm line instead of a field of marks.
    var saysRoomNotEstimated = false
    /// DEBUG only: what the scene draws, for UI tests. Never shown.
    var drawnDescription: String?
    @State private var isFolded = ReviewAirflowLegendMemory.isFolded

    var body: some View {
        // The chevron sits on the first line's baseline, next to "Estimated air movement", folded or not.
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            text
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("review.airflowLegend")
                .accessibilityValue(drawnDescription ?? "")
            // Folding keeps the line that this is an estimate on screen at all times.
            Button {
                isFolded.toggle()
                ReviewAirflowLegendMemory.isFolded = isFolded
            } label: {
                Image(systemName: isFolded ? "chevron.down" : "chevron.up")
                    .font(.callout.weight(.semibold))
                    .frame(width: 28)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isFolded ? "Show the whole legend" : "Fold the legend")
            .accessibilityIdentifier("review.airflowLegendFold")
        }
        .padding(10)
        .frame(maxWidth: 340, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Design D (review D, J32): folded, one line that says what it is; the fold keeps the rest.
    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(ReviewAirflowText.legend)
            } icon: {
                Image(systemName: "arrow.right")
                    .foregroundStyle(Color(RenderStyle.airflow))
            }
            if saysRoomNotEstimated {
                // Should know (task 39): one line in the normal text color, no box and no sign. Shown folded too.
                Text(ReviewAirflowText.roomNotEstimatedLine)
                    .accessibilityIdentifier("review.airflowRoomNotEstimated")
            }
            if !isFolded {
                // Task 74: a supply's jet that fades with distance, a return's dotted ring, and the room air called
                // mixed where no jet passes.
                ReviewAirflowLegendRow(text: ReviewAirflowText.airStreamLegend)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .stroke(Color(RenderStyle.airflow).opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [2, 2]))
                        .frame(width: 14, height: 14)
                        .frame(width: 24)
                    Text(ReviewAirflowText.returnDrawLegend)
                        .detailLine()
                }
                Text(ReviewAirflowText.roomAirMixedLegend)
                    .detailLine()
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().fill(Color.gray.opacity(0.6)).frame(width: 4, height: 4)
                        }
                    }
                    .frame(width: 24)
                    Text(ReviewAirflowText.notEstimatedLegend)
                        .detailLine()
                }
                Text(ReviewAirflowText.noLineLegend)
                    .detailLine()
                Text(ReviewAirflowText.estimateNotice)
                    .detailLine()
                    .accessibilityIdentifier("review.airflowEstimateNoticeLegend")
                if showsTemperatureLine {
                    Text(ReviewAirflowText.temperatureLegend)
                        .detailLine()
                }
            }
        }
    }
}

/// One legend line with a short sample of how it is drawn: a solid line that fades, as a supply's jet does.
private struct ReviewAirflowLegendRow: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 3))
                path.addLine(to: CGPoint(x: 24, y: 3))
            }
            .stroke(
                LinearGradient(colors: [Color(RenderStyle.airflow), Color(RenderStyle.airflow).opacity(0.15)], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 3, lineCap: .round)
            )
            .frame(width: 24, height: 6)
            Text(text)
                .detailLine()
        }
    }
}

/// The spec §54 "Show" menu: what is drawn. Airflow is switched on in the Airflow tab only (design D, J4).
private struct ReviewShowMenu: View {
    @Bindable var model: RoomReviewModel

    var body: some View {
        Menu {
            ForEach(ReviewLayer.showMenuLayers(hasCO2Sensors: !model.co2SensorSpots.isEmpty)) { layer in
                Toggle(layer.title, isOn: Binding(
                    get: { model.visibility.isVisible(layer) },
                    set: { model.visibility.set(layer, visible: $0) }
                ))
            }
            if model.showsChairsFaintNote {
                // Task 45: a plain line, so a faint chair does not look like a fault.
                Text(FurnitureLookRule.chairsFaintNote)
                    .accessibilityIdentifier("review.show.chairsFaintNote")
            }
        } label: {
            Label("Show", systemImage: "eye")
        }
        .accessibilityIdentifier("review.showMenu")
    }
}
