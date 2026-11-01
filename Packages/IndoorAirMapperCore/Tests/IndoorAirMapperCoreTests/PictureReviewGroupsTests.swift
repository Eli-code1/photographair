import XCTest
@testable import IndoorAirMapperCore

/// Build 75: the Check pictures screen's groups, and which pictures fill their cell.
final class PictureReviewGroupsTests: XCTestCase {
    private func picture(_ path: String, _ kind: SyncFileKind, hash: String? = nil) -> ReviewPicture {
        ReviewPicture(relativePath: path, url: URL(fileURLWithPath: "/room/" + path), sha256: hash ?? path, kind: kind, turnDegrees: 0)
    }

    func testPicturesGoInLabeledGroupsInAFixedOrder() {
        let groups = PictureReview.groups(of: [picture("dataset-frames/a.jpg", .scanPicture), picture("photos/b.jpg", .photo), picture("answered-pictures/c.jpg", .answeredPicture), picture("dataset-frames/d.jpg", .scanPicture)])
        XCTAssertEqual(groups.map(\.kind.title), ["Vent pictures", "Your photos", "Scan pictures"])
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
}
