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
    /// Someone not sending to the lab has no Check pictures screen; the rule is in the package.
    private var rule: PictureShareRule { PictureShareRule(sendingDeclined: environment.syncEngine.consentDeclined) }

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
                    if loaded {
                        Text(PicturesForResearch.footerLine(projects: projects, chosen: chosenProjects))
                            .accessibilityIdentifier("sharePictures.sizeLine")
                    }
                }
                Section {
                    Button {
                        share()
                    } label: {
                        Text(PicturesForResearch.shareButtonTitle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!PicturesForResearch.canShare(chosenProjects) || packing)
                    .accessibilityIdentifier("sharePictures.shareButton")
                    if failed {
                        Text("The file couldn't be made. Try again.").font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(PicturesForResearch.noteLine(for: rule))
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
            .task { await load() }
            .sheet(item: $shared, onDismiss: removeZip) { zip in
                ActivityView(url: zip.url)
            }
        }
    }

    private func load() async {
        projects = await PicturesForResearch.projects(in: environment.projectStore, rule: rule)
        #if DEBUG
        if let seeded = PictureReviewSeeder.directory {
            projects.append(PictureShareProject(id: UUID(), name: "Seeded pictures", rooms: [PictureShareRoom(id: UUID(), name: "Seeded room", directory: seeded, rule: rule)]))
        }
        #endif
        chosen = Set(projects.filter { $0.pictureCount + $0.answeredPictureCount > 0 }.map(\.id))
        loaded = true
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
            do {
                let result = try PicturesForResearch.makeArchive(projects: picked, appVersion: version, build: build, date: Date(), in: folder)
                await MainActor.run {
                    packing = false
                    shared = SharedZip(url: result)
                }
            } catch PicturesForResearch.ShareError.nothingToShare {
                // A picture was marked or removed since the list was read: read it again, and the
                // line under the list says so.
                await load()
                await MainActor.run { packing = false }
            } catch {
                await MainActor.run {
                    packing = false
                    failed = true
                }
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
