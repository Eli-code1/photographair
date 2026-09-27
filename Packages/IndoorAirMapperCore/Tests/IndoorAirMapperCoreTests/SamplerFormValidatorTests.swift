import XCTest
@testable import IndoorAirMapperCore

final class SamplerFormValidatorTests: XCTestCase {
    private func values(id: String = "AE-104", type: String? = nil, intake: String = "", cartridge: String = "", notes: String = "") -> SamplerFormValues {
        var values = SamplerFormValues()
        values.samplerID = id
        values.samplerType = type
        values.intakeHeightText = intake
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

    func testDuplicateIDIsCaseAndWhitespaceInsensitiveAndNotBlocking() {
        let issues = SamplerFormValidator.issues(for: values(id: "AE-104"), existingSamplerIDs: ["ae-104 "])
        XCTAssertEqual(issues, [.duplicateSamplerID("AE-104")])
        XCTAssertFalse(SamplerFormValidator.isBlocking(.duplicateSamplerID("AE-104")))
    }

    func testNonDuplicateIDGivesNoIssue() {
        let issues = SamplerFormValidator.issues(for: values(id: "AE-105"), existingSamplerIDs: ["ae-104"])
        XCTAssertTrue(issues.isEmpty)
    }

    func testIntakeHeightNotANumberIsBlocking() {
        let issues = SamplerFormValidator.issues(for: values(intake: "abc"), existingSamplerIDs: [])
        XCTAssertEqual(issues, [.intakeHeightNotANumber])
        XCTAssertTrue(SamplerFormValidator.isBlocking(.intakeHeightNotANumber))
    }

    func testIntakeHeightBelowRangeIsBlocking() {
        let issues = SamplerFormValidator.issues(for: values(intake: "-1"), existingSamplerIDs: [])
        XCTAssertEqual(issues, [.intakeHeightOutOfRange])
    }

    func testIntakeHeightAboveRangeIsBlocking() {
        let issues = SamplerFormValidator.issues(for: values(intake: "12"), existingSamplerIDs: [])
        XCTAssertEqual(issues, [.intakeHeightOutOfRange])
        XCTAssertTrue(SamplerFormValidator.isBlocking(.intakeHeightOutOfRange))
    }

    func testEmptyIntakeTextGivesNoIssue() {
        let issues = SamplerFormValidator.issues(for: values(intake: ""), existingSamplerIDs: [])
        XCTAssertTrue(issues.isEmpty)
    }

    func testValidFormHasNoIssues() {
        let issues = SamplerFormValidator.issues(for: values(intake: "1.24"), existingSamplerIDs: [])
        XCTAssertTrue(issues.isEmpty)
    }
}
