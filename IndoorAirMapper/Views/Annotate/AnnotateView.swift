import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Live AR annotation of a room right after it was scanned (spec §18 to §25, §36, §39, §46).
/// Presented full screen, so it brings its own stack for sheets.
struct AnnotateView: View {
    static let notAvailableMessage = AppWords.cameraNotAvailable

    let projectID: UUID
    let roomID: UUID
    /// Task 53: "Scan Again" when the room was not found. The room screen opens the scan flow.
    /// Nil where no scan flow opens behind this screen.
    var onScanAgain: (() -> Void)?
    /// Task 89: the CO2 page opens this screen to place its sensor. The position comes back here
    /// and the screen closes; nil is the ordinary annotation screen.
    var placesCO2Sensor: ((CodableVector3) -> Void)?
    /// Build 75: placing the CO2 sensor can't happen on this visit. The sheet says so and the
    /// sensor counts as not placed.
    var cannotPlaceCO2Sensor: (() -> Void)?
    /// Task 120 (audit m6): Back to the Reading, the person's own choice: the sheet leaves its choice open.
    var wentBackToTheReading: (() -> Void)?
    /// Task 111: opened from the Room Scanned screen to place the CO2 sensor in the scan's own session. Closing goes
    /// back to that screen, and the session goes on (`SessionLifetimeEvent.co2PlacingClosedBackToTheScan`).
    var returnsToTheScan = false
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @State private var model: AnnotateModel?
    /// Task 53: true once it is known whether the room can be found again with its saved map.
    @State private var hasLookedForTheMap = false

    init(projectID: UUID, roomID: UUID, onScanAgain: (() -> Void)? = nil, placesCO2Sensor: ((CodableVector3) -> Void)? = nil, cannotPlaceCO2Sensor: (() -> Void)? = nil,
         wentBackToTheReading: (() -> Void)? = nil, returnsToTheScan: Bool = false) {
        self.projectID = projectID
        self.roomID = roomID
        self.onScanAgain = onScanAgain
        self.placesCO2Sensor = placesCO2Sensor
        self.cannotPlaceCO2Sensor = cannotPlaceCO2Sensor
        self.wentBackToTheReading = wentBackToTheReading
        self.returnsToTheScan = returnsToTheScan
    }

    #if DEBUG
    /// The device self test drives the same model the buttons drive.
    init(projectID: UUID, roomID: UUID, model: AnnotateModel) {
        self.projectID = projectID
        self.roomID = roomID
        _model = State(initialValue: model)
    }
    #endif

    var body: some View {
        Group {
            if let model, model.isRoomActive || model.isFindingRoom {
                AnnotateScreen(model: model, session: environment.arSessionManager, onClose: close, onOpenReview: openReview, onScanAgain: scanAgain)
            } else if model == nil, sessionHoldsRoom || !hasLookedForTheMap {
                waiting
            } else if let model, model.comesBack, model.isPreparing {
                waiting
            } else {
                notAvailable
            }
        }
        // Task 89: the CO2 sensor was placed, or the person cancelled: back to the CO2 page.
        .onChange(of: model?.co2SensorPlacementEnded) { _, ended in
            if ended == true { close() }
        }
        .task {
            environment.diagnostics.currentProjectID = projectID
            environment.diagnostics.currentRoomID = roomID
            if let model {
                await model.prepare()
                return
            }
            // Build 78: a camera screen closed a moment ago may still be taking the map, and would
            // end the session under this screen afterwards.
            await environment.arSessionManager.waitForCameraScreenClose()
            guard !Task.isCancelled else { return }
            // Task 53: a room whose session has ended is found again with its saved map.
            let mapIsThere = sessionHoldsRoom ? false : await canComeBack()
            // Task 111: opened from the Room Scanned screen, the scan's own session is the only way; it is never reset
            // for a come back from here.
            let comesBack = !sessionHoldsRoom && mapIsThere && !returnsToTheScan
            // Build 75: nothing to come back to, so there's no way to place the sensor.
            if !sessionHoldsRoom, !comesBack, let cannotPlaceCO2Sensor {
                AppLog.record("sensor", "co2 sensor can't be placed room=\(roomID.uuidString): no session and no map")
                cannotPlaceCO2Sensor()
                // This can run within the cover's own opening, and a close during that may be lost.
                try? await Task.sleep(for: .milliseconds(500))
                dismiss()
                return
            }
            hasLookedForTheMap = true
            guard sessionHoldsRoom || comesBack else { return }
            let current = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment, comesBack: comesBack)
            current.canScanFromHere = onScanAgain != nil
            current.returnsToTheScan = returnsToTheScan
            if let placesCO2Sensor {
                current.placesCO2Sensor = placesCO2Sensor
                current.cannotPlaceCO2Sensor = cannotPlaceCO2Sensor
                current.wentBackToTheReading = wentBackToTheReading
                current.mode = .placingCO2Sensor
            }
            model = current
            await current.prepare()
        }
    }

    private func canComeBack() async -> Bool {
        guard environment.isLiDARSupported, environment.featureFlags.worldMapPersistence else { return false }
        return await WorldMapFiles.read(store: environment.projectStore, projectID: projectID, roomID: roomID) != nil
    }

    private func scanAgain() {
        close()
        onScanAgain?()
    }

    /// Through the same frame source the screen's model uses, so the room check has one place.
    private var sessionHoldsRoom: Bool {
        SessionManagerFrameSource(environment: environment).holdsRoom(roomID)
    }

    /// Task 120 (audit m15): while the screen waits for the last camera screen to close (up to 5 s), Close is there
    /// from the first moment.
    private var waiting: some View {
        VStack(spacing: 16) {
            ProgressView()
            Button("Close") { close() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("annotate.waitingClose")
        }
    }

    /// The session holds no scan of this room (for example after a restart), so positions from
    /// the camera would not be in the room's coordinate frame (docs/AR-SESSION-RULES.md).
    private var notAvailable: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(AppWords.cameraScreenTitle, systemImage: "camera.viewfinder")
            } description: {
                // Review m7 of task 120: a room whose saved map couldn't be opened says so; one with none says that.
                Text(AppWords.cameraNotAvailable(triedTheSavedMap: model?.comesBack == true))
                    .accessibilityIdentifier("annotate.notAvailable")
            } actions: {
                Button("Close") {
                    // Audit ANNO-9: the model's tasks end with this screen too. Review of task 95, Low 6: and the close
                    // is reported (`.annotationClosed`, AR-SESSION-RULES rule 2); the rules leave a session that
                    // holds another room alone.
                    close()
                }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("annotate.close")
            }
        }
    }

    /// Task 73: the camera runs only while a camera screen shows. The screen reports its close,
    /// and `SessionLifetimeRules` ends the session of the room (the camera stops). The next
    /// opening comes back with the map saved with the scan. All of it is `AnnotateScreenClose`,
    /// which a unit test runs (audit TEST-4, ANNO-10).
    private func close() {
        AnnotateScreenClose.close(
            model: model, controller: RoomSessionController(environment: environment), projectID: projectID, roomID: roomID,
            event: returnsToTheScan ? .co2PlacingClosedBackToTheScan : .annotationClosed
        ) { dismiss() }
    }

    /// Closes annotation and opens the room's 3D review through the app's navigation path.
    private func openReview() {
        close()
        router.path.append(.review(projectID: projectID, roomID: roomID))
    }
}

struct AnnotateScreen: View {
    @Bindable var model: AnnotateModel
    let session: ARSessionManager
    let onClose: () -> Void
    let onOpenReview: () -> Void
    /// Task 53: "Scan Again" when the room was not found.
    var onScanAgain: () -> Void = {}
    /// False only in the DEBUG form harness: the simulator has no camera for the AR view.
    var showsCamera = true
    @State private var presentedSheet: AnnotateModel.Sheet?
    /// Task 141: VoiceOver or Switch Control is on (review 1, m6: watched, not read once).
    @State private var assistiveTechRuns = AnnotateScreen.assistiveTechIsRunning

    static var assistiveTechIsRunning: Bool { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning }

    var body: some View {
        #if DEBUG
        let _ = AnnotateRedrawCount.tick("screen")
        #endif
        ZStack {
            if showsCamera {
                AnnotateARView(
                    model: model,
                    session: session.session,
                    markerRevision: model.markerRevision,
                    mode: model.mode,
                    measurement: model.measurement,
                    sheet: model.sheet,
                    showsMarkers: model.framePresentation.showsMarkers,
                    showsSensorZones: model.mode == .placingCO2Sensor && model.sensorZones != nil,
                    cornerMarks: model.cornerTapMarks
                )
                .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }
            // Task 141: the camera's actions for VoiceOver and Switch Control (no tap on a point needed).
            AnnotateCameraAccessibilityLayer(model: model)
            // Task 137: while the camera picture is still black. Not with the spinner of preparing or saving.
            CameraLoadingSpinner(shows: model.cameraPictureLoading.showsSpinner && !(model.isPreparing || model.isSaving))

            if model.showsHighlights {
                AnnotateHighlightLayer(model: model)
            }
            if model.mode == .reviewingOutline {
                // Drawn only while the markers are: an outline in the wrong place looks right
                // and is not (review A, M4). Its buttons stay, so the review can be left.
                if model.framePresentation.showsMarkers {
                    VentOutlineOverlay(model: model)
                }
            } else if model.mode == .placingCO2Sensor {
                // Task b89: green with a checkmark for a good spot (task b91: or the best spot in the room), amber
                // with what to move from, and one short line. Task 104: the guide's arrow at the screen's edge, shown
                // only while the iPad's place is confirmed (rule 11), as everything drawn in the room, and (review m6)
                // only while placing is allowed, when the guide follows the iPad, so it never stands still as they turn.
                if model.framePresentation.showsMarkers, model.canPlace, let guide = model.co2Guide {
                    CO2GuideArrowLayer(guide: guide)
                }
                let aim = model.framePresentation.showsMarkers ? model.sensorAim : nil
                // Task 119 (audit S7): a small dot while the sensor stands at the aim.
                SensorAimMarker(aim: aim, showsLine: aim.map(CO2GuidePhase.showsLine) ?? true, isPlaced: model.co2Guide?.isPlaced == true,
                                stepsBack: model.co2Guide?.sensorStandsAtTheAim == true)
            // Review of task 147: no cross while "Which sampler is it?" asks, since nothing is aimed at yet.
            } else if (model.mode != .idle && model.mode != .choosingSamplerType) || model.showsCornerAim(assistiveTechRuns: assistiveTechRuns) {
                AnnotateReticle()
            }

            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    // Task 120 (audit m3): while the CO2 sensor's panel shows, its Cancel closes the screen. Kept in
                    // its place, so the banner doesn't move.
                    if model.showsDoneAndCounts {
                        Button("Done", action: onClose)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("annotate.done")
                    } else {
                        Button("Done") {}
                            .buttonStyle(.borderedProminent)
                            .hidden()
                    }
                    Spacer()
                    VStack(spacing: 8) {
                        if model.showsCornerBanner, let corners = model.cornerLineUp {
                            CornerLineUpBanner(
                                phase: corners.phase, onTapCornersAgain: model.lineUpByCorners,
                                onFindTheRoom: { Task { await model.findTheRoomAgain() } }, onOpenReview: onOpenReview,
                                placingCO2Sensor: model.mode == .placingCO2Sensor, onBackToTheReading: model.goBackToTheReading,
                                lightLine: model.showsLightSuggestion ? DimLightWatch.text : nil
                            )
                        } else if model.isFindingRoom, let finding = model.roomFinding {
                            RoomFindingBanner(
                                finding: finding, line: model.findingLine, buttons: model.findingButtons,
                                onKeepLooking: model.keepLooking, onOpenReview: onOpenReview, onScanAgain: onScanAgain,
                                onBackToTheReading: model.goBackToTheReading,
                                offersCorners: model.offersCornerLineUp, onLineUpByCorners: model.lineUpByCorners,
                                lightLine: model.showsLightSuggestion ? DimLightWatch.text : nil
                            )
                        } else {
                            AnnotateStatusBanner(model: model, onOpenReview: onOpenReview, onScanAgain: onScanAgain)
                            if model.showsDoneAndCounts {
                                AnnotateSaveStatus(model: model)
                            }
                        }
                    }
                    Spacer()
                }
                Spacer()
                // Pictures of what may be a vent are saved here too, and photos. Not while the room
                // is being found: detection starts after that.
                if !model.isFindingRoom {
                    ScanPrivacyLine()
                }
                // Task 131: the test walk of a dev copy, with its switch on: the step line, Mark Corner, the questions.
                if let walk = model.testWalk {
                    TestWalkCard(walk: walk, canMarkCorner: model.canPlace, onMarkCorner: model.markTestWalkCorner,
                                 onGreen: { model.answerTestWalk($0) }, onSensor: { model.answerTestWalk($0) })
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { model.testWalkCardTopPoints = Float($0) }
                }
                AnnotateSelectionPanel(model: model)
                if model.isFindingRoom {
                    // Task 53: nothing to place yet. The camera and the one line are all.
                    EmptyView()
                } else if model.mode == .reviewingOutline {
                    // Calm: the outline, its size, and two buttons.
                    VentOutlineButtons(model: model)
                } else {
                    AnnotateModePanel(model: model)
                    if model.showsTools {
                        AnnotateToolbar(model: model)
                    }
                }
            }
            .padding()

            if model.isPreparing || model.isSaving {
                ProgressView()
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        // Task 66: the screen opens with the group "Marked during the scan" once the vents can be
        // placed, so what was tapped during the scan is typed first.
        .onChange(of: model.framePresentation.showsMarkers, initial: true) { _, shows in
            if shows { model.openMarkedGroupIfNeeded() }
        }
        // Review 1 of task 141, m6: the corner "+" follows VoiceOver and Switch Control turned on or off mid-screen.
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            assistiveTechRuns = Self.assistiveTechIsRunning
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.switchControlStatusDidChangeNotification)) { _ in
            assistiveTechRuns = Self.assistiveTechIsRunning
        }
        .confirmationDialog(AppWords.addVentTitle, isPresented: $model.isChoosingHVACType, titleVisibility: .visible) {
            hvacTypeButtons(model: model)
            Button("Cancel", role: .cancel) {}
        }
        // Audit ANNO-8: the title fits the message (a move that was saved isn't "Not Placed").
        .alert(model.alert?.title ?? AppWords.notPlacedTitle, isPresented: isShowingMessage) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
        .sheet(item: $model.sheet, onDismiss: sheetDismissed) { sheet in
            sheetContent(sheet)
                .onAppear { presentedSheet = sheet }
        }
    }

    private var isShowingMessage: Binding<Bool> {
        Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })
    }

    @ViewBuilder
    private func sheetContent(_ sheet: AnnotateModel.Sheet) -> some View {
        switch sheet {
        case .samplerForm:
            SamplerPlacementForm(model: model)
        case .hvacForm:
            HVACPlacementForm(model: model)
        case .photoForm:
            PhotoForm(model: model)
        case .editSampler:
            if case .sampler(let sampler) = model.selected {
                SamplerEditSheet(
                    sampler: sampler,
                    otherSamplerIDs: model.annotations.samplers.filter { $0.id != sampler.id }.map(\.samplerID)
                ) { values, originalValues, position in
                    await model.saveSamplerEdit(id: sampler.id, values: values, originalValues: originalValues, position: position)
                }
                .safeAreaInset(edge: .top) { FormSaveFailureLine(text: model.formRefusal) }
            }
        case .editHVAC:
            if case .hvac(let hvac) = model.selected {
                HVACEditSheet(hvac: hvac) { form, position in
                    await model.saveHVACEdit(id: hvac.id, form: form, position: position)
                }
                .safeAreaInset(edge: .top) { FormSaveFailureLine(text: model.formRefusal) }
            }
        case .hvacCandidates:
            candidateReview()
        case .markedCandidate:
            if let row = model.markedRow, let review = model.candidateReview {
                HVACCandidateConfirmSheet(
                    row: row,
                    isSaving: review.savingCandidateID != nil,
                    errorMessage: review.errorMessage,
                    suggestionState: review.suggestionState(for: row.id),
                    picture: review.pictures[row.id],
                    onSave: { type, answer, direction, shown in
                        review.errorMessage = nil
                        Task {
                            if await model.confirmMarked(type: type, airAnswer: answer, direction: direction, shown: shown) { model.sheet = nil }
                        }
                    },
                    onReject: {
                        // Audit ANNO-7: "Not a Vent" in the sheet rejects it, as the same button of the list does,
                        // so the outline isn't drawn again and the answer is kept. The mark is taken back once the
                        // sheet has closed (`sheetDismissed`), so the sheet keeps its row while it slides out.
                        Task {
                            if await review.reject(row) { model.sheet = nil }
                        }
                    }
                )
            }
        }
    }

    /// The only place the candidate review is presented. It gets this screen's editor, so the
    /// room has one editor while both are open (spec §94).
    private func candidateReview() -> some View {
        NavigationStack {
            HVACCandidateReviewView(
                projectID: model.projectID,
                roomID: model.roomID,
                editor: model.editor,
                onAddManually: { model.beginManualHVACPlacement() },
                confirmGate: model.candidateConfirmGate
            )
        }
    }

    private func sheetDismissed() {
        let dismissed = presentedSheet
        presentedSheet = nil
        Task { await model.sheetDismissed(dismissed) }
    }
}

/// Review A, I1: the highlights read the camera of the view, which changes at every frame of a
/// hand-held iPad. Read here, in a view of their own, only they are drawn again, not the screen.
private struct AnnotateHighlightLayer: View {
    let model: AnnotateModel

    var body: some View {
        VentHighlightOverlay(highlights: model.highlights) { id in Task { await model.tapHighlight(id) } }
    }
}
