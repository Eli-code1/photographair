import XCTest
@testable import IndoorAirMapperCore

final class RoomMetadataFormTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_790_000_000)
    private let later = Date(timeIntervalSince1970: 1_790_000_600)

    private func makeRoom() -> RoomRecord {
        RoomRecord(projectID: UUID(), name: "Room 101", createdAt: created, updatedAt: created)
    }

    func testValuesStartFromTheRoomWithEmptyTextForMissingFields() {
        var room = makeRoom()
        room.approximateOccupancy = 24
        room.doorState = .partiallyOpen
        let values = RoomMetadataFormValues(room: room)
        XCTAssertEqual(values.name, "Room 101")
        XCTAssertEqual(values.roomNumber, "")
        XCTAssertEqual(values.occupancyText, "24")
        XCTAssertEqual(values.doorState, .partiallyOpen)
        XCTAssertEqual(values.windowState, .unknown)
        XCTAssertEqual(values.hvacOperatingState, .unknown)
    }

    func testUnchangedValuesReturnTheRoomUntouched() {
        let room = makeRoom()
        let result = RoomMetadataForm.updatedRoom(room, with: RoomMetadataFormValues(room: room), now: later)
        XCTAssertEqual(result, room)
    }

    func testChangedValuesAreTrimmedAppliedAndBumpUpdatedAt() {
        let room = makeRoom()
        var values = RoomMetadataFormValues(room: room)
        values.name = "  Lab 3  "
        values.roomNumber = " 214 "
        values.occupancyText = " 24 "
        values.activity = "Classroom / seated"
        values.notes = "Door propped open."
        values.doorState = .open
        values.windowState = .closed
        values.hvacOperatingState = .on

        let result = RoomMetadataForm.updatedRoom(room, with: values, now: later)
        XCTAssertEqual(result?.name, "Lab 3")
        XCTAssertEqual(result?.roomNumber, "214")
        XCTAssertEqual(result?.approximateOccupancy, 24)
        XCTAssertEqual(result?.activity, "Classroom / seated")
        XCTAssertEqual(result?.notes, "Door propped open.")
        XCTAssertEqual(result?.doorState, .open)
        XCTAssertEqual(result?.windowState, .closed)
        XCTAssertEqual(result?.hvacOperatingState, .on)
        XCTAssertEqual(result?.updatedAt, later)
        XCTAssertEqual(result?.createdAt, created)
    }

    func testEmptyNameIsBlocking() {
        let room = makeRoom()
        var values = RoomMetadataFormValues(room: room)
        values.name = "   "
        XCTAssertEqual(RoomMetadataForm.issues(for: values), [.nameRequired])
        XCTAssertNil(RoomMetadataForm.updatedRoom(room, with: values, now: later))
    }

    func testOccupancyMustBeAWholeNumberOfZeroOrMore() {
        var values = RoomMetadataFormValues(room: makeRoom())
        for text in ["abc", "2.5", "-3"] {
            values.occupancyText = text
            XCTAssertEqual(RoomMetadataForm.issues(for: values), [.occupancyNotAWholeNumber], text)
            XCTAssertNil(RoomMetadataForm.updatedRoom(makeRoom(), with: values, now: later), text)
        }
        values.occupancyText = "0"
        XCTAssertEqual(RoomMetadataForm.issues(for: values), [])
    }

    func testClearingOccupancyStoresNil() {
        var room = makeRoom()
        room.approximateOccupancy = 24
        var values = RoomMetadataFormValues(room: room)
        values.occupancyText = ""
        XCTAssertNil(RoomMetadataForm.updatedRoom(room, with: values, now: later)?.approximateOccupancy)
    }

    func testIssueMessagesArePlainLanguage() {
        // Audit H10: other fields no longer wait on the name.
        XCTAssertEqual(RoomMetadataForm.message(for: .nameRequired), "Enter a room name. Until then the room keeps the name it had.")
        XCTAssertEqual(RoomMetadataForm.message(for: .occupancyNotAWholeNumber), "Enter the approximate number of occupants as a whole number, for example 24.")
    }

    /// Building and floor are not asked any more (owner decision), but a value an older room
    /// already has is kept when the form saves.
    func testBuildingAndFloorAreNotInTheFormAndOldValuesAreKeptOnSave() {
        var room = makeRoom()
        room.building = "Engineering Hall"
        room.floor = "2"
        var values = RoomMetadataFormValues(room: room)
        values.roomNumber = "214"
        let result = RoomMetadataForm.updatedRoom(room, with: values, now: later)
        XCTAssertEqual(result?.building, "Engineering Hall")
        XCTAssertEqual(result?.floor, "2")
        XCTAssertEqual(result?.roomNumber, "214")
        XCTAssertFalse(String(describing: values).contains("building"))
        XCTAssertFalse(String(describing: values).contains("floor"))
    }

    /// The owner could not tell that "HVAC appears" asked whether the system is running.
    func testQuestionsAreFullSentences() {
        XCTAssertEqual(RoomMetadataForm.hvacQuestion, "Is the heating or air conditioning running right now?")
        XCTAssertEqual(RoomMetadataForm.doorQuestion, "Are the doors open?")
        XCTAssertEqual(RoomMetadataForm.windowQuestion, "Are the windows open?")
    }

    /// Plain choices, mapped one to one to the stored cases, so stored values do not change.
    func testChoicesMapToTheStoredCases() {
        XCTAssertEqual(RoomMetadataForm.hvacChoices, [.on, .off, .unknown])
        XCTAssertEqual(RoomMetadataForm.hvacChoices.map(RoomMetadataForm.title(for:)), ["Running", "Not Running", "Not Sure"])
        XCTAssertEqual(Set(RoomMetadataForm.hvacChoices), Set(HVACOperatingState.allCases))
        XCTAssertEqual(RoomMetadataForm.openingChoices, [.open, .partiallyOpen, .closed, .unknown])
        XCTAssertEqual(RoomMetadataForm.openingChoices.map(RoomMetadataForm.title(for:)), ["Open", "Partly Open", "Closed", "Not Sure"])
        XCTAssertEqual(Set(RoomMetadataForm.openingChoices), Set(OpeningState.allCases))
    }
}
