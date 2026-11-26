import XCTest
@testable import IndoorAirMapperCore

final class AnnotateSaveFeedbackTests: XCTestCase {
    func testSavedTextNamesWhatWasSaved() {
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .sampler(samplerID: "A-01", samplerType: "Apollo")), "Saved: Apollo A-01")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .sampler(samplerID: "AE-104", samplerType: nil)), "Saved: sampler AE-104")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .sampler(samplerID: "X-1", samplerType: "  ")), "Saved: sampler X-1")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .hvac(.supply)), "Saved: supply vent")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .hvac(.returnAir)), "Saved: return vent")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .hvac(.exhaust)), "Saved: exhaust vent")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .hvac(.unknown)), "Saved: vent")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .measurement(meters: 0.6124)), "Saved: measurement 0.612 m")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .referencePoint(label: "Door frame")), "Saved: reference point Door frame")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .photo), "Saved: picture")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .changes(name: "sampler AE-104")), "Saved: changes to sampler AE-104")
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .deletion(name: "supply vent")), "Deleted: supply vent")
    }

    func testCountsUseSingularAndPlural() {
        var annotations = RoomAnnotations(roomID: UUID())
        XCTAssertEqual(AnnotateSaveFeedback.counts(annotations), "0 samplers, 0 vents, 0 pictures")
        let date = Date(timeIntervalSince1970: 0)
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let sampler = SamplerAnnotation(samplerID: "S", transform: .identity, createdAt: date, updatedAt: date, provenance: provenance)
        let vent = HVACAnnotation(type: .supply, transform: .identity, detectionMethod: .manual, detectionScore: nil, userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance)
        let photo = PhotoAnnotation(roomID: annotations.roomID, relativePath: "photos/001.heic", category: .other, capturedAt: date)
        annotations.samplers = [sampler, sampler]
        annotations.hvac = [vent, vent, vent]
        annotations.photos = [photo]
        XCTAssertEqual(AnnotateSaveFeedback.counts(annotations), "2 samplers, 3 vents, 1 picture")
        annotations.samplers = [sampler]
        annotations.hvac = [vent]
        annotations.measurements = [MeasurementAnnotation(pointA: CodableVector3(x: 0, y: 0, z: 0), pointB: CodableVector3(x: 1, y: 0, z: 0), createdAt: date, provenance: provenance)]
        XCTAssertEqual(AnnotateSaveFeedback.counts(annotations), "1 sampler, 1 vent, 1 picture, 1 measurement")
    }

    /// Design D (review D, G3): no standing "saved automatically" line; the green line after each save says it.
    func testDuration() {
        XCTAssertEqual(AnnotateSaveFeedback.displaySeconds, 2)
    }
}

final class AnnotateCloseRuleTests: XCTestCase {
    /// Leaving the annotation screen keeps the AR session: the room's coordinate frame lives
    /// while the user stays in the room. Closing only stops candidate detection.
    func testClosingNeverPausesTheSession() {
        XCTAssertEqual(AnnotateCloseRule.actions(isRoomActive: true), [.stopCandidateDetection])
        XCTAssertEqual(AnnotateCloseRule.actions(isRoomActive: false), [])
        XCTAssertFalse(AnnotateCloseRule.Action.allCases.map(\.rawValue).contains { $0.lowercased().contains("pause") })
    }

    /// Task 111: the CO2 sensor placed from the Room Scanned screen, which shows again: its vent search goes on.
    func testPlacingTheCO2SensorFromTheRoomScannedScreenLeavesItsVentSearchOn() {
        XCTAssertEqual(AnnotateCloseRule.actions(isRoomActive: true, returnsToTheScan: true), [])
        XCTAssertEqual(AnnotateCloseRule.actions(isRoomActive: true, returnsToTheScan: false), [.stopCandidateDetection])
    }
}
