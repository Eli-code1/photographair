import XCTest
@testable import IndoorAirMapperCore

/// Audit ANNO-12: small text points of the camera screen and the vent lists.
final class AnnotateTextsAuditTests: XCTestCase {
    /// The owner's name for these is the list's, Possible Vents (task b107): "found" read as certain.
    func testVoiceOverReadsAnOutlineAsOneOfThePossibleVents() {
        XCTAssertEqual(VentHighlightPlanner.possibleLabel, "One of the Possible Vents")
    }

    /// One answer, one name: the confirm sheet's button says what the lists say.
    func testTheConfirmSheetNamesNotAVentAsTheListsDo() {
        XCTAssertEqual(VentSuggestionText.rejectCandidate, HVACCandidateText.notAVentButton)
    }

    /// A failed save names a vent the way every screen does, never "the HVAC feature".
    func testAVentThatIsGoneIsCalledAVent() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let now = AnnotationEditorTestSupport.date
        let transform = try AnnotationEditorTestSupport.transform(x: 1)
        let gone = HVACAnnotation(
            type: .supply, transform: transform, widthMeters: 0.3, heightMeters: 0.3, detectionMethod: .manual, detectionScore: nil,
            userConfirmed: true, createdAt: now, updatedAt: now, provenance: AnnotationEditorTestSupport.manualProvenance
        )
        // Review of task 100, item 4: every way a vent is changed, the camera screen's move and delete among them.
        let changes: [(String, () async throws -> Void)] = [
            ("relocate", { try await editor.relocateHVAC(id: UUID(), to: transform, surfaceNormal: nil, trackingQuality: .normal, now: now) }),
            ("move", { try await editor.moveHVAC(id: UUID(), to: transform, placementMethod: .lidarRaycast, trackingQuality: .normal, now: now) }),
            ("delete", { try await editor.deleteHVAC(id: UUID()) }),
            ("update", { try await editor.updateHVAC(gone, now: now) }),
        ]
        for (name, change) in changes {
            do {
                try await change()
                XCTFail("\(name): a vent that isn't there can't be changed")
            } catch {
                let text = AnnotateSaveFailure.message(for: error)
                XCTAssertTrue(text.contains("vent"), "\(name): \(text)")
                XCTAssertFalse(text.contains("HVAC"), "\(name): \(text)")
            }
        }
    }

    /// Review of task 100, item 5: the owner asked for fewer colons; two short sentences read better here.
    func testThePhotoMessagesHaveNoColon() {
        XCTAssertEqual(AnnotateMarkingTexts.noPhotoCameraOff, "The camera isn't running, so no picture was taken. Wait until the camera view shows, then try again.")
        XCTAssertEqual(AnnotateMarkingTexts.photoNotMade, "The iPad couldn't make the picture, so nothing was saved. The room is still saved, so try again.")
    }

    /// The camera screen's photo messages and aim hints are written in the package, so the word tests read them.
    func testThePhotoMessagesAndAimHintsAreInTheCameraScreensWords() {
        let words = AppMessage.annotationWords.texts
        let texts = [AnnotateMarkingTexts.noPhotoCameraOff, AnnotateMarkingTexts.photoNotMade, AnnotateMarkingTexts.aimAtFirstPoint,
                     AnnotateMarkingTexts.aimAtNewPosition, AnnotateMarkingTexts.nothingSavedLine]
            + HVACType.allCases.map(AnnotateMarkingTexts.aimAtVentCenter)
        for text in texts {
            XCTAssertTrue(words.contains(text), text)
        }
        // "Encoded" is a word of the machinery.
        XCTAssertFalse(AnnotateMarkingTexts.photoNotMade.lowercased().contains("encod"))
        XCTAssertTrue(AnnotateMarkingTexts.photoNotMade.contains("n't"), "a contraction where a person would say one")
    }
}
