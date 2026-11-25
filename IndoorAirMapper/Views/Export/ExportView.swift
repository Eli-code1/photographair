import SwiftUI
import IndoorAirMapperCore

/// Exports the whole project as one validated ZIP and hands it to the share sheet (spec §77, §80,
/// §81, §140). Pushed onto the main navigation stack, so it has no stack of its own (fixed entry
/// point, Task 8).
struct ExportView: View {
    let projectID: UUID

    @Environment(AppEnvironment.self) private var environment
    @State private var viewModel: ExportViewModel?
    @State private var summary: ExportProjectCounts?
    @State private var projectName: String?
    @State private var loadErrorMessage: String?

    init(projectID: UUID) {
        self.projectID = projectID
    }

    var body: some View {
        Group {
            if let viewModel {
                phaseView(viewModel)
            } else {
                ProgressView()
            }
        }
        // Design batch E (review D, K2): the screen's name and the standard Back.
        .navigationTitle(ExportChoiceText.screenTitle)
        // Design E (review D, N1): the alert's title says what failed.
        .alert(AlertTitles.projectNotLoaded, isPresented: Binding(get: { loadErrorMessage != nil }, set: { if !$0 { loadErrorMessage = nil } })) {
            Button(ExportChoiceText.okButton, role: .cancel) {}
        } message: {
            Text(loadErrorMessage ?? "")
        }
        .task { await setUp() }
    }

    @ViewBuilder
    private func phaseView(_ viewModel: ExportViewModel) -> some View {
        switch viewModel.flowState {
        case .idle:
            ExportSummaryView(projectID: projectID, projectName: projectName, summary: summary) {
                Task { await viewModel.startExport() }
            }
        case .exporting:
            ProgressView(ExportChoiceText.exporting)
                .accessibilityIdentifier("export.progress")
        case .succeeded(let result):
            ExportResultView(result: result, archiveSizeBytes: viewModel.archiveSizeBytes)
        case .failed(let message, let details):
            ExportFailureView(message: message, details: details) {
                viewModel.retry()
            }
        }
    }

    private func setUp() async {
        guard viewModel == nil else { return }
        #if DEBUG
        let forcedFailure: ExportError? = ProcessInfo.processInfo.arguments.contains(ExportViewModel.forceExportFailureArgument)
            ? .validationFailed(details: ["annotations.json failed validation."])
            : nil
        #else
        let forcedFailure: ExportError? = nil
        #endif
        viewModel = ExportViewModel(exportService: environment.exportService, projectID: projectID, forcedFailure: forcedFailure)
        await loadSummary()
    }

    private func loadSummary() async {
        do {
            projectName = try? await environment.projectStore.loadProject(id: projectID).name
            let rooms = try await environment.projectStore.roomSummaries(projectID: projectID)
            summary = ExportProjectCounts(
                roomCount: rooms.count,
                samplerCount: rooms.reduce(0) { $0 + $1.samplerCount },
                hvacCount: rooms.reduce(0) { $0 + $1.hvacCount },
                photoCount: rooms.reduce(0) { $0 + $1.photoCount }
            )
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }
}

/// What the Export screen shows about a project before the researcher starts an export.
struct ExportProjectCounts: Equatable {
    var roomCount: Int
    var samplerCount: Int
    var hvacCount: Int
    var photoCount: Int
}

/// Design batch E (review D, K1): the three exports as three rows of one list, each with a short
/// subtitle, one look for one set.
private struct ExportSummaryView: View {
    let projectID: UUID
    let projectName: String?
    let summary: ExportProjectCounts?
    let start: () -> Void

    var body: some View {
        List {
            Section {
                Button(action: start) {
                    ExportChoiceRow(choice: .projectFiles)
                }
                .accessibilityIdentifier("export.startButton")
                NavigationLink {
                    ModelExportView(projectID: projectID)
                } label: {
                    ExportChoiceRow(choice: .modelsOnly)
                }
                .accessibilityIdentifier("export.modelsButton")
                NavigationLink {
                    ModelExportView(projectID: projectID, kind: .withAnnotations)
                } label: {
                    ExportChoiceRow(choice: .modelsWithPlacements)
                }
                .accessibilityIdentifier("export.annotatedModelsButton")
            } header: {
                if let summary {
                    Text(ExportChoiceText.summary(
                        projectName: projectName,
                        counts: ExportSummaryFormatter.counts(
                            roomCount: summary.roomCount,
                            samplerCount: summary.samplerCount,
                            hvacCount: summary.hvacCount,
                            photoCount: summary.photoCount
                        )
                    ))
                    .textCase(nil)
                    .accessibilityIdentifier("export.summary")
                } else {
                    ProgressView()
                }
            }
        }
        .accessibilityIdentifier("export.choices")
    }
}

private struct ExportChoiceRow: View {
    let choice: ExportChoice

    private var symbol: String {
        switch choice {
        case .projectFiles: return "doc.zipper"
        case .modelsOnly: return "cube"
        case .modelsWithPlacements: return "cube.transparent"
        }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                // Task b80 (item 4): the colors themselves, as a Button's label turns the styles into the tint.
                Text(ExportChoiceText.title(of: choice))
                    .foregroundStyle(Color.primary)
                Text(ExportChoiceText.subtitle(of: choice))
                    .detailLine()
            }
        } icon: {
            Image(systemName: symbol)
        }
        .padding(.vertical, 4)
    }
}
