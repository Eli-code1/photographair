import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentDirectionFormTests: XCTestCase {
    func testAnExistingVentOpensOnItsChoice() throws {
        let vent = try makeVent(pattern: .fourWay, direction: nil)
        let form = VentDirectionForm(vent: vent)
        XCTAssertEqual(form.selection, .choice(.toAllSides, side: nil))
        XCTAssertEqual(form.choices.first, .straightDown)
        XCTAssertFalse(form.isEdited)
        XCTAssertEqual(form.applied(to: vent), vent)
    }

    func testCustomIsKeptUnlessSomethingElseIsPicked() throws {
        let vent = try makeVent(pattern: .linear, direction: CodableVector3(x: 0.3, y: -1, z: 0.2))
        var form = VentDirectionForm(vent: vent)
        XCTAssertEqual(form.selection, .custom)
        XCTAssertEqual(form.selection.title, "Custom")
        XCTAssertEqual(form.applied(to: vent), vent)
        form.choose(.straightDown)
        let updated = form.applied(to: vent)
        XCTAssertEqual(updated.dischargePattern, .downward)
        XCTAssertNil(updated.direction)
    }

    func testAValueCloseToAChoiceIsKeptExactlyWhenNothingIsPicked() throws {
        let nearlyRight = simd_quatf(angle: 5 * .pi / 180, axis: SIMD3(0, 1, 0)).act(SIMD3<Float>(0, 0, 1))
        let vent = try makeVent(pattern: .linear, direction: CodableVector3(nearlyRight))
        let form = VentDirectionForm(vent: vent)
        XCTAssertEqual(form.selection, .choice(.toOneSide, side: .right))
        XCTAssertEqual(form.applied(to: vent), vent)
    }

    func testChoosingASideChoiceStartsAtTheTopAndKeepsAPickedSide() throws {
        var form = VentDirectionForm(vent: try makeVent(pattern: .unknown, direction: nil))
        XCTAssertEqual(form.selection, .choice(.notSure, side: nil))
        form.choose(.toOneSide)
        XCTAssertEqual(form.side, .top)
        form.pickSide(.bottomLeft)
        form.choose(.toTwoSides)
        XCTAssertEqual(form.selection, .choice(.toTwoSides, side: .bottomLeft))
        form.choose(.straightDown)
        XCTAssertNil(form.side)
        form.pickSide(.left)
        XCTAssertEqual(form.selection, .choice(.straightDown, side: nil), "A side means nothing for straight down.")
    }

    func testPickedChoiceAndSideAreStoredAndReadBack() throws {
        let vent = try makeVent(pattern: .fourWay, direction: nil)
        var form = VentDirectionForm(vent: vent)
        form.choose(.toOneSide)
        form.pickSide(.right)
        let saved = form.applied(to: vent)
        XCTAssertEqual(saved.dischargePattern, .linear)
        XCTAssertEqual(VentDirectionForm(vent: saved).selection, .choice(.toOneSide, side: .right))
    }

    func testPictureShowsArrowsForTheChoice() {
        XCTAssertEqual(VentDirectionPicture.make(for: .choice(.straightDown, side: nil), surface: .ceiling), VentDirectionPicture(view: .ceilingFromSide, arrows: [SIMD2(0, -1)]))
        XCTAssertEqual(VentDirectionPicture.make(for: .choice(.toTwoSides, side: .top), surface: .ceiling).arrows.count, 2)
        XCTAssertEqual(VentDirectionPicture.make(for: .choice(.alongWallLeft, side: nil), surface: .wall).view, .wallFromFront)
        XCTAssertEqual(VentDirectionPicture.make(for: .custom, surface: .wall).arrows, [])
        XCTAssertEqual(VentDirectionPicture.make(for: .choice(.notSure, side: nil), surface: .floor), VentDirectionPicture(view: .floorFromSide, arrows: []))
    }

    func testDialShowsTheNearestWallsWithPlainLabels() throws {
        let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
        let vent = try XCTUnwrap(bundle.annotations.hvac.first { $0.type == .supply })
        let frame = VentDirectionFrame(vent: vent)
        let landmarks = VentDialLandmarks.landmarks(ventPosition: vent.transform.position, frame: frame, geometry: bundle.geometry)
        XCTAssertEqual(landmarks.count, 4)
        XCTAssertEqual(landmarks.map(\.distanceMeters), landmarks.map(\.distanceMeters).sorted())
        XCTAssertTrue(landmarks.contains { $0.label == "Door wall" })
        for landmark in landmarks {
            XCTAssertEqual(simd_length(landmark.dialPoint), 1, accuracy: 1e-4)
        }
        XCTAssertEqual(VentDialLandmarks.landmarks(ventPosition: vent.transform.position, frame: frame, geometry: nil), [])
    }

    func testDialPositionNamesMentionAWallInThatDirection() {
        let landmarks = [VentDialLandmark(label: "Door wall", dialPoint: SIMD2(1, 0), distanceMeters: 2)]
        XCTAssertEqual(VentDialLandmarks.name(of: .right, landmarks: landmarks), "Right, door wall")
        XCTAssertEqual(VentDialLandmarks.name(of: .topRight, landmarks: landmarks), "Top right")
        XCTAssertEqual(VentDialLandmarks.label(hasDoor: true, hasWindow: true), "Door and window wall")
        XCTAssertEqual(VentDialLandmarks.label(hasDoor: false, hasWindow: true), "Window wall")
        XCTAssertEqual(VentDialLandmarks.label(hasDoor: false, hasWindow: false), "Wall")
    }

    private func makeVent(pattern: DischargePattern, direction: CodableVector3?) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform(translation: SIMD3(1, 2.9, -1)),
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            direction: direction,
            dischargePattern: pattern,
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }
}
