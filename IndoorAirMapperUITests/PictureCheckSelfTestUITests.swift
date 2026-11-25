import XCTest

/// Task 94 (code audit TEST-1): every other test of Review Pictures swaps in stand-ins for the checks. This one runs the
/// real people check (the shipped RF-DETR model) and the real text check (Vision) on committed pictures
/// (`PictureCheckFixtures`, sources in SOURCES.md there), through the app's `-pictureCheckSelfTest`, so a wrong class
/// number, pixel order or output read fails here.
@MainActor
final class PictureCheckSelfTestUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func fixture(_ name: String) -> URL? {
        let parts = name.split(separator: ".")
        return Bundle(for: Self.self).url(forResource: String(parts[0]), withExtension: String(parts[1]))
    }

    /// Runs the checks on the named pictures and returns each one's line ("wall.jpg: people=clear text=0").
    private func lines(for names: [String]) throws -> [String: String] {
        let urls = try names.map { try XCTUnwrap(fixture($0), "\($0) is in the test bundle") }
        let folder = urls[0].deletingLastPathComponent()
        XCTAssertTrue(urls.allSatisfy { $0.deletingLastPathComponent() == folder })
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-pictureCheckSelfTest", folder.path, names.joined(separator: ",")]
        app.launch()
        let done = app.descendants(matching: .any).matching(identifier: "pictureCheck.done").firstMatch
        XCTAssertTrue(done.waitUntilExists(timeout: 300), "the checks finished")
        var found: [String: String] = [:]
        for name in names {
            found[name] = app.descendants(matching: .any).matching(identifier: "pictureCheck.\(name)").firstMatch.label
        }
        return found
    }

    func testTheRealChecksLetAPlainWallGoAndHoldASign() throws {
        let found = try lines(for: ["wall.jpg", "sign.jpg"])
        XCTAssertEqual(found["wall.jpg"], "wall.jpg: people=clear text=0", "a plain wall: no one, no words")
        let sign = try XCTUnwrap(found["sign.jpg"])
        XCTAssertTrue(sign.hasPrefix("sign.jpg: people=clear text="), sign)
        let boxes = Int(sign.components(separatedBy: "text=").last ?? "") ?? 0
        XCTAssertGreaterThan(boxes, 0, "the printed words are found, so the sign stays: \(sign)")
    }

    func testTheRealPeopleCheckHoldsAPictureWithAPerson() throws {
        guard fixture("person.jpg") != nil else {
            throw XCTSkip("person.jpg waits for a public domain photo Eli approves (task 94 report)")
        }
        let found = try lines(for: ["person.jpg"])
        XCTAssertTrue(found["person.jpg"]?.hasPrefix("person.jpg: people=held") == true, found["person.jpg"] ?? "none")
    }
}
