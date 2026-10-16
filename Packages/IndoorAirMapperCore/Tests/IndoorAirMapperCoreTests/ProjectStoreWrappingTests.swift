import XCTest
@testable import IndoorAirMapperCore

/// 2026-10-15: the app wraps its store to watch for changes; the change log and the vent answer log
/// must still be found through the wrapper, else the Changes page loses its Add button and answers
/// are not recorded.
final class ProjectStoreWrappingTests: XCTestCase {
    func testTheLogsAreFoundThroughAWrapper() {
        let store = InMemoryProjectStore()
        let wrapped = ForwardingProjectStore(store)
        XCTAssertNotNil(OpeningStateLogStorage.logStore(for: wrapped), "the change log through the wrapper")
        XCTAssertNotNil(HVACAnswerLogStorage.logStore(for: wrapped), "the vent answer log through the wrapper")
        XCTAssertTrue((ProjectStoreUnwrapping.innermost(wrapped) as AnyObject) === store)
        XCTAssertTrue((ProjectStoreUnwrapping.innermost(ForwardingProjectStore(wrapped)) as AnyObject) === store, "two wrappers deep")
    }
}
