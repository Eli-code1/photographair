import XCTest
@testable import IndoorAirMapperCore

final class ExportNamingTests: XCTestCase {
    private let prefix = "IndoorAirMapper-"

    func testArchiveNameForEngineering214() {
        XCTAssertEqual(ExportNaming.archiveBaseName(projectName: "Engineering 214") + ".zip", "IndoorAirMapper-Engineering214.zip")
    }

    func testHostileProjectNameKeepsOnlyLettersDigitsAndHyphens() {
        let name = ExportNaming.archiveBaseName(projectName: "Eng/214: \"Lab\"")
        XCTAssertTrue(name.hasPrefix(prefix))
        let rest = name.dropFirst(prefix.count)
        XCTAssertFalse(rest.isEmpty)
        XCTAssertTrue(rest.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" }, "got \(name)")
        XCTAssertEqual(name, "IndoorAirMapper-Eng214Lab")
    }

    func testEmptyOrSymbolOnlyNameFallsBackToProject() {
        XCTAssertEqual(ExportNaming.archiveBaseName(projectName: ""), "IndoorAirMapper-Project")
        XCTAssertEqual(ExportNaming.archiveBaseName(projectName: "  /:*?\"<>| "), "IndoorAirMapper-Project")
        XCTAssertEqual(ExportNaming.archiveBaseName(projectName: "\u{1F9EA}\u{1F32C}"), "IndoorAirMapper-Project")
    }

    func testAccentsAreFoldedAndLengthIsBounded() {
        XCTAssertEqual(ExportNaming.archiveBaseName(projectName: "Caf\u{E9} Lab"), "IndoorAirMapper-CafeLab")
        let long = ExportNaming.archiveBaseName(projectName: String(repeating: "a", count: 500))
        XCTAssertLessThanOrEqual(long.count, prefix.count + 64)
    }

    func testRoomFolderName() {
        let room = makeRoom("Room 214")
        XCTAssertEqual(ExportNaming.roomFolderNames(for: [room])[room.id], "room-214")
    }

    func testDuplicateRoomNamesGetNumberedSuffixes() {
        let first = makeRoom("Room 214")
        let second = makeRoom("Room 214")
        let third = makeRoom("room 214")
        let names = ExportNaming.roomFolderNames(for: [first, second, third])
        XCTAssertEqual(names[first.id], "room-214")
        XCTAssertEqual(names[second.id], "room-214-2")
        XCTAssertEqual(names[third.id], "room-214-3")
    }

    func testSuffixNeverCollidesWithARoomNamedLikeASuffix() {
        let rooms = [makeRoom("Room 214"), makeRoom("Room 214 2"), makeRoom("Room 214")]
        let names = ExportNaming.roomFolderNames(for: rooms)
        XCTAssertEqual(Set(names.values).count, 3)
    }

    func testHostileAndEmptyRoomNamesGiveSafeFolders() {
        let hostile = makeRoom("../..//Lab \"A\", 2nd: \u{1F9EA}")
        let symbols = makeRoom("///")
        let names = ExportNaming.roomFolderNames(for: [hostile, symbols])
        XCTAssertEqual(names[hostile.id], "lab-a-2nd")
        XCTAssertEqual(names[symbols.id], "room")
    }

    func testWindowsDeviceNamesBecomeUsableRoomFolders() {
        let rooms = ["NUL", "COM9", "LPT1", "Room NUL", "aux"].map(makeRoom)
        let names = ExportNaming.roomFolderNames(for: rooms)
        XCTAssertEqual(rooms.compactMap { names[$0.id] }, ["room-nul", "room-com9", "room-lpt1", "room-nul-2", "room-aux"])
    }

    private func makeRoom(_ name: String) -> RoomRecord {
        RoomRecord(projectID: UUID(), name: name, createdAt: PersistenceFixtures.start, updatedAt: PersistenceFixtures.start)
    }
}
