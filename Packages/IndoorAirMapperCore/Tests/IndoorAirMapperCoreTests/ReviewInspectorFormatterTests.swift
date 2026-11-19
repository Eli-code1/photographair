import XCTest
@testable import IndoorAirMapperCore

final class ReviewInspectorFormatterTests: XCTestCase {
    private let enUS = Locale(identifier: "en_US")
    private let deDE = Locale(identifier: "de_DE")

    func testPositionLinesUseAxisLabelAndMeters() {
        let lines = ReviewInspectorFormatter.positionLines(SIMD3<Float>(3.421, -0.5, 12), locale: enUS)
        XCTAssertEqual(lines, ["X 3.42 m", "Y -0.50 m", "Z 12.00 m"])
    }

    func testPositionLinesFollowTheDeviceLocale() {
        XCTAssertEqual(ReviewInspectorFormatter.positionLines(SIMD3<Float>(3.42, 1, 0), locale: deDE).first, "X 3,42 m")
    }

    func testDistanceIsNotAvailableWhenNil() {
        XCTAssertEqual(ReviewInspectorFormatter.distance(nil, locale: enUS), "Not available")
        XCTAssertEqual(ReviewInspectorFormatter.distance(1.239, locale: enUS), "1.24 m")
    }

    func testMarkerLabelsForEveryHVACType() {
        XCTAssertEqual(ReviewInspectorFormatter.markerLabel(for: .supply), "SUPPLY")
        XCTAssertEqual(ReviewInspectorFormatter.markerLabel(for: .returnAir), "RETURN")
        XCTAssertEqual(ReviewInspectorFormatter.markerLabel(for: .exhaust), "EXHAUST")
        XCTAssertEqual(ReviewInspectorFormatter.markerLabel(for: .unknown), "VENT")
    }

    func testSamplerRowsCoverSpecSection55() throws {
        let sampler = try makeSampler(samplerType: "AerosolSense", intake: 1.24)
        let metrics = SamplerMetrics(heightAboveFloorMeters: 0.95, nearestVentMeters: 2, nearestSupplyMeters: 2.5, nearestReturnMeters: nil, nearestWallMeters: 1, nearestDoorMeters: nil)
        let rows = ReviewInspectorFormatter.samplerRows(sampler, metrics: metrics, locale: enUS)
        let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
        XCTAssertEqual(byLabel["Sampler ID"], "AE-104")
        XCTAssertEqual(byLabel["Type"], "AerosolSense")
        XCTAssertEqual(byLabel["Position"], "X 1.00 m, Y 0.95 m, Z 0.50 m")
        // Task b108: one height, the intake's height above the floor. Without a drawing plan it is
        // the marked one; it is never typed.
        XCTAssertNil(byLabel["Height above floor"])
        XCTAssertEqual(byLabel["Intake height"], "0.95 m")
        // No cartridge ID anywhere in the app: it changes as cartridges are swapped.
        XCTAssertNil(byLabel["Cartridge ID"])
        XCTAssertFalse(rows.contains { $0.label.localizedCaseInsensitiveContains("cartridge") })
        XCTAssertEqual(byLabel["Nearest supply"], "2.50 m")
        XCTAssertEqual(byLabel["Nearest return"], "Not available")
        // Task b108: how it was placed stays in the saved provenance and the export.
        XCTAssertNil(byLabel["Placement"])
    }

    func testSamplerRowsSayNotRecordedForMissingMetadata() throws {
        let rows = ReviewInspectorFormatter.samplerRows(try makeSampler(samplerType: nil, intake: nil), metrics: emptyMetrics, locale: enUS)
        let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
        XCTAssertEqual(byLabel["Type"], "Not recorded")
        XCTAssertEqual(byLabel["Intake height"], "Not available")
    }

    func testHVACRowsShowRecordedSize() throws {
        let rows = ReviewInspectorFormatter.hvacRows(try makeHVAC(width: 0.61, height: 0.25, score: nil), locale: enUS)
        let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
        XCTAssertEqual(byLabel["Type"], "Supply")
        XCTAssertEqual(byLabel["Size"], "61 × 25 cm")
        XCTAssertEqual(byLabel["Discharge pattern"], "Four-way")
        XCTAssertEqual(byLabel["Added"], "By hand")
    }

    func testHVACRowsSayWhenTheSizeIsNotRecorded() throws {
        let rows = ReviewInspectorFormatter.hvacRows(try makeHVAC(width: nil, height: 0.25, score: nil), locale: enUS)
        XCTAssertEqual(rows.first { $0.label == "Size" }?.value, "Not recorded, shown at a placeholder size.")
    }

    /// Spec §31: scores are only ever words, never a number or percent.
    func testDetectionScoreIsShownAsAWordOnly() throws {
        let high = ReviewInspectorFormatter.hvacRows(try makeHVAC(width: 0.5, height: 0.5, score: 82), locale: enUS)
        XCTAssertEqual(high.first { $0.label == "Added" }?.value, "Found during the scan", "design A: no confidence on screen")
        let medium = ReviewInspectorFormatter.hvacRows(try makeHVAC(width: 0.5, height: 0.5, score: 50), locale: enUS)
        XCTAssertEqual(medium.first { $0.label == "Added" }?.value, "Found during the scan")
        let low = ReviewInspectorFormatter.hvacRows(try makeHVAC(width: 0.5, height: 0.5, score: 10), locale: enUS)
        XCTAssertEqual(low.first { $0.label == "Added" }?.value, "Found during the scan")
    }

    func testDischargePatternRowOnlyForSupplies() throws {
        var hvac = try makeHVAC(width: 0.5, height: 0.5, score: nil)
        hvac.type = .returnAir
        XCTAssertNil(ReviewInspectorFormatter.hvacRows(hvac, locale: enUS).first { $0.label == "Discharge pattern" })
    }

    func testRoomSummaryMarksApproximateVolume() {
        let dimensions = RoomDimensions(widthMeters: 8, lengthMeters: 6, heightMeters: 3, floorAreaSquareMeters: 48, volumeCubicMeters: 144, volumeIsApproximate: true)
        let rows = ReviewInspectorFormatter.roomSummaryRows(dimensions, locale: enUS)
        let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
        XCTAssertEqual(byLabel["Width"], "8.00 m")
        XCTAssertEqual(byLabel["Length"], "6.00 m")
        XCTAssertEqual(byLabel["Height"], "3.00 m")
        XCTAssertEqual(byLabel["Floor area"], "48.00 m² (approximate)")
        XCTAssertEqual(byLabel["Volume"], "144.00 m³ (approximate)")
    }

    func testRoomSummaryWithMissingHeight() {
        let dimensions = RoomDimensions(widthMeters: 8, lengthMeters: 6, heightMeters: nil, floorAreaSquareMeters: 48, volumeCubicMeters: nil, volumeIsApproximate: false)
        let byLabel = Dictionary(uniqueKeysWithValues: ReviewInspectorFormatter.roomSummaryRows(dimensions, locale: enUS).map { ($0.label, $0.value) })
        XCTAssertEqual(byLabel["Height"], "Not available")
        XCTAssertEqual(byLabel["Floor area"], "48.00 m²")
        XCTAssertEqual(byLabel["Volume"], "Not available")
    }

    func testNoRowEverShowsAnAirflowQuantity() throws {
        let hvac = try makeHVAC(width: 0.5, height: 0.5, score: 90)
        let text = ReviewInspectorFormatter.hvacRows(hvac, locale: enUS).map { "\($0.label) \($0.value)" }.joined(separator: " ")
        XCTAssertNil(text.range(of: #"\d\s*(m/s|CFM|ACH)"#, options: .regularExpression))
    }

    func testVentNamesNumberEachTypeInStoredOrder() throws {
        var supplyA = try makeHVAC(width: 0.5, height: 0.5, score: nil)
        var returnVent = try makeHVAC(width: 0.5, height: 0.5, score: nil)
        returnVent.type = .returnAir
        var supplyB = try makeHVAC(width: 0.5, height: 0.5, score: nil)
        supplyA.id = UUID(); returnVent.id = UUID(); supplyB.id = UUID()
        let all = [supplyA, returnVent, supplyB]
        XCTAssertEqual(ReviewInspectorFormatter.ventName(supplyA.id, in: all), "Supply 1")
        XCTAssertEqual(ReviewInspectorFormatter.ventName(supplyB.id, in: all), "Supply 2")
        XCTAssertEqual(ReviewInspectorFormatter.ventName(returnVent.id, in: all), "Return 1")
        XCTAssertEqual(ReviewInspectorFormatter.ventName(UUID(), in: all), "Vent")
    }

    /// A non-finite stored score never crashes and is not shown as a level.
    func testNonFiniteScoreIsShownAsManual() throws {
        var hvac = try makeHVAC(width: 0.5, height: 0.5, score: 50)
        hvac.detectionScore = .nan
        XCTAssertEqual(ReviewInspectorFormatter.hvacRows(hvac, locale: enUS).first { $0.label == "Added" }?.value, "Found during the scan")
    }

    // MARK: Helpers

    private var emptyMetrics: SamplerMetrics {
        SamplerMetrics(heightAboveFloorMeters: nil, nearestVentMeters: nil, nearestSupplyMeters: nil, nearestReturnMeters: nil, nearestWallMeters: nil, nearestDoorMeters: nil)
    }

    private func makeSampler(samplerType: String?, intake: Double?) throws -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: "AE-104",
            samplerType: samplerType,
            transform: try SpatialTransform(translation: SIMD3(1, 0.95, 0.5)),
            intakeHeightMeters: intake,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .notApplicable, estimated: false)
        )
    }

    private func makeHVAC(width: Double?, height: Double?, score: Double?) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform(translation: SIMD3(0, 3, 0)),
            widthMeters: width,
            heightMeters: height,
            dischargePattern: .fourWay,
            detectionMethod: score == nil ? .manual : .visionAutomatic,
            detectionScore: score,
            userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }
}
