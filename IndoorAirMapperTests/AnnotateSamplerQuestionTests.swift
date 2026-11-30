import XCTest
import simd
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Task 147 and its review: the camera screen's "Which sampler is it?" with the real model of the screen and no
/// camera. The Sampler tool itself needs a running camera to be enabled, so these start from the mode it sets.
@MainActor
final class AnnotateSamplerQuestionTests: AppModelTestCase {
    private func model() async throws -> AnnotateModel {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        return AnnotateModel(projectID: bundle.project.id, roomID: bundle.room.id, environment: environment)
    }

    private func hit() throws -> RaycastHit {
        let transform = try SpatialTransform(translation: SIMD3(0.2, 0.82, -0.3))
        return RaycastHit(transform: transform, position: transform.position, normal: SIMD3(0, 0, -1), trackingQuality: .normal)
    }

    func testTheQuestionPlacesNothingAndCancelGoesBack() async throws {
        let model = try await model()
        model.mode = .choosingSamplerType
        XCTAssertEqual(model.hint, SamplerTypeQuestion.question)
        XCTAssertNil(model.placeButtonTitle, "nothing to place before the answer")
        model.place()
        XCTAssertEqual(model.mode, .choosingSamplerType)
        XCTAssertNil(model.sheet)
        model.cancelMode()
        XCTAssertEqual(model.mode, .idle)
    }

    func testTheAnswerAimsWithItsHintAndIsPickedOutNextTime() async throws {
        let model = try await model()
        model.mode = .choosingSamplerType
        model.chooseSamplerType(.apollo)
        XCTAssertEqual(model.mode, .placingSampler)
        XCTAssertEqual(model.hint, SamplerTypeQuestion.aimHint(for: .apollo))
        XCTAssertEqual(model.placeButtonTitle, "Place Sampler")
        model.cancelMode()
        model.mode = .choosingSamplerType
        XCTAssertEqual(model.preselectedSamplerType, .apollo)
        XCTAssertEqual(model.hint, SamplerTypeQuestion.question, "asked again, never skipped")
    }

    func testAnAnswerOutsideTheQuestionDoesNothing() async throws {
        let model = try await model()
        model.chooseSamplerType(.oota)
        XCTAssertEqual(model.mode, .idle)
        // Another tool chosen while the question shows: its own aiming, and a late answer doesn't take it over.
        model.mode = .choosingSamplerType
        model.chooseHVACType(.supply)
        XCTAssertEqual(model.mode, .placingHVAC(.supply))
        model.chooseSamplerType(.apollo)
        XCTAssertEqual(model.mode, .placingHVAC(.supply))
    }

    /// Review of task 147: Aim Again from a refused form, then Sampler and another answer: the form comes back with what
    /// was typed and the type just answered.
    func testAimAgainThenAnotherAnswerKeepsWhatWasTypedWithTheNewType() async throws {
        let model = try await model()
        model.pendingSampler = AnnotateModel.PendingSampler(hit: try hit(), values: SamplerFormValues(samplerID: "K-7", samplerType: "Apollo", notes: "by the door"))
        model.sheet = .samplerForm
        model.aimAgain()
        XCTAssertEqual(model.mode, .placingSampler)
        XCTAssertEqual(model.hint, SamplerTypeQuestion.aimHint(for: .apollo), "the form's type, without the question")
        XCTAssertNil(model.sheet)

        model.mode = .choosingSamplerType
        model.chooseSamplerType(.oota)
        XCTAssertEqual(model.hint, SamplerTypeQuestion.aimHint(for: .oota))
        XCTAssertEqual(model.pendingSampler?.values.samplerType, "OOTA")
        XCTAssertEqual(model.pendingSampler?.values.samplerID, "K-7")
        XCTAssertEqual(model.pendingSampler?.values.notes, "by the door")
        // Cancel goes back to that form.
        model.cancelMode()
        XCTAssertEqual(model.sheet, .samplerForm)
        XCTAssertEqual(model.pendingSampler?.values.samplerType, "OOTA")
    }
}
