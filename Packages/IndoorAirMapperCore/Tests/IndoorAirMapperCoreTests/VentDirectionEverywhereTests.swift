import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 29 fix round 1: the direction control in every form that makes or edits a vent, and a
/// vent that is not a supply never keeps a direction.
final class VentDirectionEverywhereTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private let candidate = HVACCandidate(
        center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
        widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.02,
        meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable,
        widthDirection: CodableVector3(x: 0.6, y: 0, z: 0.8)
    )
    private let score = HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling)

    private func makeEditor() async throws -> AnnotationEditor {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        return editor
    }

    // MARK: Not a supply, no direction

    func testASupplyChangedToAReturnInTheSameSheetKeepsNoDirection() throws {
        let supply = HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform.planeAligned(center: SIMD3(1, 2.9, -1), normal: SIMD3(0, -1, 0)),
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Support.date, updatedAt: Support.date,
            provenance: Support.manualProvenance
        )
        var form = ReviewHVACForm(hvac: supply)
        form.direction.choose(.toOneSide)
        form.direction.pickSide(.right)
        XCTAssertNotNil(form.applied(to: supply).direction, "a supply keeps its side")
        form.type = .returnAir
        let saved = form.applied(to: supply)
        XCTAssertEqual(saved.type, .returnAir)
        XCTAssertNil(saved.direction)
        XCTAssertEqual(saved.dischargePattern, .unknown)
    }

    func testEverySavePathDropsTheDirectionOfAVentThatIsNotASupply() async throws {
        let editor = try await makeEditor()
        let blowing = CodableVector3(x: 1, y: 0, z: 0)
        let placed = try await editor.addManualHVAC(type: .returnAir, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, dischargePattern: .linear, direction: blowing)
        XCTAssertNil(placed.direction)
        XCTAssertEqual(placed.dischargePattern, .unknown)

        let confirmed = try await editor.confirmCandidate(candidate, score: score, type: .exhaust, dischargePattern: .fourWay, direction: blowing, now: Support.date)
        XCTAssertNil(confirmed.direction)
        XCTAssertEqual(confirmed.dischargePattern, .unknown)

        var changed = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, dischargePattern: .linear, direction: blowing)
        XCTAssertEqual(changed.direction, blowing, "a supply keeps it")
        changed.type = .returnAir
        try await editor.updateHVAC(changed, now: Support.date)
        let stored = await editor.current.hvac.first { $0.id == changed.id }
        XCTAssertNil(stored?.direction)
        XCTAssertEqual(stored?.dischargePattern, .unknown)
    }

    func testStoredValuesForATypeKeepOnlyASuppliesDirection() {
        let values = VentDirectionStoredValues(dischargePattern: .linear, direction: CodableVector3(x: 0, y: 0, z: 1))
        XCTAssertEqual(values.forType(.supply), values)
        for type in [HVACType.returnAir, .exhaust, .unknown] {
            XCTAssertEqual(values.forType(type), .none)
        }
        XCTAssertEqual(VentDirectionStoredValues.none, VentDirectionStoredValues(dischargePattern: .unknown, direction: nil))
    }

    // MARK: New placements

    func testANewPlacementStartsOnNotSureOnItsSurface() throws {
        let wall = SIMD3<Float>(-1, 0, 0)
        let form = VentDirectionForm.newPlacement(transform: try SpatialTransform.planeAligned(center: SIMD3(3, 0.3, 0), normal: wall), normal: wall)
        XCTAssertEqual(form.frame.surface, .wall)
        XCTAssertEqual(form.selection, .choice(.notSure, side: nil))
        XCTAssertEqual(form.storedValues, .none)
        let unmeasured = VentDirectionForm.newPlacement(transform: try SpatialTransform(translation: SIMD3(0, 2.9, 0)), normal: nil)
        XCTAssertEqual(unmeasured.frame.surface, .ceiling)
    }

    func testAPlacedSupplyOpensOnTheChoiceMadeWhenItWasPlaced() async throws {
        let editor = try await makeEditor()
        let wall = SIMD3<Float>(-1, 0, 0)
        let transform = try SpatialTransform.planeAligned(center: SIMD3(3, 0.3, 0), normal: wall)
        var form = VentDirectionForm.newPlacement(transform: transform, normal: wall)
        form.choose(.outAndUp)
        let values = form.storedValues
        let saved = try await editor.addManualHVAC(type: .supply, transform: transform, surfaceNormal: wall, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, dischargePattern: values.dischargePattern, direction: values.direction)
        XCTAssertEqual(VentDirectionForm(vent: saved).selection, .choice(.outAndUp, side: nil))
    }

    func testAConfirmedCandidateOpensOnTheChoiceAndSideOfTheConfirmSheet() async throws {
        let editor = try await makeEditor()
        var form = VentDirectionForm(candidate: candidate)
        XCTAssertEqual(form.frame.surface, .ceiling)
        form.choose(.toOneSide)
        form.pickSide(.bottomLeft)
        let values = form.storedValues
        let saved = try await editor.confirmCandidate(candidate, score: score, type: .supply, dischargePattern: values.dischargePattern, direction: values.direction, now: Support.date)
        XCTAssertEqual(saved.direction, values.direction)
        XCTAssertEqual(VentDirectionForm(vent: saved).selection, .choice(.toOneSide, side: .bottomLeft), "the sheet's dial and the saved vent's dial agree")
        XCTAssertEqual(saved.transform, try candidate.confirmedTransform())
    }

    func testMeasuringTheSizeKeepsTheChoiceOnTheNewPose() throws {
        let ceiling = SIMD3<Float>(0, -1, 0)
        let first = try SpatialTransform.planeAligned(center: SIMD3(0, 2.9, 0), normal: ceiling)
        var form = VentDirectionForm.newPlacement(transform: first, normal: ceiling)
        form.choose(.toTwoSides)
        form.pickSide(.right)
        let turned = try SpatialTransform.planeAligned(center: SIMD3(0, 2.9, 0), normal: ceiling, widthDirection: SIMD3(0, 0, 1))
        let moved = form.reframed(transform: turned, normal: ceiling)
        XCTAssertEqual(moved.selection, .choice(.toTwoSides, side: .right))
        XCTAssertEqual(moved.frame, VentDirectionFrame(normal: ceiling, widthAxis: SIMD3(0, 0, 1)))
        let onAWall = form.reframed(transform: turned, normal: SIMD3(1, 0, 0))
        XCTAssertEqual(onAWall.selection, .choice(.notSure, side: nil), "a ceiling choice means nothing on a wall")
    }

    // MARK: Review minors

    func testPickingTheMeasuredChoiceByHandIsNoLongerFromTheMeasurement() throws {
        let demo = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
        let eastX = try XCTUnwrap(demo.geometry.boundsMax?.x)
        let normal = SIMD3<Float>(-0.87, 0.48, 0.12)
        let vent = HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform.planeAligned(center: SIMD3(eastX - 0.03, 0.2, 0.5), normal: normal),
            surfaceNormal: CodableVector3(normal),
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Support.date, updatedAt: Support.date,
            provenance: Support.manualProvenance
        )
        var form = VentDirectionForm(vent: vent, geometry: demo.geometry)
        XCTAssertTrue(form.isFromMeasurement)
        form.choose(.outAndUp)
        XCTAssertEqual(form.selection, .choice(.outAndUp, side: nil))
        XCTAssertFalse(form.isFromMeasurement)
        XCTAssertTrue(form.isEdited)
    }
}
