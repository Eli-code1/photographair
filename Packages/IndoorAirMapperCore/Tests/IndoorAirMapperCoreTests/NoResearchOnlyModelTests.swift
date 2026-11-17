import XCTest
@testable import IndoorAirMapperCore

/// Task b104: Apple's MobileCLIP-S2 weights may be used for research only, and the app goes to the public
/// App Store, so nothing of the model ships (legal-review-2026-11-16-mobileclip.md, docs/MOBILECLIP.md).
/// Candidates carry no look from build 88 on; old files that have one still read (HVACVentLookTests).
final class NoResearchOnlyModelTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every file and folder under a folder of the repository, as paths from that folder.
    private func paths(under folder: String) throws -> [String] {
        let root = repository.appendingPathComponent(folder)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(atPath: root.path))
        return enumerator.compactMap { $0 as? String }
    }

    func testTheAppCarriesNoFileOfTheModel() throws {
        let resources = try paths(under: "IndoorAirMapper/Resources")
        XCTAssertFalse(resources.isEmpty, "the resources folder was found")
        let model = resources.filter { $0.lowercased().contains("mobileclip") }
        XCTAssertEqual(model, [], "no model, prompt vectors or license of MobileCLIP in the app")
    }

    func testNoAppCodeNamesTheModel() throws {
        let sources = try paths(under: "IndoorAirMapper").filter { $0.hasSuffix(".swift") }
        XCTAssertFalse(sources.isEmpty, "the app's code was found")
        for source in sources {
            let text = try String(contentsOf: repository.appendingPathComponent("IndoorAirMapper").appendingPathComponent(source), encoding: .utf8)
            XCTAssertFalse(text.lowercased().contains("mobileclip"), source)
        }
    }

    func testTheProgramThatMadeThePromptVectorsIsGone() {
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.appendingPathComponent("Scripts/MobileCLIPPrompts").path))
    }

    /// Settings > Acknowledgements keeps CAiMIRA and the trademarks; the model's sections and its license
    /// notice go.
    func testAcknowledgementsNameNoResearchOnlyModel() {
        for text in AppMessage.settingsAcknowledgements.texts {
            XCTAssertFalse(text.contains("MobileCLIP"), text)
            XCTAssertFalse(text.contains("Apple Machine Learning Research Model"), text)
            XCTAssertFalse(text.contains("university research only"), text)
        }
        XCTAssertTrue(AppMessage.settingsAcknowledgements.texts.contains(AcknowledgementsText.caimiraNotice))
        XCTAssertTrue(AppMessage.settingsAcknowledgements.texts.contains(AcknowledgementsText.trademarksNotice))
    }

    /// The policy the app shows, and its two public copies, no longer name the model.
    func testThePolicyNamesNoResearchOnlyModel() throws {
        for file in ["IndoorAirMapper/Resources/PrivacyPolicy.md", "docs/PRIVACY-POLICY.md", "docs/photographair-privacy.html"] {
            let text = try String(contentsOf: repository.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.contains("MobileCLIP"), file)
        }
    }
}
