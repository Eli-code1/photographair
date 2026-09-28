import SwiftUI
import IndoorAirMapperCore

/// A room's actions and its metadata form (spec §48 to §52). Edits save on their own shortly
/// after the user stops typing (spec §94), so there is no Save button to forget.
struct RoomDetailView: View {
    let projectID: UUID
    let roomID: UUID

    private enum FullScreenFlow: String, Identifiable {
        case scan, annotate
        var id: String { rawValue }
    }

    /// Long enough to avoid a write per keystroke, short enough that a quick exit loses nothing.
    private static let saveDelay: Duration = .milliseconds(600)

    @Environment(AppEnvironment.self) private var environment
    /// Task 10: to tell "the room screen was left" from "another screen covers it".
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var values: RoomMetadataFormValues?
    @State private var saveTask: Task<Void, Never>?
    @State private var fullScreenFlow: FullScreenFlow?
    @State private var errorMessage: String?
    /// Task 10: true when the room was scanned but its room.usdz is not on disk.
    @State private var isModelFileMissing = false
    /// Task 10: what the verdict of today says about a scan of an older rule, nil for nothing.
    @State private var olderScanNote: String?
    /// Task 10: true while "Annotate in AR" gets the session ready, so a second tap does nothing.
    @State private var isPreparingToPlace = false
    /// Task 10: what the AR session note of the room screen needs from the room record.
    @State private var scanState: (status: ScanStatus, source: GeometrySource?) = (.notScanned, nil)

    var body: some View {
        Form {
            actionsSection
            if let values = Binding($values) {
                RoomMetadataFields(values: values)
            }
        }
        .navigationTitle(values?.name ?? "")
        .fullScreenCover(item: $fullScreenFlow, onDismiss: { Task { await load() } }) { flow in
            switch flow {
            case .scan: ScanFlowView(projectID: projectID, roomID: roomID)
            case .annotate: AnnotateView(projectID: projectID, roomID: roomID)
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onChange(of: values) { oldValue, _ in
            // The first assignment is the load itself, not a user edit.
            guard oldValue != nil else { return }
            scheduleSave()
        }
        // A debounced edit must not be lost if the app is backgrounded (or killed) before the delay
        // elapses (spec §94), so leaving .active flushes it immediately instead of waiting it out.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase != .active else { return }
            flushPendingSave()
        }
        .onDisappear {
            flushPendingSave()
            // Task 10: leaving the room ends its AR session, covering the room screen does not.
            RoomSessionController(environment: environment).handle(
                .roomScreenDisappeared(roomIsStillOnNavigationPath: router.path.contains(.room(projectID: projectID, roomID: roomID))),
                roomID: roomID
            )
        }
        .task {
            environment.diagnostics.currentProjectID = projectID
            environment.diagnostics.currentRoomID = roomID
            guard values == nil else { return }
            await load()
        }
    }

    private var actionsSection: some View {
        Section {
            if isModelFileMissing {
                Text(ScanRules.modelFileMissingNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("room.modelFileMissingNote")
            }
            // Task 10: whether samplers and vents can be placed in AR, and "End AR Session".
            RoomSessionRows(
                roomID: roomID,
                scanStatus: scanState.status,
                geometrySource: scanState.source,
                sessionHoldsThisRoom: environment.arSessionManager.activeRoomID == roomID,
                frameMessage: environment.arSessionManager.frameMessage,
                olderScanNote: environment.arSessionManager.hasPassedPositionCheck
                    && environment.arSessionManager.activeRoomID == roomID ? nil : olderScanNote,
                onEndSession: { RoomSessionController(environment: environment).handle(.endSessionTapped, roomID: roomID) }
            )
            Button("Scan Room", systemImage: "camera.viewfinder") { open(.scan) }
                .disabled(!environment.isLiDARSupported)
                .accessibilityIdentifier("room.scanButton")
            if !environment.isLiDARSupported {
                Text(ScanError.unsupportedDevice.localizedDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("room.unsupportedDeviceMessage")
            }
            Button("Annotate in AR", systemImage: "mappin.and.ellipse") { open(.annotate) }
                .accessibilityIdentifier("room.annotateButton")
            if environment.featureFlags.automaticHVACDetection {
                NavigationLink(value: AppRoute.hvacCandidates(projectID: projectID, roomID: roomID)) {
                    Label("HVAC Candidates", systemImage: "fan")
                }
                .accessibilityIdentifier("room.hvacCandidatesButton")
            }
            NavigationLink(value: AppRoute.review(projectID: projectID, roomID: roomID)) {
                Label("Review in 3D", systemImage: "cube")
            }
            .accessibilityIdentifier("room.reviewButton")
        }
        .font(.headline)
    }

    private func open(_ flow: FullScreenFlow) {
        flushPendingSave()
        guard flow == .annotate else {
            fullScreenFlow = flow
            return
        }
        // Task 10: the alignment lock is set before the annotation screen opens. The position
        // in the room is confirmed on the annotation screen, where the user sees the camera.
        guard !isPreparingToPlace else { return }
        isPreparingToPlace = true
        Task {
            await RoomSessionController(environment: environment)
                .prepareForPlacing(projectID: projectID, roomID: roomID, confirmingPosition: false)
            isPreparingToPlace = false
            fullScreenFlow = flow
        }
    }

    private func load() async {
        do {
            let room = try await environment.projectStore.loadRoom(projectID: projectID, roomID: roomID)
            values = RoomMetadataFormValues(room: room)
            scanState = (room.scanStatus, room.geometrySource)
            let store = environment.projectStore
            isModelFileMissing = ScanRules.isModelFileMissing(
                geometrySource: room.geometrySource,
                hasModelFile: await store.artifactURL(.usdz, projectID: projectID, roomID: roomID) != nil,
                storeKeepsFiles: await store.roomDirectoryURL(projectID: projectID, roomID: roomID) != nil
            )
            olderScanNote = await RoomSessionController(environment: environment).olderScanNote(projectID: projectID, roomID: roomID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            do {
                try await Task.sleep(for: Self.saveDelay)
            } catch {
                return
            }
            await save()
            // Only a save that ran to completion on its own clears this: a cancelled task returns
            // above without touching it, so it never clobbers a newer task that superseded it.
            saveTask = nil
        }
    }

    private func flushPendingSave() {
        guard let pending = saveTask else { return }
        pending.cancel()
        saveTask = nil
        Task { await save() }
    }

    /// Applies the form to the freshest stored record, so fields other screens own (scan status,
    /// geometry source) are never overwritten with a stale copy.
    private func save() async {
        guard let values else { return }
        let store = environment.projectStore
        do {
            let latest = try await store.loadRoom(projectID: projectID, roomID: roomID)
            guard let updated = RoomMetadataForm.updatedRoom(latest, with: values, now: Date()), updated != latest else { return }
            try await store.saveRoom(updated)
            environment.diagnostics.recordSave(succeeded: true, what: "room")
        } catch {
            AppLog.persistence.error("Room metadata save failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
            environment.diagnostics.recordSave(succeeded: false, what: "room")
        }
    }
}

private struct RoomMetadataFields: View {
    @Binding var values: RoomMetadataFormValues

    private var issues: [RoomMetadataIssue] { RoomMetadataForm.issues(for: values) }

    var body: some View {
        Section {
            TextField("Room name", text: $values.name)
            TextField("Room number", text: $values.roomNumber)
                .accessibilityIdentifier("room.roomNumberField")
            TextField("Building", text: $values.building)
            TextField("Floor", text: $values.floor)
        } header: {
            Text("Room")
        } footer: {
            if issues.contains(.nameRequired) {
                Text(RoomMetadataForm.message(for: .nameRequired)).foregroundStyle(.red)
            }
        }

        Section {
            statePicker("Door", selection: $values.doorState, options: OpeningState.allCases, title: RoomMetadataForm.title(for:))
            statePicker("Window", selection: $values.windowState, options: OpeningState.allCases, title: RoomMetadataForm.title(for:))
            statePicker("HVAC appears:", selection: $values.hvacOperatingState, options: HVACOperatingState.allCases, title: RoomMetadataForm.title(for:))
        } header: {
            Text("Conditions")
        } footer: {
            Text("Record what you observe. The iPad cannot tell whether the HVAC system is running.")
        }

        Section {
            LabeledContent("Approximate occupants") {
                TextField("Approximate occupants", text: $values.occupancyText, prompt: Text("24"))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Activity") {
                TextField("Activity", text: $values.activity, prompt: Text("Classroom / seated"))
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            Text("Occupancy")
        } footer: {
            if issues.contains(.occupancyNotAWholeNumber) {
                Text(RoomMetadataForm.message(for: .occupancyNotAWholeNumber)).foregroundStyle(.red)
            }
        }

        Section("Notes") {
            TextField("Notes", text: $values.notes, axis: .vertical)
                .lineLimit(3...8)
        }
    }

    private func statePicker<Option: Hashable>(_ label: String, selection: Binding<Option>, options: [Option], title: @escaping (Option) -> String) -> some View {
        LabeledContent(label) {
            Picker(label, selection: selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 480)
        }
    }
}
