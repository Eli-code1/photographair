import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 29 round 2: "To two sides" is stored as `blowsBothWays`, and one function gives the
/// discharge directions of a vent as a list.
final class VentBlowsBothWaysTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let ceiling = VentDirectionFrame(normal: SIMD3(0, -1, 0), widthAxis: SIMD3(1, 0, 0))

    private func supply(direction: CodableVector3? = nil, bothWays: Bool? = nil, type: HVACType = .supply) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type,
            transform: try SpatialTransform.planeAligned(center: SIMD3(1, 2.9, -1), normal: SIMD3(0, -1, 0)),
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            direction: direction,
            dischargePattern: direction == nil ? .unknown : .linear,
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Support.date, updatedAt: Support.date,
            provenance: Support.manualProvenance,
            blowsBothWays: bothWays
        )
    }

    // MARK: Stored values

    func testToTwoSidesSetsTheFieldAndOtherChoicesDoNot() {
        XCTAssertTrue(VentDirectionMapping.storedValues(for: .toTwoSides, side: .right, frame: ceiling).blowsBothWays)
        for choice in VentDirectionChoice.choices(for: .ceiling) where choice != .toTwoSides {
            XCTAssertFalse(VentDirectionMapping.storedValues(for: choice, side: .right, frame: ceiling).blowsBothWays, "\(choice)")
        }
        XCTAssertFalse(VentDirectionMapping.storedValues(for: .toTwoSides, side: .right, frame: ceiling).forType(.returnAir).blowsBothWays)
    }

    func testTheEditFormWritesTheFieldOnlyWhenItIsTrue() throws {
        let vent = try supply()
        var form = ReviewHVACForm(hvac: vent)
        form.direction.choose(.toTwoSides)
        form.direction.pickSide(.left)
        let twoWays = form.applied(to: vent)
        XCTAssertEqual(twoWays.blowsBothWays, true)
        XCTAssertEqual(VentDirectionForm(vent: twoWays).selection, .choice(.toTwoSides, side: .left))

        var back = ReviewHVACForm(hvac: twoWays)
        back.direction.choose(.toOneSide)
        XCTAssertNil(back.applied(to: twoWays).blowsBothWays, "left out, not false")

        var changed = ReviewHVACForm(hvac: twoWays)
        changed.type = .returnAir
        XCTAssertNil(changed.applied(to: twoWays).blowsBothWays)
    }

    func testEverySavePathStoresTheFieldForASupplyOnly() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let side = CodableVector3(x: 1, y: 0, z: 0)
        let placed = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, dischargePattern: .custom, direction: side, blowsBothWays: true)
        XCTAssertEqual(placed.blowsBothWays, true)
        let notSupply = try await editor.addManualHVAC(type: .exhaust, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, dischargePattern: .custom, direction: side, blowsBothWays: true)
        XCTAssertNil(notSupply.blowsBothWays)

        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable
        )
        let confirmed = try await editor.confirmCandidate(candidate, score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling), type: .supply, dischargePattern: .custom, direction: side, blowsBothWays: true, now: Support.date)
        XCTAssertEqual(confirmed.blowsBothWays, true)

        var turned = placed
        turned.type = .returnAir
        try await editor.updateHVAC(turned, now: Support.date)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac.first { $0.id == placed.id }
        XCTAssertNil(stored?.blowsBothWays)
    }

    func testTheFieldIsLeftOutOfFilesWhenNotSetAndOldFilesLoad() throws {
        let plain = try supply(direction: CodableVector3(x: 1, y: 0, z: 0))
        let json = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(plain), encoding: .utf8))
        XCTAssertFalse(json.contains("blowsBothWays"))
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACAnnotation.self, from: Data(json.utf8)), plain)
        let both = try supply(direction: CodableVector3(x: 1, y: 0, z: 0), bothWays: true)
        let bothJSON = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(both), encoding: .utf8))
        XCTAssertTrue(bothJSON.contains("\"blowsBothWays\" : true"))
    }

    // MARK: Discharge directions

    func testDischargeDirectionsAreOneOrTheDirectionAndItsOpposite() throws {
        let side = CodableVector3(x: 0, y: 0, z: 2)
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(direction: side)), [SIMD3(0, 0, 1)])
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(direction: side, bothWays: false)), [SIMD3(0, 0, 1)])
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(direction: side, bothWays: true)), [SIMD3(0, 0, 1), SIMD3(0, 0, -1)])
    }

    func testNoDirectionsWithoutAChosenDirectionOrForAVentThatIsNotASupply() throws {
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply()), [])
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(bothWays: true)), [])
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(direction: CodableVector3(x: 0, y: 0, z: 0), bothWays: true)), [])
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(direction: CodableVector3(x: .nan, y: 0, z: 1))), [])
        XCTAssertEqual(VentDischargeDirections.directions(for: try supply(direction: CodableVector3(x: 1, y: 0, z: 0), bothWays: true, type: .returnAir)), [])
    }

    // MARK: Export

    func testHVACCSVHasTheNewColumnAfterTheExistingOnes() throws {
        XCTAssertTrue(CSVExporter.hvacHeader.hasSuffix(",detection_method,user_confirmed,blows_both_ways"))
        let rows = CSVExporter.hvacCSV(roomID: "room", hvac: [try supply(direction: CodableVector3(x: 1, y: 0, z: 0), bothWays: true), try supply()])
            .components(separatedBy: "\r\n")
        XCTAssertEqual(rows[1].components(separatedBy: ",").last, "true")
        XCTAssertEqual(rows[2].components(separatedBy: ",").last, "false")
        XCTAssertEqual(rows[1].components(separatedBy: ",").count, 11)
    }

    func testAnnotationsJSONWritesTheField() throws {
        let both = String(data: try JSONCoding.encoder().encode(ExportHVAC(try supply(direction: CodableVector3(x: 1, y: 0, z: 0), bothWays: true))), encoding: .utf8) ?? ""
        XCTAssertTrue(both.contains("\"blowsBothWays\" : true"))
        let plain = String(data: try JSONCoding.encoder().encode(ExportHVAC(try supply())), encoding: .utf8) ?? ""
        XCTAssertFalse(plain.contains("blowsBothWays"))
    }

    func testReadmeNamesTheColumn() {
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("blows_both_ways"))
    }
}
