import XCTest
@testable import IndoorAirMapperCore

final class StoreInputValidationTests: XCTestCase {
    func testRequiredNameTrimsAndRejectsBlank() throws {
        XCTAssertEqual(try StoreInputValidation.requiredName("  Room 214\n", what: "Room"), "Room 214")
        XCTAssertThrowsError(try StoreInputValidation.requiredName(" \t ", what: "Room")) { error in
            XCTAssertEqual(error as? PersistenceError, .invalidData(reason: "Room name is required."))
        }
    }

    func testValidatedExtensionAcceptsASCIILettersAndDigitsOnly() throws {
        XCTAssertEqual(try StoreInputValidation.validatedExtension(".heic"), "heic")
        XCTAssertEqual(try StoreInputValidation.validatedExtension("JPG2"), "JPG2")
        for bad in ["", ".", "he/ic", "..", "h\u{E9}ic", "heic "] {
            XCTAssertThrowsError(try StoreInputValidation.validatedExtension(bad), bad)
        }
    }

    func testFileNamingFormatsNumbersWithFixedWidth() {
        XCTAssertEqual(StoreFileNaming.photoPath(number: 4, fileExtension: "heic"), "photos/004.heic")
        XCTAssertEqual(StoreFileNaming.photoPath(number: 1234, fileExtension: "jpg"), "photos/1234.jpg")
        XCTAssertEqual(StoreFileNaming.trainingBaseName(number: 1), "candidate-0001")
        XCTAssertEqual(StoreFileNaming.photosFolder, "photos")
        XCTAssertEqual(StoreFileNaming.trainingFolder, "training")
    }
}
