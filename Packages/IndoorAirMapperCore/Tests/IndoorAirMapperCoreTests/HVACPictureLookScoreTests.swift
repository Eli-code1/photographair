import XCTest
@testable import IndoorAirMapperCore

/// Task 52: the look of a candidate's picture from MobileCLIP's numbers. The vectors here are made
/// up, with 4 numbers instead of 512, so a test can say exactly where a picture lies.
final class HVACPictureLookScoreTests: XCTestCase {
    private func prompt(_ text: String, _ promptClass: HVACLookPromptClass, _ vector: [Float]) -> HVACLookPrompt {
        HVACLookPrompt(text: text, promptClass: promptClass, vector: vector)
    }

    /// Two vent prompts along the first two axes, two others along the last two.
    private var prompts: HVACLookPrompts {
        HVACLookPrompts(model: "test", revision: "r1", prompts: [
            prompt("vent a", .vent, [1, 0, 0, 0]),
            prompt("vent b", .vent, [0, 1, 0, 0]),
            prompt("light", .notAVent, [0, 0, 1, 0]),
            prompt("picture", .notAVent, [0, 0, 0, 1]),
        ])
    }

    // MARK: - The look

    func testAPictureNearEveryVentPromptLooksLikeAVent() throws {
        let look = try XCTUnwrap(HVACPictureLookScore.ventLook(embedding: [1, 1, 0, 0], prompts: prompts))
        XCTAssertGreaterThan(look, 0.999)
        XCTAssertLessThanOrEqual(look, 1)
    }

    func testAPictureFarFromEveryVentPromptDoesNotLookLikeOne() throws {
        let look = try XCTUnwrap(HVACPictureLookScore.ventLook(embedding: [0, 0, 1, 1], prompts: prompts))
        XCTAssertLessThan(look, 0.001)
        XCTAssertGreaterThanOrEqual(look, 0)
    }

    func testAPictureAsNearToVentsAsToOtherThingsIsHalfWay() throws {
        let look = try XCTUnwrap(HVACPictureLookScore.ventLook(embedding: [1, 1, 1, 1], prompts: prompts))
        XCTAssertEqual(look, 0.5, accuracy: 1e-9)
    }

    /// Task 57: softmax at 50 over cosines, the vent prompts summed, worked out by hand for a mixed case.
    func testTheLookIsTheSoftmaxAtFiftyOfTheCosinesWithTheVentPromptsSummed() throws {
        XCTAssertEqual(HVACPictureLookScoreConstants.temperature, 50)
        // Cosines with the four prompts: 0.6, 0.0, 0.8, 0.0.
        let look = try XCTUnwrap(HVACPictureLookScore.ventLook(embedding: [3, 0, 4, 0], prompts: prompts))
        let vent = exp(30.0) + exp(0.0), all = vent + exp(40.0) + exp(0.0)
        XCTAssertEqual(look, vent / all, accuracy: 1e-12)
        XCTAssertLessThan(look, 1e-4)
        // Only the direction counts: a picture's numbers need not have length 1.
        XCTAssertEqual(HVACPictureLookScore.ventLook(embedding: [30, 0, 40, 0], prompts: prompts) ?? -1, look, accuracy: 1e-12)
    }

    func testNoLookWithoutUsableNumbers() {
        XCTAssertNil(HVACPictureLookScore.ventLook(embedding: [1, 0, 0], prompts: prompts))
        XCTAssertNil(HVACPictureLookScore.ventLook(embedding: [0, 0, 0, 0], prompts: prompts))
        XCTAssertNil(HVACPictureLookScore.ventLook(embedding: [.nan, 0, 0, 1], prompts: prompts))
        XCTAssertNil(HVACPictureLookScore.ventLook(embedding: [1, 0, 0, 0], prompts: HVACLookPrompts(model: "test", revision: "r1", prompts: [])))
        let onlyVents = HVACLookPrompts(model: "test", revision: "r1", prompts: [prompt("vent", .vent, [1, 0, 0, 0])])
        XCTAssertNil(HVACPictureLookScore.ventLook(embedding: [1, 0, 0, 0], prompts: onlyVents))
        let broken = HVACLookPrompts(model: "test", revision: "r1", prompts: prompts.prompts + [prompt("short", .notAVent, [1, 0])])
        XCTAssertNil(HVACPictureLookScore.ventLook(embedding: [1, 0, 0, 0], prompts: broken))
    }

    // MARK: - The prompt file

    func testThePromptFileReadsWithItsClasses() throws {
        let json = """
        {"model":"MobileCLIP-S2","revision":"text-abc","source":"apple/ml-mobileclip","prompts":[
        {"text":"a photo of a floor register","class":"vent","vector":[1,0]},
        {"text":"a photo of a wall","class":"notAVent","vector":[0,1]}]}
        """
        let file = try HVACLookPrompts.decode(from: Data(json.utf8))
        XCTAssertEqual(file.model, "MobileCLIP-S2")
        XCTAssertEqual(file.revision, "text-abc")
        XCTAssertEqual(file.prompts.map(\.promptClass), [.vent, .notAVent])
        XCTAssertEqual(file.prompts.first?.vector, [1, 0])
        XCTAssertThrowsError(try HVACLookPrompts.decode(from: Data("{}".utf8)))
    }

    /// The file the app ships was made from the prompt list of Scripts/MobileCLIPPrompts, in its
    /// order, and every vector has 512 numbers of length 1. Adding a prompt without rerunning the
    /// Mac program fails here. Task 57: four look-alikes with slots or louvers are among the
    /// others, and the revision names the prompt list, so the looks of before are made again.
    func testTheShippedPromptVectorsAreThoseOfThePromptList() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shipped = try HVACLookPrompts.decode(from: Data(contentsOf: repository.appendingPathComponent("IndoorAirMapper/Resources/MobileCLIPPrompts.json")))
        struct PromptList: Decodable { var vent: [String]; var notAVent: [String] }
        let list = try JSONDecoder().decode(PromptList.self, from: Data(contentsOf: repository.appendingPathComponent("Scripts/MobileCLIPPrompts/prompts.json")))
        XCTAssertEqual(shipped.model, "MobileCLIP-S2")
        XCTAssertEqual(shipped.prompts.filter { $0.promptClass == .vent }.map(\.text), list.vent)
        XCTAssertEqual(shipped.prompts.filter { $0.promptClass == .notAVent }.map(\.text), list.notAVent)
        XCTAssertEqual(list.vent.count, 11)
        XCTAssertEqual(list.notAVent.count, 23)
        XCTAssertEqual(Array(list.notAVent.suffix(4)), [
            "a photo of a fluorescent troffer light with louvers in a ceiling", "a photo of a linear ceiling light",
            "a photo of a ceiling speaker", "a photo of a paper towel dispenser",
        ])
        XCTAssertTrue(shipped.revision.hasPrefix("text-8e8d5454f104-prompts-"), shipped.revision)
        XCTAssertNotEqual(shipped.revision, "text-8e8d5454f104", "the revision of the 30 prompts at 100")
        for prompt in shipped.prompts {
            XCTAssertEqual(prompt.vector.count, 512, prompt.text)
            XCTAssertEqual(prompt.vector.reduce(0) { $0 + Double($1) * Double($1) }, 1, accuracy: 1e-4, prompt.text)
        }
    }

    // MARK: - Points by degree (task 57, measured at 50 on the owner's 77 crops and the synthetic set)

    func testPointsByDegreeForAndAgainst() {
        // One mapping with 0.55 as its zero: against below it, for above it, never both.
        XCTAssertEqual(HVACPictureLookScore.points(0.0), -25)
        XCTAssertEqual(HVACPictureLookScore.points(0.19), -25)
        XCTAssertEqual(HVACPictureLookScore.points(0.28), -19, "18.75 against")
        XCTAssertEqual(HVACPictureLookScore.points(0.55), 0)
        XCTAssertEqual(HVACPictureLookScore.points(0.65), 7, "6.58 for")
        XCTAssertEqual(HVACPictureLookScore.points(0.835), 19, "18.75, rounded as the scorer rounds")
        XCTAssertEqual(HVACPictureLookScore.points(0.93), 25)
        XCTAssertEqual(HVACPictureLookScore.points(1.0), 25)
    }

    func testTheThresholdsAreThoseOfTheMeasureAtFifty() {
        XCTAssertEqual(HVACPictureLookScoreConstants.lookForNoPoints, 0.55)
        XCTAssertEqual(HVACPictureLookScoreConstants.lookForAllPointsFor, 0.93)
        XCTAssertEqual(HVACPictureLookScoreConstants.lookForAllPointsAgainst, 0.19)
        XCTAssertEqual(HVACPictureLookScoreConstants.points, 25)
    }

    func testNoPointsWithoutALook() {
        XCTAssertEqual(HVACPictureLookScore.points(nil), 0)
        XCTAssertEqual(HVACPictureLookScore.points(.nan), 0)
    }
}
