import SwiftUI
import IndoorAirMapperCore

/// Exports the whole project as one validated ZIP and hands it to the share sheet (spec §77, §80,
/// §81, §140). Pushed onto the main navigation stack, so it has no stack of its own (fixed entry
/// point, Task 8).
struct ExportView: View {
    let projectID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: ExportViewModel?
    @State private var summary: ExportProjectCounts?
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
        .navigationTitle("Export Project")
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { loadErrorMessage != nil }, set: { if !$0 { loadErrorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(loadErrorMessage ?? "")
        }
        .task { await setUp() }
    }

    @ViewBuilder
    private func phaseView(_ viewModel: ExportViewModel) -> some View {
        switch viewModel.flowState {
        case .idle:
            ExportSummaryView(projectID: projectID, summary: summary) {
                Task { await viewModel.startExport() }
            }
        case .exporting:
            ProgressView("Exporting…")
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

private struct ExportSummaryView: View {
    let projectID: UUID
    let summary: ExportProjectCounts?
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("This will export:")
                .font(.headline)
            if let summary {
                Text(ExportSummaryFormatter.counts(
                    roomCount: summary.roomCount,
                    samplerCount: summary.samplerCount,
                    hvacCount: summary.hvacCount,
                    photoCount: summary.photoCount
                ))
                .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
            Button("Export Project", action: start)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("export.startButton")

            Divider()
            // For somebody who wants to open the model of a room and has no use for the data files.
            NavigationLink {
                ModelExportView(projectID: projectID)
            } label: {
                Label(RoomModelExportText.buttonTitle, systemImage: "cube")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("export.modelsButton")
            Text(RoomModelExportText.explanation)
                .font(.footnote)
                .foregroundStyle(.secondary)

            NavigationLink {
                ModelExportView(projectID: projectID, kind: .withAnnotations)
            } label: {
                Label(RoomModelExportText.annotatedButtonTitle, systemImage: "cube.transparent")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("export.annotatedModelsButton")
            Text(RoomModelExportText.annotatedExplanation)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
    }
}
