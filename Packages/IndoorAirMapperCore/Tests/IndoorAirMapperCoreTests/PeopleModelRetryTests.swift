import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102. Build 97 on Eli's iPad: the people model's load failed once, during the scan, and that was final for the
/// launch, so every picture became "couldn't check". A failed load is tried again when the camera stops, when a pass
/// starts and when someone opens Review Pictures, three attempts in all, and never while a camera screen shows; the load
/// and its practice wait for the camera to stop.
final class PeopleModelRetryTests: XCTestCase {
    private typealias Rule = PicturePrecheckRule

    func testAFailedLoadIsTriedAgainAtEachMomentWithTheCameraOff() {
        XCTAssertEqual(Rule.peopleModelLoadAttempts, 3)
        for moment in Rule.PeopleModelMoment.allCases {
            XCTAssertTrue(Rule.triesThePeopleModelAgain(at: moment, failed: true, attempts: 1, cameraRuns: false), "\(moment)")
            XCTAssertTrue(Rule.triesThePeopleModelAgain(at: moment, failed: true, attempts: 2, cameraRuns: false), "\(moment)")
        }
        XCTAssertEqual(Set(Rule.PeopleModelMoment.allCases), [.cameraStopped, .passStarts, .reviewPicturesOpened])
    }

    func testItNeverLoopsAndNeverRunsBesideTheCamera() {
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .passStarts, failed: true, attempts: 3, cameraRuns: false), "three attempts in all")
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .reviewPicturesOpened, failed: true, attempts: 1, cameraRuns: true))
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .cameraStopped, failed: false, attempts: 1, cameraRuns: false), "only a failed load")
    }

    /// The places say "couldn't check" for a missing model only once the iPad gave up for this launch, never while it
    /// still loads or will try again.
    func testThePeopleModelCountsAsUnavailableOnlyOnceTheIPadGaveUp() {
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: false, failed: false, attempts: 1), "still loading")
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: false, failed: true, attempts: 1), "it will try again")
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: false, failed: true, attempts: 2))
        XCTAssertTrue(Rule.peopleModelGaveUp(loaded: false, failed: true, attempts: 3))
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: true, failed: false, attempts: 3), "a late load counts")
    }

    // MARK: The camera gate

    func testTheLoadWaitsWhileACameraScreenShows() {
        let gate = CameraOffGate()
        gate.setCameraRuns(true)
        XCTAssertTrue(gate.cameraRuns)
        let passed = expectation(description: "the load went on once the camera stopped")
        let went = OSAllocatedFlag()
        DispatchQueue.global().async {
            let waited = gate.waitUntilTheCameraIsOff()
            XCTAssertTrue(waited, "it says it waited")
            went.set()
            passed.fulfill()
        }
        usleep(100_000)
        XCTAssertFalse(went.isSet, "held while the camera runs")
        gate.setCameraRuns(false)
        wait(for: [passed], timeout: 5)
    }

    func testWithTheCameraOffTheLoadGoesOnAtOnce() {
        let gate = CameraOffGate()
        XCTAssertFalse(gate.cameraRuns)
        XCTAssertFalse(gate.waitUntilTheCameraIsOff(), "nothing to wait for")
    }

    private final class OSAllocatedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }
}
