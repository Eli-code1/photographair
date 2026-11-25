#if DEBUG
import Foundation
import IndoorAirMapperCore

/// Debug builds only. A fresh on-disk project store in the temporary folder, for UI tests that
/// need real files (the in-memory store has no file URLs, so it cannot show thumbnails), and for
/// looking at a real project folder in the simulator without touching the app's own projects.
///
///   -uiTestingTemporaryDiskStore          an empty temporary store
///   -uiTestingDiskStoreAt <name>          a temporary store that a later launch with the same name opens again, so a
///                                         test can close the app and see what was saved (audit TEST-3)
///   -importProjectFolder <path>           the same, with a copy of the project folder at <path>
///
/// The imported folder is copied, never moved or changed, and the copy lives only in the
/// temporary folder. It may be someone's real room: it must never be committed to the repository.
enum HVACCandidateDebugStore {
    static let temporaryStoreArgument = "-uiTestingTemporaryDiskStore"
    static let importArgument = "-importProjectFolder"
    static let namedStoreArgument = "-uiTestingDiskStoreAt"

    /// Review of task 99: made-up data (`-uiTestingCO2Seed`, `-seedCO2SensorSpots`, `-seedTiltedVent`,
    /// `-seedHVACCandidates`) goes into a store on disk only on one of these test stores, so a seed argument given by
    /// mistake can never overwrite a real room. Second review (M2): the store in use decides, not only the arguments:
    /// `directory`, a folder of that store, must sit in a test store this type makes in the temporary folder (a
    /// `-uiTestingDiskStoreAt` with no usable name leaves the app on its own store). Nil `directory` is a store
    /// without files (in memory), which may always take the seed.
    static func seedsMayWrite(arguments: [String], directory: URL?) -> Bool {
        guard let directory else { return true }
        guard arguments.contains(temporaryStoreArgument) || arguments.contains(namedStoreArgument) else { return false }
        let temporary = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let path = directory.standardizedFileURL.path
        return testStorePrefixes.contains { path.hasPrefix(temporary + "/" + $0) }
    }

    /// The names of the test stores' folders in the temporary folder (`temporaryStore`).
    static let testStorePrefixes = ["UITestStore-", "DebugStore-"]

    static func temporaryStore(for arguments: [String]) -> ProjectStore? {
        if let index = arguments.firstIndex(of: namedStoreArgument), arguments.indices.contains(index + 1) {
            // Only letters, digits and dashes, so the name can't lead outside the temporary folder.
            let name = arguments[index + 1].filter { $0.isLetter || $0.isNumber || $0 == "-" }
            guard !name.isEmpty else { return nil }
            return ProjectStore(rootDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("UITestStore-\(name)", isDirectory: true))
        }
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
