import SwiftUI
import UIKit
import IndoorAirMapperCore

/// Task 71: Settings, Diagnostics, "Share pictures for research". Lists the projects with their
/// saved pictures, packs the chosen ones into one zip in the temporary folder, and presents the
/// system share sheet. The zip is removed when the share sheet closes. No domain logic here: the
/// rule and the zip are `PicturesForResearch` in the package.
struct SharePicturesView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var projects: [PictureShareProject] = []
    @State private var chosen: Set<UUID> = []
    @State private var loaded = false
    @State private var packing = false
    @State private var failed = false
    @State private var shared: SharedZip?

    private struct SharedZip: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var chosenProjects: [PictureShareProject] { projects.filter { chosen.contains($0.id) } }
    private var chosenBytes: Int64 { chosenProjects.reduce(0) { $0 + $1.byteCount } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if loaded && projects.isEmpty {
                        Text(PicturesForResearch.noProjectsLine).foregroundStyle(.secondary)
                    }
                    ForEach(projects) { project in
                        Toggle(isOn: binding(for: project)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name)
                                Text(PicturesForResearch.countsLine(pictures: project.pictureCount, answered: project.answeredPictureCount))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("sharePictures.project.\(project.id.uuidString)")
                    }
                } footer: {
                    Text(PicturesForResearch.sizeLine(bytes: chosenBytes))
                        .accessibilityIdentifier("sharePictures.sizeLine")
                }
                Section {
                    Button {
                        share()
                    } label: {
                        Text(PicturesForResearch.shareButtonTitle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(chosenBytes == 0 || packing)
                    .accessibilityIdentifier("sharePictures.shareButton")
                    if failed {
                        Text("The file could not be made. Try again.").font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(PicturesForResearch.noteLine)
                        .accessibilityIdentifier("sharePictures.noteLine")
                }
            }
            .accessibilityIdentifier("sharePictures.list")
            .navigationTitle(PicturesForResearch.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("sharePictures.done")
                }
            }
            .task {
                projects = await PicturesForResearch.projects(in: environment.projectStore)
                chosen = Set(projects.filter { $0.pictureCount + $0.answeredPictureCount > 0 }.map(\.id))
                loaded = true
            }
            .sheet(item: $shared, onDismiss: removeZip) { zip in
                ActivityView(url: zip.url)
            }
        }
    }

    private func binding(for project: PictureShareProject) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(project.id) },
            set: { isOn in
                if isOn { chosen.insert(project.id) } else { chosen.remove(project.id) }
            }
        )
    }

    private func share() {
        let picked = chosenProjects
        packing = true
        failed = false
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PicturesToShare", isDirectory: true)
        Task.detached {
            let result = try? PicturesForResearch.makeArchive(projects: picked, appVersion: version, build: build, date: Date(), in: folder)
            await MainActor.run {
                packing = false
                if let result { shared = SharedZip(url: result) } else { failed = true }
            }
        }
    }

    /// The zip is removed after the share sheet closes.
    private func removeZip() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PicturesToShare", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
