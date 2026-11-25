import XCTest
@testable import IndoorAirMapperCore

/// Audit TEST-9: the annotation editor's test classes run on the in-memory store, and each has a subclass ending in
/// `OnDisk` that runs every one of its tests again on the disk store (`ProjectStore` in a folder of its own, removed
/// after the test). The disk store encodes every save, so a value it can't write, or one that changes on the way
/// through a file, fails there although the in-memory store kept it.
class AnnotationEditorStoreTestCase: XCTestCase {
    /// True in the `OnDisk` subclasses.
    var usesDiskStore: Bool { false }

    /// A fresh store for one test: in memory, or on disk in the `OnDisk` subclasses.
    func makeStore() -> any ProjectStoring {
        guard usesDiskStore else { return InMemoryProjectStore() }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnnotationEditorOnDisk-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        return ProjectStore(rootDirectory: root)
    }
}
