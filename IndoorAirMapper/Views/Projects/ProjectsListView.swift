import SwiftUI
import IndoorAirMapperCore

/// First screen (spec §10): one card per project, newest first.
struct ProjectsListView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var summaries: [ProjectSummary] = []
    /// Audit STORE-7: projects left out of the list because their file couldn't be read.
    @State private var unreadable = 0
    @State private var hasLoaded = false
    @State private var isShowingNewProject = false
    @State private var pendingDeletion: ProjectSummary?
    @State private var errorMessage: String?
    /// Design E (review D, A10): the alert's title says what failed.
    @State private var errorTitle = AlertTitles.projectsNotLoaded
    @State private var whatsNew: WhatsNewContent?

    var body: some View {
        List {
            // Build 79: a calm line at the top, on the screen's background (`AppMessage.projectsStorageNotOpened`,
            // should know), in the body color with a grey storage mark, like the other status lines, and no red bar.
            if let storageWarning = environment.storageWarning {
                Section {
                    // Task b80: the app's one status line, in body like every other line here.
                    StatusLine(mark: .symbol("externaldrive", .secondary), headline: storageWarning, identifier: "projects.storageWarning")
                        .plainLine()
                }
            }
            // Design E (review D, A2): no "Projects" header under the "Projects" title.
            Section {
                ForEach(summaries) { summary in
                    NavigationLink(value: AppRoute.project(summary.id)) {
                        ProjectCardView(summary: summary)
                    }
                    .accessibilityIdentifier("projects.card.\(summary.project.name)")
                    .swipeActions {
                        Button(ProjectScreenText.swipeDelete, systemImage: "trash") { pendingDeletion = summary }
                            .tint(.red)
                    }
                }
            } footer: {
                // Review of task 98: the footer is there only when it has a line, so a LiDAR iPad with every project
                // readable gets no gap under the list, as before.
                let unreadableLine = ProjectScreenText.unreadableProjectsLine(count: unreadable)
                let notice = DeviceSupportNotice.notice(scannerAvailable: environment.isLiDARSupported)
                if hasLoaded, !summaries.isEmpty, unreadableLine != nil || notice != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        // Audit STORE-7: a project that couldn't be read is said, not quietly gone.
                        if let unreadableLine {
                            Text(unreadableLine)
                                .accessibilityIdentifier("projects.unreadable")
                        }
                        // A3: one quiet line under the list on an iPad without the scanner.
                        if let notice {
                            NoScannerNoticeView(notice: notice)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
        .accessibilityIdentifier("projects.list")
        .overlay {
            if hasLoaded && summaries.isEmpty {
                ContentUnavailableView {
                    Label(ProjectScreenText.noProjectsTitle, systemImage: "square.stack.3d.up")
                } description: {
                    // A9: the privacy sentence is in Settings, About. A3: the quiet line here too.
                    VStack(spacing: 12) {
                        Text(ProjectScreenText.noProjectsLine)
                        if let line = ProjectScreenText.unreadableProjectsLine(count: unreadable) {
                            Text(line)
                                .accessibilityIdentifier("projects.unreadable")
                        }
                        if let notice = DeviceSupportNotice.notice(scannerAvailable: environment.isLiDARSupported) {
                            // Task b80 (item 10): centered, as everything else in the empty state is.
                            NoScannerNoticeView(notice: notice, alignment: .center)
                        }
                    }
                } actions: {
                    Button(ProjectScreenText.newProject, systemImage: "plus") { isShowingNewProject = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("projects.emptyState.newProjectButton")
                }
            }
        }
        .navigationTitle(AppWords.projectsTitle)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: AppRoute.settings) {
                    Label(ProjectScreenText.settings, systemImage: "gearshape")
                }
                .accessibilityIdentifier("projects.settingsButton")
            }
            ToolbarItem(placement: .primaryAction) {
                // Icon and title both, because a bare "+" is easy to miss. The iPadOS 26 toolbar
                // shows only the icon of a Label, so the two are laid out by hand.
                Button { isShowingNewProject = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .accessibilityHidden(true)
                        Text(ProjectScreenText.newProject)
                    }
                }
                .accessibilityIdentifier("projects.newProjectButton")
            }
        }
        // Task 70: the "What's new" card on the first launch of a new build. Closing it records the build as seen.
        .sheet(item: $whatsNew) { content in
            WhatsNewView(highlights: content.highlights, onContinue: { closeWhatsNew(content) })
                // A taller sheet on the iPad, so a second build's picture shows clearly instead of a sliver.
                .presentationSizing(.page)
        }
        .sheet(isPresented: $isShowingNewProject, onDismiss: { Task { await load() } }) {
            NewProjectView()
        }
        .confirmationDialog(
            ProjectScreenText.deleteQuestion(projectName: pendingDeletion?.project.name),
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { summary in
            Button(ProjectScreenText.deleteButton, role: .destructive) {
                Task { await delete(summary) }
            }
            Button(ProjectScreenText.cancel, role: .cancel) {}
        } message: { _ in
            Text(ProjectScreenText.deleteMessage)
        }
        .alert(errorTitle, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(ProjectScreenText.ok, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .refreshable { await load() }
        .task {
            checkNewInBuild()
            await load()
        }
    }

    /// Launch argument for the UI tests: `-uiTestingCurrentBuild N` pretends the build number;
    /// `-uiTestingCurrentBuild newest` pretends the build of the newest notes entry and
    /// `-uiTestingCurrentBuild mostHighlights` the build with the most highlights, so a test pins
    /// no build number.
    private static func currentBuild() -> Int? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let at = arguments.firstIndex(of: "-uiTestingCurrentBuild"), arguments.indices.contains(at + 1) {
            let value = arguments[at + 1]
            if value == "newest", let newest = ReleaseNotesFile.load()?.newest?.build { return newest }
            if value == "mostHighlights", let most = ReleaseNotesFile.load()?.entries.max(by: { $0.highlights.count < $1.highlights.count })?.build { return most }
            if let build = Int(value) { return build }
        }
        #endif
        return (Bundle.main.infoDictionary?["CFBundleVersion"] as? String).flatMap(Int.init)
    }

    private func checkNewInBuild() {
        let defaults = UserDefaults.standard
        guard let build = Self.currentBuild() else { return }
        let lastSeen = ReleaseNotesRule.lastSeenBuild(in: defaults)
        // Task b85: the rows of every build since the last one seen, not only the current build's.
        if ReleaseNotesRule.showsNewInBuild(lastSeen: lastSeen, current: build),
           let highlights = ReleaseNotesFile.load()?.highlights(after: lastSeen, upTo: build), !highlights.isEmpty {
            whatsNew = WhatsNewContent(build: build, highlights: highlights)
            return
        }
        if lastSeen != build { ReleaseNotesRule.recordSeen(build: build, in: defaults) }
    }

    private func closeWhatsNew(_ content: WhatsNewContent) {
        ReleaseNotesRule.recordSeen(build: content.build, in: UserDefaults.standard)
        whatsNew = nil
    }

    private func load() async {
        do {
            let listing = try await environment.projectStore.projectListing()
            summaries = listing.projects
            unreadable = listing.unreadable
        } catch {
            errorTitle = AlertTitles.projectsNotLoaded
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }

    private func delete(_ summary: ProjectSummary) async {
        do {
            // Read before the folders go: their reminders would otherwise still come.
            let readings = await CO2RunningReadings.sessions(ofProject: summary.id, store: environment.projectStore)
            try await environment.projectStore.deleteProject(id: summary.id)
            CO2ReadingReminders.remove(for: readings)
            // Task 138 (store audit): a big file of the project the system was still uploading doesn't go after all.
            SyncBackgroundUploads.shared.cancel(projectID: summary.id)
        } catch {
            errorTitle = AlertTitles.projectNotDeleted
            errorMessage = error.localizedDescription
        }
        await load()
    }
}

private struct ProjectCardView: View {
    let summary: ProjectSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Task b80 (item 9): a body title and one grey size under it.
            Text(summary.project.name)
            // Task 123 (the owner, 2026-11-27): every day the project was worked on, "November 24-27, 2026".
            Text(ProjectWorkedDays.text(summary.workedDays))
                .accessibilityLabel(ProjectWorkedDays.spokenText(summary.workedDays))
                .detailLine()
            Text(ProjectCardFormatter.subtitle(for: summary))
                .detailLine()
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct WhatsNewContent: Identifiable {
    let build: Int
    let highlights: [ReleaseNoteHighlight]
    var id: Int { build }
}
