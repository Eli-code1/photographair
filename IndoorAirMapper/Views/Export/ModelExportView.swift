import SwiftUI
import Observation
import IndoorAirMapperCore

/// Which 3D files the screen makes.
enum ModelExportKind {
    /// The model file RoomPlan wrote for each scan, as it is. The shape of the room only.
    case roomOnly
    /// The room drawn from the stored scan, with samplers, vents, reference points, and
    /// measurements at their recorded positions.
    case withAnnotations

    var title: String {
        switch self {
        case .roomOnly: return RoomModelExportText.roomOnlyTitle
        case .withAnnotations: return RoomModelExportText.annotatedTitle
        }
    }

    var explanation: String {
        switch self {
        case .roomOnly: return RoomModelExportText.explanation
        case .withAnnotations: return RoomModelExportText.annotatedExplanation
        }
    }
}

/// The room models as .usdz files for the share sheet, one per room, without the data files of
/// the full export. Reached from the Export screen.
struct ModelExportView: View {
    let projectID: UUID
    var kind: ModelExportKind = .roomOnly

    @Environment(AppEnvironment.self) private var environment
    @State private var viewModel: ModelExportViewModel?

    var body: some View {
        Group {
            if let viewModel {
                phaseView(viewModel)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(kind.title)
        .task {
            guard viewModel == nil else { return }
            let diagnostics = environment.diagnostics
            // Fix round 1 of task 138 (review M7): the 3D model export writes the last export status too.
            let model = ModelExportViewModel(service: Self.service(for: environment, kind: kind), projectID: projectID,
                                             finished: { diagnostics.recordExport(succeeded: $0) })
            viewModel = model
            // The files are made as soon as the screen opens, so one tap leads to the share button.
            await model.run()
        }
    }

    @ViewBuilder
    private func phaseView(_ viewModel: ModelExportViewModel) -> some View {
        switch viewModel.phase {
        case .working:
            ProgressView(RoomModelExportText.preparing)
                .accessibilityIdentifier("modelExport.progress")
        case .done(let result):
            ModelExportResultView(result: result, explanation: kind.explanation)
        case .failed(let message):
            // Task b106: a grouped list as the project export's failure has: the message on the background, with the
            // same calm grey mark, and Try Again as the one white row.
            List {
                Section {
                    Label {
                        Text(message)
                            .accessibilityIdentifier("modelExport.errorMessage")
                    } icon: {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .plainLine()
                }
                Section {
                    Button(RoomModelExportText.tryAgain, systemImage: "arrow.clockwise") {
                        Task { await viewModel.run() }
                    }
                    .accessibilityIdentifier("modelExport.retryButton")
                }
            }
            .listSectionSpacing(.compact)
        }
    }

    /// Internal, not private: the app tests run the very service this screen picks (task 124).
    static func service(for environment: AppEnvironment, kind: ModelExportKind) -> any RoomModelExporting {
        switch kind {
        case .roomOnly:
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(SampleRoomModelExporter.launchArgument) {
                return SampleRoomModelExporter(outputDirectory: outputDirectory())
            }
            #endif
            return RoomModelExportService(store: environment.projectStore, outputDirectory: outputDirectory())
        case .withAnnotations:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            return AnnotatedRoomModelExportService(store: environment.projectStore, outputDirectory: outputDirectory(), appVersion: version)
        }
    }

    /// `<Caches>/ModelExports`. The system may clear caches when space runs low, which suits files
    /// that are made again on every export. Never a folder of the project itself.
    private static func outputDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("ModelExports", isDirectory: true)
    }
}

private struct ModelExportResultView: View {
    let result: RoomModelExportResult
    let explanation: String

    var body: some View {
        List {
            Section {
                ShareLink(items: result.files.map(\.url)) {
                    Label(RoomModelExportText.shareButton(fileCount: result.files.count), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("modelExport.shareAllButton")
            } header: {
                // The note over the button, on the screen's background.
                Text(explanation)
                    .font(.subheadline.weight(.regular))
                    .textCase(nil)
                    .accessibilityIdentifier("modelExport.explanation")
            }

            Section(RoomModelExportText.filesHeader) {
                ForEach(result.files) { file in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.fileName)
                                .font(.headline)
                            Text(RoomModelExportText.fileLine(roomName: file.roomName, size: ExportSummaryFormatter.fileSize(file.bytes)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShareLink(item: file.url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(RoomModelExportText.shareFileLabel(fileName: file.fileName))
                        .accessibilityIdentifier("modelExport.share.\(file.fileName)")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("modelExport.file.\(file.fileName)")
                }
            }

            if !result.roomsWithoutModel.isEmpty {
                Section(RoomModelExportText.noModelHeader) {
                    ForEach(Array(result.roomsWithoutModel.enumerated()), id: \.offset) { _, name in
                        Text(name)
                            .plainLine()
                    }
                }
                .accessibilityIdentifier("modelExport.roomsWithoutModel")
            }
        }
        .accessibilityIdentifier("modelExport.list")
    }
}

/// Runs the export away from the main actor and keeps what the screen shows.
@MainActor
@Observable
final class ModelExportViewModel {
    enum Phase: Equatable {
        case working
        case done(RoomModelExportResult)
        case failed(String)
    }

    private(set) var phase: Phase = .working
    private var isRunning = false

    private let service: any RoomModelExporting
    private let projectID: UUID

    /// Fix round 1 of task 138 (review M7): how a run ended, for Settings > Diagnostics.
    private let finished: @MainActor (_ succeeded: Bool) -> Void

    init(service: any RoomModelExporting, projectID: UUID, finished: @escaping @MainActor (_ succeeded: Bool) -> Void = { _ in }) {
        self.service = service
        self.projectID = projectID
        self.finished = finished
    }

    /// A second call while one runs does nothing, so a fast double tap on Try Again makes one set of files.
    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        phase = .working

        let service = self.service
        let projectID = self.projectID
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try await service.exportModels(projectID: projectID)
            }.value
            phase = .done(result)
            finished(true)
        } catch let error as RoomModelExportError {
            phase = .failed(error.localizedDescription)
            finished(false)
        } catch {
            phase = .failed(RoomModelExportError.projectUnreadable.localizedDescription)
            finished(false)
        }
    }
}

#if DEBUG
/// Two small stand-in files, so the screen with files on it can be seen and tested in the
/// simulator, where no room has a model from RoomPlan. They are not valid 3D models.
struct SampleRoomModelExporter: RoomModelExporting {
    static let launchArgument = "-sampleRoomModels"

    let outputDirectory: URL

    func exportModels(projectID: UUID) async throws -> RoomModelExportResult {
        let folder = outputDirectory.appendingPathComponent("IndoorAirMapper-Sample-3D-models", isDirectory: true)
        let names = [("Classroom 101", "Sample-classroom-101.usdz"), ("Lab B", "Sample-lab-b.usdz")]
        var files: [RoomModelFile] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (roomName, fileName) in names {
                let data = Data("sample model of \(roomName)".utf8)
                let url = folder.appendingPathComponent(fileName)
                try data.write(to: url)
                files.append(RoomModelFile(roomID: UUID(), roomName: roomName, fileName: fileName, url: url, bytes: data.count))
            }
        } catch {
            throw RoomModelExportError.copyFailed(roomName: names[0].0)
        }
        return RoomModelExportResult(folderURL: folder, files: files, roomsWithoutModel: ["Hallway"])
    }
}
#endif
