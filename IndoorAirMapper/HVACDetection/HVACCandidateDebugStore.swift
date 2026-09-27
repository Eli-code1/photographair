#if DEBUG
import Foundation
import IndoorAirMapperCore

/// Debug builds only. A fresh on-disk project store in the temporary folder, for UI tests that
/// need real files (the in-memory store has no file URLs, so it cannot show thumbnails), and for
/// looking at a real project folder in the simulator without touching the app's own projects.
///
///   -uiTestingTemporaryDiskStore          an empty temporary store
///   -importProjectFolder <path>           the same, with a copy of the project folder at <path>
///
/// The imported folder is copied, never moved or changed, and the copy lives only in the
/// temporary folder. It may be someone's real room: it must never be committed to the repository.
enum HVACCandidateDebugStore {
    static let temporaryStoreArgument = "-uiTestingTemporaryDiskStore"
    static let importArgument = "-importProjectFolder"

    static func temporaryStore(for arguments: [String]) -> ProjectStore? {
        let importPath = arguments.firstIndex(of: importArgument).flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
        guard importPath != nil || arguments.contains(temporaryStoreArgument) else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DebugStore-\(UUID().uuidString)", isDirectory: true)
        if let importPath {
            copyProject(from: URL(fileURLWithPath: importPath, isDirectory: true), intoRoot: root)
        }
        return ProjectStore(rootDirectory: root)
    }

    /// The store keeps projects in `<root>/Projects/<project id>/`. The id comes from project.json.
    private static func copyProject(from source: URL, intoRoot root: URL) {
        do {
            let projectFile = source.appendingPathComponent("project.json")
            let project = try JSONCoding.decoder().decode(Project.self, from: Data(contentsOf: projectFile))
            let projects = root.appendingPathComponent("Projects", isDirectory: true)
            try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: projects.appendingPathComponent(project.id.uuidString, isDirectory: true))
            AppLog.app.info("Imported a project folder for debugging")
        } catch {
            AppLog.app.error("The project folder could not be imported: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif
