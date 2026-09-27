import SwiftUI
import IndoorAirMapperCore

/// One project and its rooms (spec §11).
struct ProjectDetailView: View {
    let projectID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(AppRouter.self) private var router
    @State private var project: Project?
    @State private var rooms: [RoomSummary] = []
    @State private var isAskingForRoomName = false
    @State private var newRoomName = ""
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let project {
                Section {
                    if let site = project.site { LabeledContent("Building or site", value: site) }
                    if let investigator = project.investigator { LabeledContent("Investigator", value: investigator) }
                    LabeledContent("Date") { Text(project.date, format: .dateTime.year().month(.wide).day()) }
                    if let notes = project.notes { Text(notes).foregroundStyle(.secondary) }
                }
            }
            Section {
                if rooms.isEmpty {
                    Text("No rooms yet. Scan a room to get started.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rooms) { summary in
                    RoomRow(summary: summary, projectID: projectID)
                }
            } header: {
                Text("Rooms")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .textCase(nil)
            }
            Section {
                Button("Scan Another Room", systemImage: "plus.viewfinder") {
                    newRoomName = ""
                    isAskingForRoomName = true
                }
                .accessibilityIdentifier("project.addRoomButton")
                NavigationLink(value: AppRoute.export(projectID: projectID)) {
                    Label("Export Project", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("project.exportButton")
            }
            .font(.headline)
        }
        .accessibilityIdentifier("project.roomsList")
        .navigationTitle(project?.name ?? "")
        .alert("New Room", isPresented: $isAskingForRoomName) {
            TextField("Room name", text: $newRoomName)
                .accessibilityIdentifier("project.newRoomNameField")
            Button("Create") { Task { await createRoom() } }
                .disabled(newRoomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Name the room you are about to scan, for example Room 214.")
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .refreshable { await load() }
        .task {
            environment.diagnostics.currentProjectID = projectID
            await load()
        }
    }

    private func load() async {
        do {
            project = try await environment.projectStore.loadProject(id: projectID)
            rooms = try await environment.projectStore.roomSummaries(projectID: projectID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createRoom() async {
        do {
            let room = try await environment.projectStore.createRoom(projectID: projectID, name: newRoomName)
            await load()
            router.path.append(.room(projectID: projectID, roomID: room.id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RoomRow: View {
    let summary: RoomSummary
    let projectID: UUID

    var body: some View {
        NavigationLink(value: AppRoute.room(projectID: projectID, roomID: summary.id)) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.room.name)
                        .font(.headline)
                    Text(RoomCardFormatter.scanStatus(summary.room.scanStatus))
                        .foregroundStyle(summary.room.scanStatus == .complete ? .green : .secondary)
                    Text(RoomCardFormatter.samplerCount(summary.samplerCount))
                        .foregroundStyle(.secondary)
                    Text(RoomCardFormatter.hvacCount(summary.hvacCount))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("View Room")
                    .font(.headline)
                    .foregroundStyle(.tint)
            }
            .padding(.vertical, 6)
        }
        .accessibilityIdentifier("project.viewRoom.\(summary.room.name)")
    }
}
