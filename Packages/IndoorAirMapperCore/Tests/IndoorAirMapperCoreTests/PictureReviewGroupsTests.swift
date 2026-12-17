import XCTest
@testable import IndoorAirMapperCore

/// Build 75: the Check pictures screen's groups, and which pictures fill their cell.
final class PictureReviewGroupsTests: XCTestCase {
    private func picture(_ path: String, _ kind: SyncFileKind, hash: String? = nil) -> ReviewPicture {
        ReviewPicture(relativePath: path, url: URL(fileURLWithPath: "/room/" + path), sha256: hash ?? path, kind: kind, turnDegrees: 0)
    }

    func testPicturesGoInLabeledGroupsInAFixedOrder() {
        let groups = PictureReview.groups(of: [picture("dataset-frames/a.jpg", .scanPicture), picture("photos/b.jpg", .photo), picture("answered-pictures/c.jpg", .answeredPicture), picture("dataset-frames/d.jpg", .scanPicture)])
        XCTAssertEqual(groups.map(\.kind.title), ["Vent pictures", "Your pictures", "Scan pictures"])
        XCTAssertEqual(groups.map { $0.pictures.map(\.relativePath) }, [["answered-pictures/c.jpg"], ["photos/b.jpg"], ["dataset-frames/a.jpg", "dataset-frames/d.jpg"]])
    }

    func testAnEmptyGroupIsLeftOut() {
        XCTAssertEqual(PictureReview.groups(of: [picture("dataset-frames/a.jpg", .scanPicture)]).map(\.kind), [.scan])
        XCTAssertEqual(PictureReview.groups(of: []), [])
    }

    func testAVentAsThreeDifferentFilesStaysThreeTiles() {
        let groups = PictureReview.groups(of: [picture("answered-pictures/v.jpg", .answeredPicture), picture("photos/v.jpg", .photo), picture("dataset-frames/v.jpg", .scanPicture)])
        XCTAssertEqual(groups.flatMap(\.pictures).count, 3)
    }

    /// Each answer about a candidate keeps its own copy of the candidate's picture. The mark goes by
    /// the bytes, so one tile decides for every copy.
    func testTheSameBytesAreOneTile() {
        let groups = PictureReview.groups(of: [picture("answered-pictures/one.jpg", .answeredPicture, hash: "same"), picture("answered-pictures/two.jpg", .answeredPicture, hash: "same"), picture("dataset-frames/three.jpg", .scanPicture, hash: "same"), picture("dataset-frames/four.jpg", .scanPicture, hash: "other")])
        XCTAssertEqual(groups.flatMap(\.pictures).map(\.relativePath), ["answered-pictures/one.jpg", "dataset-frames/four.jpg"])
    }

    /// The card and the screen say one number: a copy isn't counted twice.
    func testTheCountIsTheTilesOfTheScreen() {
        let pictures = [picture("answered-pictures/one.jpg", .answeredPicture, hash: "same"), picture("answered-pictures/two.jpg", .answeredPicture, hash: "same"), picture("dataset-frames/three.jpg", .scanPicture, hash: "same"), picture("dataset-frames/four.jpg", .scanPicture, hash: "other")]
        XCTAssertEqual(PictureReview.tiles(of: pictures).map(\.relativePath), PictureReview.groups(of: pictures).flatMap(\.pictures).map(\.relativePath))
        XCTAssertEqual(PictureReview.tiles(of: pictures).count, 2)
        XCTAssertEqual(PictureReview.tiles(of: []).count, 0)
    }

    /// From real files: three copies of one vent's picture and one other picture wait as two tiles.
    func testARoomFolderWithCopiesWaitsAsOneTileEach() throws {
        let room = FileManager.default.temporaryDirectory.appendingPathComponent("tiles-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: room) }
        let vents = room.appendingPathComponent(HVACAnsweredPictures.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: vents, withIntermediateDirectories: true)
        for name in ["one", "two", "three"] {
            try Data("the same picture".utf8).write(to: vents.appendingPathComponent(name + ".jpg"))
            try Data("{}".utf8).write(to: vents.appendingPathComponent(name + ".json"))
        }
        try Data("another picture".utf8).write(to: vents.appendingPathComponent("four.jpg"))
        try Data("{}".utf8).write(to: vents.appendingPathComponent("four.json"))
        let waiting = PictureReview.waiting(inRoomDirectory: room)
        XCTAssertEqual(waiting.count, 4, "every copy is a file")
        XCTAssertEqual(PictureReview.tiles(of: waiting).count, 2)
    }

    func testAVentCropShowsWholeAndTheOthersFill() {
        XCTAssertFalse(picture("answered-pictures/a.jpg", .answeredPicture).fillsItsTile)
        XCTAssertTrue(picture("dataset-frames/a.jpg", .scanPicture).fillsItsTile)
        XCTAssertTrue(picture("photos/a.jpg", .photo).fillsItsTile)
    }

    func testTheGroupTitlesAreInTheWordChecks() {
        for kind in PictureReviewGroup.Kind.allCases {
            XCTAssertTrue(AppMessage.roomPictureCheck.texts.contains(kind.title), kind.title)
        }
    }

    /// Task b119: the owner, build 91: pictures answered Not a Vent show under Scan pictures, not as vents.
    func testAPictureAnsweredNotAVentShowsWithTheScanPictures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("b119-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func answered(_ name: String, outcome: String) throws -> ReviewPicture {
            let url = folder.appendingPathComponent(name + ".jpg")
            try Data([1]).write(to: url)
            try Data(#"{"outcome":"\#(outcome)","schemaVersion":1}"#.utf8).write(to: folder.appendingPathComponent(name + ".json"))
            return ReviewPicture(relativePath: "answered-pictures/\(name).jpg", url: url, sha256: name, kind: .answeredPicture, turnDegrees: 0)
        }
        let notAVent = try answered("no", outcome: HVACAnswerOutcome.rejected.rawValue)
        let vent = try answered("yes", outcome: HVACAnswerOutcome.confirmed.rawValue)
        let groups = PictureReview.groups(of: [notAVent, vent, picture("dataset-frames/a.jpg", .scanPicture)])
        XCTAssertEqual(groups.map(\.kind), [.vent, .scan])
        XCTAssertEqual(groups.map { $0.pictures.map(\.relativePath) }, [["answered-pictures/yes.jpg"], ["answered-pictures/no.jpg", "dataset-frames/a.jpg"]])
    }
}
