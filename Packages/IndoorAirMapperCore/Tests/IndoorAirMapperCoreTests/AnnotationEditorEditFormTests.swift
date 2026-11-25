import XCTest
import simd
@testable import IndoorAirMapperCore

/// The edit sheet's save, shared by the 3D review and the live AR screen.
class AnnotationEditorEditFormTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let posix = Locale(identifier: "en_US_POSIX")

    private func makeEditor() async throws -> (AnnotationEditor, any ProjectStoring, UUID, UUID) {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        return (editor, store, projectID, roomID)
    }

    private func addSampler(_ editor: AnnotationEditor) async throws -> SamplerAnnotation {
        var values = SamplerFormValues()
        values.samplerID = "AE-104"
        return try await editor.addSampler(values: values, transform: try Support.transform(x: 1, y: 1, z: 1), surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
    }

    func testUnchangedSamplerFormChangesNothing() async throws {
        let (editor, _, _, _) = try await makeEditor()
        let sampler = try await addSampler(editor)
        let values = ReviewSamplerForm.values(from: sampler, locale: posix)
        try await editor.applySamplerEdit(id: sampler.id, values: values, originalValues: values, position: ReviewPositionForm(position: sampler.transform.position, locale: posix), locale: posix, now: Support.date.addingTimeInterval(9))
        let current = await editor.current
        XCTAssertEqual(current.samplers, [sampler])
    }

    func testEditedMetadataAndTypedPositionAreSavedAsTypedByHand() async throws {
        let (editor, store, projectID, roomID) = try await makeEditor()
        let sampler = try await addSampler(editor)
        let original = ReviewSamplerForm.values(from: sampler, locale: posix)
        var values = original
        values.notes = "near door"
        var position = ReviewPositionForm(position: sampler.transform.position, locale: posix)
        position.xText = "2.5"

        try await editor.applySamplerEdit(id: sampler.id, values: values, originalValues: original, position: position, locale: posix, now: Support.date)

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).samplers[0]
        XCTAssertEqual(stored.notes, "near door")
        XCTAssertEqual(stored.transform.position.x, 2.5, accuracy: 1e-6)
        XCTAssertEqual(stored.provenance.placementMethod, .manualEntry)
        XCTAssertEqual(stored.provenance.trackingQualityAtPlacement, .notAvailable)
    }

    func testHVACFormIsAppliedAndATypedPositionIsTypedByHand() async throws {
        let (editor, store, projectID, roomID) = try await makeEditor()
        let hvac = try await editor.addManualHVAC(type: .supply, transform: try Support.transform(x: 1), surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        var form = ReviewHVACForm(hvac: hvac)
        form.size.choose(VentCommonSize(widthCentimeters: 61, heightCentimeters: 30))
        var position = ReviewPositionForm(position: hvac.transform.position, locale: posix)
        position.zText = "-3"

        try await editor.applyHVACEdit(id: hvac.id, form: form, position: position, locale: posix, now: Support.date)

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac[0]
        XCTAssertEqual(stored.widthMeters, 0.61)
        XCTAssertEqual(stored.sizeSource, .userEntered)
        XCTAssertEqual(stored.transform.position.z, -3, accuracy: 1e-6)
        XCTAssertEqual(stored.provenance.placementMethod, .manualEntry)
    }

    func testSizesMeasuredByTheAppAreRecordedAsMeasured() async throws {
        let (editor, _, _, _) = try await makeEditor()
        let tapped = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: 0.3, heightMeters: 0.2, trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(tapped.sizeSource, .measuredByApp, "A manual vent gets a size only from the three corner taps in AR.")
        let unsized = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, placementMethod: .manualEntry)
        XCTAssertNil(unsized.sizeSource)
        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable
        )
        let detected = try await editor.confirmCandidate(candidate, score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling), type: .supply, now: Support.date)
        XCTAssertEqual(detected.sizeSource, .measuredByApp)
    }

    func testSamplerEditWithDetailsAndPositionIsOneSave() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let sampler = try await addSampler(editor)
        let before = await store.saveAnnotationsCalls
        let original = ReviewSamplerForm.values(from: sampler, locale: posix)
        var values = original
        values.notes = "near door"
        var position = ReviewPositionForm(position: sampler.transform.position, locale: posix)
        position.yText = "0.9"

        try await editor.applySamplerEdit(id: sampler.id, values: values, originalValues: original, position: position, locale: posix, now: Support.date)

        let after = await store.saveAnnotationsCalls
        XCTAssertEqual(after - before, 1)
    }

    func testFailedEditSaveChangesNeitherDetailsNorPosition() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let hvac = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        await store.setFailSaveAnnotations(true)
        var form = ReviewHVACForm(hvac: hvac)
        form.notes = "changed"
        var position = ReviewPositionForm(position: hvac.transform.position, locale: posix)
        position.xText = "4"
        do {
            try await editor.applyHVACEdit(id: hvac.id, form: form, position: position, locale: posix, now: Support.date)
            XCTFail("expected the save to fail")
        } catch {}
        let current = await editor.current
        XCTAssertEqual(current.hvac, [hvac])
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac
        XCTAssertEqual(stored, [hvac])
    }

    func testEditingSomethingThatIsGoneThrows() async throws {
        let (editor, _, _, _) = try await makeEditor()
        do {
            try await editor.applySamplerEdit(id: UUID(), values: SamplerFormValues(), originalValues: SamplerFormValues(), position: ReviewPositionForm(position: .zero, locale: posix), locale: posix, now: Support.date)
            XCTFail("expected an error")
        } catch {}
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorEditFormTestsOnDisk: AnnotationEditorEditFormTests {
    override var usesDiskStore: Bool { true }
}
