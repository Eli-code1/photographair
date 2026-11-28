import SwiftUI
import IndoorAirMapperCore

/// One project and its rooms (spec §11).
struct ProjectDetailView: View {
    let projectID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(AppRouter.self) private var router
    @State private var project: Project?
    @State private var rooms: [RoomSummary] = []
    /// Audit STORE-7: rooms left out of the list because their room.json couldn't be read.
    @State private var unreadableRooms = 0
    /// Build 75: the rooms of this project with a reading nobody has stopped yet.
    @State private var roomsReading: Set<UUID> = []
    @State private var isAskingForRoomName = false
    @State private var newRoomName = ""
    @State private var errorMessage: String?
    /// Design E (review D, N1): the alert's title says what failed.
    @State private var errorTitle = AlertTitles.projectNotLoaded
    /// Task 66: the room whose scan was opened from this screen; its room screen follows the scan.
    @State private var scanning: ScanTarget?
    @State private var scannedRoomID: UUID?

    private struct ScanTarget: Identifiable {
        let roomID: UUID
        var id: UUID { roomID }
    }

    /// Task b114: the room whose Check Pictures opened from the line at the top.
    private struct CheckTarget: Identifiable {
        let roomID: UUID
        let directory: URL
        var id: UUID { roomID }
    }
    @State private var checking: CheckTarget?
    /// Task 88: the folder of the room the line names, and where its pictures stand with their checks.
    @State private var firstWaitingDirectory: URL?
    @State private var firstRoomChecks: PictureCheckReadiness.State?

    /// Task b114: the rooms of this project with pictures that wait for a check, while this iPad sends to the lab.
    private var roomsWaiting: [PictureCheckReminder.Room] {
        environment.picturesWaiting.rooms(ofProject: projectID, sendsToLab: environment.syncEngine.sendsToLab)
    }

    var body: some View {
        List {
            if let project {
                Section {
                    // Build 79 (status audit row 12): what was typed, as stacked lines at the top like a
                    // Calendar event's header: no labels, no values pushed to the right, no row.
                    // Task 123 (the owner, 2026-11-27): every day the project was worked on, "November 24-27, 2026",
                    // which VoiceOver reads as "November 24 to 27, 2026".
                    let days = ProjectWorkedDays.project(project, rooms: rooms.map(\.workedDays))
                    let lines = ProjectScreenText.summaryLines(
                        site: project.site,
                        investigator: project.investigator,
                        date: ProjectWorkedDays.text(days)
                    )
                    let spokenLines = ProjectScreenText.summaryLines(
                        site: project.site,
                        investigator: project.investigator,
                        date: ProjectWorkedDays.spokenText(days)
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .accessibilityLabel(spokenLines.indices.contains(index) ? spokenLines[index] : line)
                                .font(index == 0 && lines.count > 1 ? .title3.weight(.semibold) : .body)
                                .foregroundStyle(index == 0 && lines.count > 1 ? Color.primary : Color.secondary)
                        }
                        if let notes = project.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(notes)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("project.summary")
                    .plainLine()
                    // Task b114 (the owner, 2026-11-20: "I forgot to check pictures"): opening the project is a moment the
                    // person is already in, so one calm line says which room's pictures wait, with Check Pictures right
                    // under it. In the summary's section, so no wide gap of a section of its own sits above it.
                    if let line = PictureCheckReminder.projectLine(rooms: roomsWaiting), let first = roomsWaiting.first {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(line)
                                .accessibilityIdentifier("project.picturesWaiting")
                            // Build 92 (the owner: optional, and plain what is tappable): a small grey outlined button,
                            // secondary, with the icon of the room screen's row.
                            // Task 88: a small line beside it while the iPad checks the pictures. Task 102: usable then
                            // too; Review Pictures gives the checks 5 more seconds.
                            HStack(spacing: 12) {
                                Button(PictureCheckReminder.button, systemImage: "person.crop.rectangle.badge.xmark") {
                                    Task { await openCheck(of: first) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!(firstRoomChecks?.opens ?? false))
                                .pictureCheckTestValue(firstRoomChecks)
                                .accessibilityIdentifier("project.checkPictures")
                                PictureCheckReadinessLine(state: firstRoomChecks, prefix: "project")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .plainLine()
                    }
                }
            }
            Section {
                if rooms.isEmpty {
                    Text(ProjectScreenText.noRoomsYet)
                        .foregroundStyle(.secondary)
                        .plainLine()
                }
                ForEach(rooms) { summary in
                    RoomRow(summary: summary, projectID: projectID, isReading: roomsReading.contains(summary.id), canScan: environment.isLiDARSupported) {
                        scanning = ScanTarget(roomID: summary.id)
                    }
                }
            } header: {
                // Design batch E (review D, D2): a normal section header.
                Text(ProjectScreenText.roomsHeader)
            } footer: {
                // Audit STORE-7: a room that couldn't be read is said, not quietly gone.
                if let line = ProjectScreenText.unreadableRoomsLine(count: unreadableRooms) {
                    Text(line)
                        .accessibilityIdentifier("project.unreadableRooms")
                }
            }
        }
        .accessibilityIdentifier("project.roomsList")
        .task(id: roomsWaiting.first?.roomID) {
            guard let first = roomsWaiting.first else {
                firstWaitingDirectory = nil
                return
            }
            firstWaitingDirectory = await environment.picturesWaiting.directory(projectID: projectID, roomID: first.roomID)
        }
        .watchesPictureChecks(ofRoomAt: firstWaitingDirectory, refresh: roomsWaiting.first?.waiting ?? 0, state: $firstRoomChecks)
        // Task 66: "Scan Room" straight from this screen; the room screen follows, where the next
        // step is the big button.
        .fullScreenCover(item: $scanning, onDismiss: {
            if let roomID = scannedRoomID {
                scannedRoomID = nil
                router.path.append(.room(projectID: projectID, roomID: roomID))
            }
            Task {
                await load()
                await environment.picturesWaiting.refresh(projectID: projectID)
            }
        }) { target in
            // Task 139: the room the scan went into opens, the new one after "Scan as New Room".
            ScanFlowView(projectID: projectID, roomID: target.roomID, onLanding: { scannedRoomID = $0 })
        }
        .sheet(item: $checking) { target in
            PictureReviewView(directory: target.directory, sendingToLab: environment.syncEngine.sendsToLab) {
                environment.syncEngine.roomChanged()
                Task { await environment.picturesWaiting.refresh(projectID: projectID) }
            }
            // Page size, as on the room screen.
            .presentationSizing(.page)
        }
        .onChange(of: scanning?.roomID) { _, roomID in
            if let roomID { scannedRoomID = roomID }
        }
        .navigationTitle(project?.name ?? "")
        // Design batch E (review D, D6, D8): Add Room and Export in the toolbar. The iPadOS 26
        // toolbar shows only the icon of a Label, so icon and title are laid out by hand.
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    newRoomName = ""
                    isAskingForRoomName = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .accessibilityHidden(true)
                        Text(ProjectScreenText.addRoom)
                    }
                }
                .accessibilityIdentifier("project.addRoomButton")
                NavigationLink(value: AppRoute.export(projectID: projectID)) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .accessibilityHidden(true)
                        Text(ProjectScreenText.export)
                    }
                }
                .accessibilityIdentifier("project.exportButton")
            }
        }
        .alert("New Room", isPresented: $isAskingForRoomName) {
            // D7: the example is the placeholder; no sentence under the title.
            TextField(ProjectScreenText.newRoomPlaceholder, text: $newRoomName)
                .accessibilityIdentifier("project.newRoomNameField")
            Button("Create") { Task { await createRoom() } }
                .disabled(newRoomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert(errorTitle, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .refreshable { await load() }
        .task {
            environment.diagnostics.currentProjectID = projectID
            await load()
        }
        // Back from a room: a reading may have started or stopped there, and pictures may have been checked or made.
        .onAppear {
            Task {
                await loadRoomsReading()
                await environment.picturesWaiting.refresh(projectID: projectID)
            }
        }
    }

    /// Task b114: Check Pictures of the first room in the line, here on the project screen.
    private func openCheck(of room: PictureCheckReminder.Room) async {
        guard let directory = await environment.picturesWaiting.directory(projectID: projectID, roomID: room.roomID) else { return }
        checking = CheckTarget(roomID: room.roomID, directory: directory)
    }

    private func load() async {
        do {
            project = try await environment.projectStore.loadProject(id: projectID)
            let listing = try await environment.projectStore.roomListing(projectID: projectID)
            rooms = listing.rooms
            unreadableRooms = listing.unreadable
        } catch {
            errorTitle = AlertTitles.projectNotLoaded
            errorMessage = error.localizedDescription
        }
        await loadRoomsReading()
    }

    /// Build 75: a reading nobody stopped shows on its room's row, so it isn't forgotten.
    private func loadRoomsReading() async {
        // Build 84: a reading past its last safe date has stopped, so its room no longer shows as reading.
        let engine = environment.syncEngine
        await CO2LimitSweep.run(store: environment.projectStore, when: "the project opened") { engine.roomChanged() }
        let running = await CO2RunningReadings.ofProject(projectID, store: environment.projectStore, kept: RoomSensorModel.keptSessions)
        roomsReading = Set(running.map(\.roomID))
    }

    private func createRoom() async {
        do {
            let room = try await environment.projectStore.createRoom(projectID: projectID, name: newRoomName)
            await load()
            // Task 66: the room was named to be scanned, so the scan opens at once where it can.
            if environment.isLiDARSupported {
                scanning = ScanTarget(roomID: room.id)
            } else {
                router.path.append(.room(projectID: projectID, roomID: room.id))
            }
        } catch {
            errorTitle = AlertTitles.roomNotCreated
            errorMessage = error.localizedDescription
        }
    }
}

/// Design batch E (review D, D3 to D5): the name and one line, "Scanned, 2 samplers, 3 vents";
/// no "View Room" (the row is the link); a room not yet scanned offers a bordered Scan Room, so
/// only the room screen has the filled button.
private struct RoomRow: View {
    let summary: RoomSummary
    let projectID: UUID
    var isReading = false
    var canScan = true
    var onScan: () -> Void = {}

    private var scanAction: String? { RoomFirstButtonRule.projectRowAction(scanStatus: summary.room.scanStatus) }

    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(spacing: 16) {
            if let scanAction {
                // Task b80 (item 8): the chevron is the last thing in the row, after Scan Room, as in every
                // Apple list. A NavigationLink draws its own at its end, before the button, so the row is a
                // button that opens the room with the chevron drawn after Scan Room.
                Button {
                    router.path.append(.room(projectID: projectID, roomID: summary.id))
                } label: {
                    roomText
                        .foregroundStyle(Color.primary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("project.viewRoom.\(summary.room.name)")
                // Task 66: a room not yet scanned offers its scan directly.
                // Polish pass 2026-11-16: one line on an iPhone too (it broke into "Scan" over "Room"). The icon and
                // title are laid out by hand, since a Label held to its own width showed only its icon.
                Button(action: onScan) {
                    HStack(spacing: 6) {
                        Image(systemName: "camera.viewfinder")
                            .accessibilityHidden(true)
                        Text(scanAction)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                    .disabled(!canScan)
                    .accessibilityIdentifier("project.scanRoom.\(summary.room.name)")
                RowChevron()
            } else {
                NavigationLink(value: AppRoute.room(projectID: projectID, roomID: summary.id)) {
                    roomText
                }
                .accessibilityIdentifier("project.viewRoom.\(summary.room.name)")
            }
        }
        // The list draws a row's divider from its leading text; with the Scan Room button last in
        // the row it picked the button's label, so the line ran only under the button.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// Task b80 (item 8): a body title, as every other row title, and the grey lines under it.
    private var roomText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.room.name)
            Text(RoomCardFormatter.rowLine(scanStatus: summary.room.scanStatus, samplerCount: summary.samplerCount, ventCount: summary.hvacCount))
                .detailLine()
            if isReading {
                Text(CO2SessionText.projectRowReadingNow)
                    .detailLine()
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
