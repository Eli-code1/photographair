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
        XCTAssertEqual(OwnCameraPicture.source(verdict: .black, way: .sceneBackground, always: false), .own(.sceneBackground))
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
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay", "sceneBackground"]), .sceneBackground)
        XCTAssertEqual(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay", "layerUnderView"]), .layerUnderView)
        XCTAssertNil(OwnCameraPicture.way(arguments: ["app", "-ownPictureWay", "none"]))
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
