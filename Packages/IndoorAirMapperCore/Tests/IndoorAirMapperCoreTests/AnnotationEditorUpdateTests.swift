import XCTest
@testable import IndoorAirMapperCore

class AnnotationEditorUpdateTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    func testUpdateSamplerStoresBlankOptionalFieldsAsNil() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        var values = SamplerFormValues()
        values.samplerID = "AE-104"
        values.samplerType = "AerosolSense"
        values.cartridgeID = "CTG-1"
        values.notes = "by the window"
        let sampler = try await editor.addSampler(values: values, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        var updatedValues = values
        updatedValues.samplerType = "   "
        updatedValues.cartridgeID = ""
        updatedValues.notes = "  "
        try await editor.updateSampler(id: sampler.id, values: updatedValues, now: Support.date.addingTimeInterval(10))

        let current = await editor.current
        let updated = try XCTUnwrap(current.samplers.first { $0.id == sampler.id })
        XCTAssertNil(updated.samplerType)
        XCTAssertNil(updated.cartridgeID)
        XCTAssertNil(updated.notes)
        XCTAssertEqual(updated.createdAt, Support.date)
        XCTAssertEqual(updated.updatedAt, Support.date.addingTimeInterval(10))
    }

    func testUpdateSamplerDoesNotFlagItsOwnUnchangedIDAsDuplicate() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        var values = SamplerFormValues()
        values.samplerID = "AE-104"
        let sampler = try await editor.addSampler(values: values, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        // Re-saving the same values (same ID) must not be rejected as a duplicate of itself.
        try await editor.updateSampler(id: sampler.id, values: values, now: Support.date.addingTimeInterval(5))

        let current = await editor.current
        XCTAssertEqual(current.samplers.count, 1)
    }

    func testUpdateHVACReplacesFieldsButKeepsCreatedAt() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let hvac = try await editor.addManualHVAC(type: .unknown, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)

        var edited = hvac
        edited.type = .supply
        edited.dischargePattern = .downward
        edited.notes = "confirmed in the field"

        try await editor.updateHVAC(edited, now: Support.date.addingTimeInterval(10))

        let current = await editor.current
        let stored = try XCTUnwrap(current.hvac.first { $0.id == hvac.id })
        XCTAssertEqual(stored.type, .supply)
        XCTAssertEqual(stored.dischargePattern, .downward)
        XCTAssertEqual(stored.notes, "confirmed in the field")
        XCTAssertEqual(stored.createdAt, Support.date)
        XCTAssertEqual(stored.updatedAt, Support.date.addingTimeInterval(10))
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorUpdateTestsOnDisk: AnnotationEditorUpdateTests {
    override var usesDiskStore: Bool { true }
}
