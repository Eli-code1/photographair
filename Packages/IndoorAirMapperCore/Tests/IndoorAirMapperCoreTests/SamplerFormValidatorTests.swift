import XCTest
@testable import IndoorAirMapperCore

final class SamplerFormValidatorTests: XCTestCase {
    private func values(id: String = "AE-104", type: String? = nil, cartridge: String = "", notes: String = "") -> SamplerFormValues {
        var values = SamplerFormValues()
        values.samplerID = id
        values.samplerType = type
        values.cartridgeID = cartridge
        values.notes = notes
        return values
    }

    func testEmptyIDIsRequiredAndBlocking() {
        let issues = SamplerFormValidator.issues(for: values(id: ""), existingSamplerIDs: [])
        XCTAssertEqual(issues, [.samplerIDRequired])
        XCTAssertTrue(issues.allSatisfy(SamplerFormValidator.isBlocking))
    }

    func testWhitespaceOnlyIDIsRequiredAndBlocking() {
        let issues = SamplerFormValidator.issues(for: values(id: "   "), existingSamplerIDs: [])
        XCTAssertEqual(issues, [.samplerIDRequired])
    }

    /// Two samplers with one ID in a room cannot be told apart in samplers.csv (field finding,
    /// room "Room A"), so a duplicate blocks Save.
    func testDuplicateIDIsCaseAndWhitespaceInsensitiveAndBlocking() {
        let issues = SamplerFormValidator.issues(for: values(id: "AE-104"), existingSamplerIDs: ["ae-104 "])
        XCTAssertEqual(issues, [.duplicateSamplerID("AE-104")])
        XCTAssertTrue(SamplerFormValidator.isBlocking(.duplicateSamplerID("AE-104")))
        XCTAssertEqual(SamplerFormValidator.message(for: .duplicateSamplerID("A-01")), "A-01 is already used in this room. Give this sampler another ID.")
        XCTAssertEqual(SamplerFormValidator.message(for: .samplerIDRequired), "Enter a sampler ID.")
    }

    func testDuplicatesInAStoredRoomAreListedWithAPlainLine() {
        XCTAssertEqual(SamplerFormValidator.duplicateIDs(in: ["test", "A-1", " Test", "B", "b", "b"]), ["test", "B"])
        XCTAssertEqual(SamplerFormValidator.duplicateIDs(in: ["A", "B"]), [])
        XCTAssertEqual(SamplerFormValidator.duplicateLine(id: "test", count: 2), "Two samplers share the ID test")
        XCTAssertEqual(SamplerFormValidator.duplicateLine(id: "b", count: 3), "3 samplers share the ID b")
    }

    func testNonDuplicateIDGivesNoIssue() {
        let issues = SamplerFormValidator.issues(for: values(id: "AE-105"), existingSamplerIDs: ["ae-104"])
        XCTAssertTrue(issues.isEmpty)
    }

    func testValidFormHasNoIssues() {
        let issues = SamplerFormValidator.issues(for: values(type: "Apollo"), existingSamplerIDs: [])
        XCTAssertTrue(issues.isEmpty)
    }

    /// The owner's lab uses AerosolSense and InBios Apollo samplers, and since task 105 the OOTA
    /// (designed by a member of the lab); anything else is typed. The usual sampler stays the default.
    func testKnownSamplerTypesAreTheLabsThreePlusOther() {
        XCTAssertEqual(SamplerFormValidator.knownSamplerTypes, ["AerosolSense", "Apollo", "OOTA", "Other"])
        XCTAssertEqual(SamplerFormValidator.defaultSamplerType, "AerosolSense")
        XCTAssertEqual(SamplerFormValues.newPlacement().samplerType, "AerosolSense")
    }

    /// The "Other" field keeps what is typed, spaces included; it is cleaned only when saved.
    func testTypedSamplerTypeIsCleanedOnlyWhenStored() {
        XCTAssertEqual(SamplerTypeChoice.storedValue(forTyped: "  SASS 3100 "), "SASS 3100")
        XCTAssertEqual(SamplerTypeChoice.storedValue(forTyped: " apollo "), "Apollo")
        XCTAssertEqual(SamplerTypeChoice.storedValue(forTyped: "aerosol sense"), "AerosolSense")
        XCTAssertNil(SamplerTypeChoice.storedValue(forTyped: "   "))
        XCTAssertNil(SamplerTypeChoice.storedValue(forTyped: nil))
    }

    func testSamplerTypeChoiceMapsStoredTypes() {
        XCTAssertEqual(SamplerTypeChoice(samplerType: "AerosolSense"), .aerosolSense)
        XCTAssertEqual(SamplerTypeChoice(samplerType: "Apollo"), .apollo)
        XCTAssertEqual(SamplerTypeChoice(samplerType: "SASS 3100"), .other)
        XCTAssertEqual(SamplerTypeChoice(samplerType: nil), .other)
        XCTAssertEqual(SamplerTypeChoice.aerosolSense.storedType(otherText: "x"), "AerosolSense")
        XCTAssertEqual(SamplerTypeChoice.other.storedType(otherText: "  SASS 3100 "), "SASS 3100")
        XCTAssertNil(SamplerTypeChoice.other.storedType(otherText: "  "))
        XCTAssertEqual(SamplerTypeChoice.other.otherText(from: "SASS 3100"), "SASS 3100")
        XCTAssertEqual(SamplerTypeChoice.other.otherText(from: nil), "")
    }
}
