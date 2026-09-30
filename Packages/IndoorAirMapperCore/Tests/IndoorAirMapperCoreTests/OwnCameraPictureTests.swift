import XCTest
@testable import IndoorAirMapperCore

/// Which picture the annotation screen shows: RealityKit's camera picture, or one the app draws
/// itself from the frames of the session when RealityKit's picture is black.
final class OwnCameraPictureTests: XCTestCase {
    func testAFinePictureIsLeftAlone() {
        XCTAssertEqual(OwnCameraPicture.source(verdict: .fine, way: .layerUnderView, always: false), .realityKit)
        XCTAssertEqual(OwnCameraPicture.source(verdict: .watching, way: .layerUnderView, always: false), .realityKit)
    }

    func testABlackPictureIsDrawnByTheApp() {
        XCTAssertEqual(OwnCameraPicture.source(verdict: .black, way: .layerUnderView, always: false), .own(.layerUnderView))
    }

    func testWithoutAWayABlackPictureStaysAsItIs() {
        XCTAssertEqual(OwnCameraPicture.source(verdict: .black, way: nil, always: false), .realityKit)
    }

    func testAlwaysDrawsTheAppsPictureFromTheStart() {
        // For the self test: how the app's picture lines up where RealityKit's is fine.
        XCTAssertEqual(OwnCameraPicture.source(verdict: .watching, way: .layerUnderView, always: true), .own(.layerUnderView))
        XCTAssertEqual(OwnCameraPicture.source(verdict: .watching, way: nil, always: true), .realityKit)
    }

    func testTheWayCanBeChosenAtLaunch() {
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay", "layerUnderView"]), .layerUnderView)
        XCTAssertNil(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay", "none"]))
    }

    func testTheAppDrawsItsPictureInALayerUnderTheView() {
        // Measured on the owner's iPad Pro 12.9 on 2026-09-30, in the black state: the layer
        // under the view showed the camera image in its place (agreement 0.661, the cross
        // 2.1 pt off). The picture on a plane in the scene was not in its place (0.519), and a
        // new camera view was black too.
        XCTAssertEqual(OwnCameraPicture.wayOfTheApp, .layerUnderView)
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app"]), .layerUnderView)
    }

    func testWithoutAChoiceTheWayOfTheAppIsTaken() {
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app"]), OwnCameraPicture.wayOfTheApp)
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay"]), OwnCameraPicture.wayOfTheApp)
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay", "sideways"]), OwnCameraPicture.wayOfTheApp)
    }

    func testTheRecordingNamesThePicture() {
        XCTAssertEqual(OwnCameraPicture.Source.realityKit.recordName, "realityKit")
        XCTAssertEqual(OwnCameraPicture.Source.own(.layerUnderView).recordName, "own.layerUnderView")
    }
}
