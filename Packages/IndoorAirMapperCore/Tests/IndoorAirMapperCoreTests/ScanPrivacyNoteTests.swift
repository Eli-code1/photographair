import XCTest
@testable import IndoorAirMapperCore

/// The owner: a note not to photograph people and other things that should not be captured. A scan
/// saves camera pictures, so the note stands before the scan and stays during it.
final class ScanPrivacyNoteTests: XCTestCase {
    func testTheOwnersWordsExactly() {
        XCTAssertEqual(
            ScanPrivacyNote.text,
            "Keep people out of view, and anything with someone's information, like papers, screens and badges: the iPad saves pictures as you scan."
        )
    }

    func testItIsSomethingToKnowInAPlainLine() {
        XCTAssertEqual(AppMessage.scanPrivacyNote.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.scanPrivacyNote.kind.look, .calmLine)
        XCTAssertEqual(AppMessage.scanPrivacyNote.place, .captureScreen)
        XCTAssertEqual(AppMessage.scanPrivacyNote.texts, [ScanPrivacyNote.text])
    }

    func testItKeepsTheVoiceRules() {
        let text = ScanPrivacyNote.text.lowercased()
        for word in ["please", "!", "\u{2014}", "tracking", "frame", "coordinate", "relocalize", "features"] {
            XCTAssertFalse(text.contains(word), "\"\(word)\" in: \(text)")
        }
    }

    /// The note says the iPad saves pictures, so it stands only on a scan that does.
    func testAScanShowsItWhenPicturesOfAnyKindAreSaved() {
        XCTAssertTrue(ScanPrivacyNote.appliesToScan(savesScanPictures: true, searchesForVents: true))
        XCTAssertTrue(ScanPrivacyNote.appliesToScan(savesScanPictures: true, searchesForVents: false))
        XCTAssertTrue(ScanPrivacyNote.appliesToScan(savesScanPictures: false, searchesForVents: true), "pictures of what may be a vent are kept")
        XCTAssertFalse(ScanPrivacyNote.appliesToScan(savesScanPictures: false, searchesForVents: false))
    }

    func testAScanWithTheUsualSwitchesShowsIt() {
        let flags = FeatureFlags.defaults
        XCTAssertTrue(ScanPrivacyNote.appliesToScan(savesScanPictures: flags.datasetFrameCapture, searchesForVents: flags.automaticHVACDetection))
    }
}
