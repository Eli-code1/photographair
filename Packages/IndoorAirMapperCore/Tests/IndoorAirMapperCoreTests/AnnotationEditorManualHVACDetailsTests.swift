import XCTest
import simd
@testable import IndoorAirMapperCore

/// A manual vent with its discharge pattern, direction, and notes is stored in ONE save, so a
/// failure can never leave a vent without its details or tempt a second Save into a duplicate.
class AnnotationEditorManualHVACDetailsTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    func testDetailsAreStoredInOneSave() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let hvac = try await editor.addManualHVAC(
            type: .supply, transform: try Support.transform(x: 1), surfaceNormal: SIMD3<Float>(0, -1, 0),
            widthMeters: 0.6, heightMeters: 0.4, trackingQuality: .normal, now: Support.date,
            dischargePattern: .fourWay, direction: CodableVector3(x: 0, y: -1, z: 0), notes: "  by the window  "
        )

        let calls = await store.saveAnnotationsCalls
        XCTAssertEqual(calls, 1)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac
        XCTAssertEqual(stored, [hvac])
        XCTAssertEqual(hvac.dischargePattern, .fourWay)
        XCTAssertEqual(hvac.direction, CodableVector3(x: 0, y: -1, z: 0))
        XCTAssertEqual(hvac.notes, "by the window")
    }

    /// A size from a common size or a slider is stored as set by the user, never as measured.
    func testASizeSetByTheUserIsStoredAsSuch() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let entered = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: 0.3, heightMeters: 0.1, trackingQuality: .normal, now: Support.date, sizeSource: .userEntered)
        XCTAssertEqual(entered.sizeSource, .userEntered)
        let measured = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: 0.31, heightMeters: 0.07, trackingQuality: .normal, now: Support.date, sizeSource: .measuredByApp)
        XCTAssertEqual(measured.sizeSource, .measuredByApp)
        let none = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, sizeSource: .userEntered)
        XCTAssertNil(none.sizeSource, "no size, no source")
    }

    func testDefaultsKeepTheOldBehavior() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let hvac = try await editor.addManualHVAC(type: .returnAir, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(hvac.dischargePattern, .unknown)
        XCTAssertNil(hvac.direction)
        XCTAssertNil(hvac.notes)
    }

    func testAFailedSaveStoresNothing() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        await store.setFailSaveAnnotations(true)

        do {
            _ = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, dischargePattern: .downward, notes: "x")
            XCTFail("expected the save to fail")
        } catch {}

        let current = await editor.current
        XCTAssertTrue(current.hvac.isEmpty)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.hvac.isEmpty)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorManualHVACDetailsTestsOnDisk: AnnotationEditorManualHVACDetailsTests {
    override var usesDiskStore: Bool { true }
}
