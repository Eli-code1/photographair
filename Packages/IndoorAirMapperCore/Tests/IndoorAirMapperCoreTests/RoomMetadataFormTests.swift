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
        values.building = "Engineering"
        values.floor = "   "
        values.occupancyText = " 24 "
        values.activity = "Classroom / seated"
        values.notes = "Door propped open."
        values.doorState = .open
        values.windowState = .closed
        values.hvacOperatingState = .on

        let result = RoomMetadataForm.updatedRoom(room, with: values, now: later)
        XCTAssertEqual(result?.name, "Lab 3")
        XCTAssertEqual(result?.roomNumber, "214")
        XCTAssertEqual(result?.building, "Engineering")
        XCTAssertNil(result?.floor)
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
        XCTAssertEqual(RoomMetadataForm.message(for: .nameRequired), "Enter a room name. Other changes are saved once the room has a name.")
        XCTAssertEqual(RoomMetadataForm.message(for: .occupancyNotAWholeNumber), "Enter the approximate number of occupants as a whole number, for example 24.")
    }

    func testStateTitles() {
        XCTAssertEqual(OpeningState.allCases.map(RoomMetadataForm.title(for:)), ["Open", "Closed", "Partially open", "Unknown"])
        XCTAssertEqual(HVACOperatingState.allCases.map(RoomMetadataForm.title(for:)), ["On", "Off", "Unknown"])
    }
}
