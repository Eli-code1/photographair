import SwiftUI
import IndoorAirMapperCore

/// First screen (spec §10): one card per project, newest first.
struct ProjectsListView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var summaries: [ProjectSummary] = []
    @State private var hasLoaded = false
    @State private var isShowingNewProject = false
    @State private var pendingDeletion: ProjectSummary?
    @State private var errorMessage: String?
    @State private var newInBuildLine: String?
    @Environment(AppRouter.self) private var router

    var body: some View {
        List {
            Section {
                ForEach(summaries) { summary in
                    NavigationLink(value: AppRoute.project(summary.id)) {
                        ProjectCardView(summary: summary)
                    }
                    .accessibilityIdentifier("projects.card.\(summary.project.name)")
                    .swipeActions {
                        Button("Delete", systemImage: "trash") { pendingDeletion = summary }
                            .tint(.red)
                    }
                }
            } header: {
                Text("Projects")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .textCase(nil)
            }
        }
        .accessibilityIdentifier("projects.list")
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                // Task 69: one plain line on the first launch of a new build.
                if let line = newInBuildLine {
                    Button {
                        newInBuildLine = nil
                        router.path.append(.settings)
                        router.path.append(.releaseNotes)
                    } label: {
                        Text(line)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.thinMaterial)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("projects.newInBuild")
                }
                if let storageWarning = environment.storageWarning {
                    Text(storageWarning)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(Color.red)
                        .accessibilityIdentifier("projects.storageWarning")
                }
                if let notice = DeviceSupportNotice.notice(scannerAvailable: environment.isLiDARSupported) {
                    NoScannerNoticeView(notice: notice)
                }
            }
        }
        .overlay {
            if hasLoaded && summaries.isEmpty {
                ContentUnavailableView {
                    Label("No Projects Yet", systemImage: "square.stack.3d.up")
                } description: {
                    VStack(spacing: 8) {
                        Text("Create a project for each site you document, then scan its rooms.")
                        Text(SettingsView.privacyText)
                            .font(.footnote)
                            .accessibilityIdentifier("projects.emptyState.privacyText")
                    }
                } actions: {
                    Button("New Project", systemImage: "plus") { isShowingNewProject = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("projects.emptyState.newProjectButton")
                }
            }
        }
        .navigationTitle(AppIdentity.name)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: AppRoute.settings) {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("projects.settingsButton")
            }
            ToolbarItem(placement: .primaryAction) {
                // Icon and title both, because a bare "+" is easy to miss. The iPadOS 26 toolbar
                // shows only the icon of a Label, so the two are laid out by hand.
                Button { isShowingNewProject = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("New Project")
                    }
                }
                .accessibilityIdentifier("projects.newProjectButton")
            }
        }
        .sheet(isPresented: $isShowingNewProject, onDismiss: { Task { await load() } }) {
            NewProjectView()
        }
        .confirmationDialog(
            "Delete \(pendingDeletion?.project.name ?? "project")?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { summary in
            Button("Delete Project", role: .destructive) {
                Task { await delete(summary) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the project, its rooms, and their photos from this iPad. It cannot be undone.")
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .refreshable { await load() }
        .task {
            checkNewInBuild()
            await load()
        }
    }

    private func checkNewInBuild() {
        let defaults = UserDefaults.standard
        guard let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String).flatMap(Int.init) else { return }
        let lastSeen = ReleaseNotesRule.lastSeenBuild(in: defaults)
        if ReleaseNotesRule.showsNewInBuild(lastSeen: lastSeen, current: build) {
            newInBuildLine = ReleaseNotesView.load()?.newInBuildLine(forBuild: build)
        }
        if lastSeen != build { ReleaseNotesRule.recordSeen(build: build, in: defaults) }
    }

    private func load() async {
        do {
            summaries = try await environment.projectStore.listProjects()
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }

    private func delete(_ summary: ProjectSummary) async {
        do {
            try await environment.projectStore.deleteProject(id: summary.id)
        } catch {
            errorMessage = error.localizedDescription
        }
        await load()
    }
}

private struct ProjectCardView: View {
    let summary: ProjectSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.project.name)
                .font(.headline)
            Text(summary.project.date, format: .dateTime.year().month(.wide).day())
                .foregroundStyle(.secondary)
            Text(ProjectCardFormatter.subtitle(for: summary))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
