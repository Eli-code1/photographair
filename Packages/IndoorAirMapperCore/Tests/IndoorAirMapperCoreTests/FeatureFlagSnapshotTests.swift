import XCTest
@testable import IndoorAirMapperCore

final class FeatureFlagSnapshotTests: XCTestCase {
    func testRoundTrip() throws {
        var flags = FeatureFlags.defaults
        flags.automaticHVACDetection = false
        flags.airflowStreamlines = false
        flags.hvacTrainingDataCapture = true
        let snapshot = FeatureFlagSnapshot(flags: flags, developerDiagnostics: true)

        let data = try JSONCoding.encoder().encode(snapshot)
        let decoded = FeatureFlagSnapshot.decode(data)

        XCTAssertEqual(decoded, snapshot)
    }

    /// Task 59: the owner switches the picture saving on once and scans rooms over days, so both
    /// Diagnostics switches of the vent detector are kept across launches. A snapshot written
    /// before they existed reads the picture saving as off. Task 60 (the owner: "Bring in the trained
    /// detector please!!"): the detector is on by default, so a snapshot without its key reads it as
    /// on, and a switch turned off stays off. The outline switch is kept too since build 56 (the device
    /// test of 2026-10-11 passed).
    func testTheVentDetectorSwitchesAreKeptAndAMissingKeyReadsAsTheirDefault() throws {
        var flags = FeatureFlags.defaults
        flags.ventDetector = true
        flags.datasetFrameCapture = true
        flags.scanVentHighlights = false
        let data = try JSONCoding.encoder().encode(FeatureFlagSnapshot(flags: flags, developerDiagnostics: false))
        let decoded = try XCTUnwrap(FeatureFlagSnapshot.decode(data))
        XCTAssertTrue(decoded.flags.ventDetector)
        XCTAssertTrue(decoded.flags.datasetFrameCapture)
        XCTAssertFalse(decoded.flags.scanVentHighlights, "the outline switch is kept, so one turned off stays off")

        var one = FeatureFlags.defaults
        one.datasetFrameCapture = true
        let onlyPictures = FeatureFlagSnapshot.decode(try JSONCoding.encoder().encode(FeatureFlagSnapshot(flags: one)))
        XCTAssertEqual(onlyPictures?.flags.datasetFrameCapture, true)
        XCTAssertEqual(onlyPictures?.flags.ventDetector, true, "on by default")

        var off = FeatureFlags.defaults
        off.ventDetector = false
        let turnedOff = FeatureFlagSnapshot.decode(try JSONCoding.encoder().encode(FeatureFlagSnapshot(flags: off)))
        XCTAssertEqual(turnedOff?.flags.ventDetector, false, "a switch turned off stays off")

        let older = #"{"schemaVersion": 1, "flags": {"automaticHVACDetection": true, "ventTypeSuggestion": true}, "developerDiagnostics": true}"#
        let read = try XCTUnwrap(FeatureFlagSnapshot.decode(Data(older.utf8)))
        XCTAssertTrue(read.flags.ventDetector, "a snapshot without the key reads it as on")
        XCTAssertTrue(read.flags.datasetFrameCapture, "on by default since build 57, so a snapshot without the key reads it as on")
        XCTAssertTrue(read.developerDiagnostics)
    }

    func testMissingFlagKeyDecodesAtItsDefaultWhileOthersKeepTheirStoredValue() {
        let json = """
        {
            "schemaVersion": 1,
            "flags": {
                "automaticHVACDetection": false,
                "qualitativeAirflow": false,
                "hvacTrainingDataCapture": true,
                "worldMapPersistence": false
            },
            "developerDiagnostics": false
        }
        """
        let decoded = FeatureFlagSnapshot.decode(Data(json.utf8))
        XCTAssertEqual(decoded?.flags.airflowStreamlines, FeatureFlags.defaults.airflowStreamlines)
        XCTAssertEqual(decoded?.flags.automaticHVACDetection, false)
        XCTAssertEqual(decoded?.flags.qualitativeAirflow, false)
        XCTAssertEqual(decoded?.flags.hvacTrainingDataCapture, true)
        // Task 53: a stored worldMapPersistence is the old default, never a choice (no switch).
        XCTAssertEqual(decoded?.flags.worldMapPersistence, FeatureFlags.defaults.worldMapPersistence)
    }

    func testExtraUnknownKeyStillDecodes() {
        let json = """
        {
            "schemaVersion": 1,
            "flags": { "automaticHVACDetection": true, "aFutureFlagThisBuildDoesNotKnow": true },
            "developerDiagnostics": true,
            "aFutureTopLevelKeyThisBuildDoesNotKnow": 42
        }
        """
        let decoded = FeatureFlagSnapshot.decode(Data(json.utf8))
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.flags.automaticHVACDetection, true)
        XCTAssertEqual(decoded?.developerDiagnostics, true)
    }

    /// Audit APP-6: the switches were refused unless their version equalled the app-wide schema version, so the
    /// first raise of that number (or an older build over a newer one) reset every switch: Save Scan Pictures back on.
    /// The snapshot has its own version, and any version is read field by field.
    func testAnotherSchemaVersionKeepsTheStoredSwitches() throws {
        let json = #"{"schemaVersion": 2, "flags": {"datasetFrameCapture": false}, "developerDiagnostics": true}"#
        let decoded = try XCTUnwrap(FeatureFlagSnapshot.decode(Data(json.utf8)))
        XCTAssertFalse(decoded.flags.datasetFrameCapture)
        XCTAssertTrue(decoded.developerDiagnostics)
        XCTAssertNil(FeatureFlagSnapshot.decode(Data(#"{"schemaVersion": 0, "flags": {}}"#.utf8)), "no snapshot was ever written at 0")
        let written = try JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(decoded)) as? [String: Any]
        XCTAssertEqual(written?["schemaVersion"] as? Int, FeatureFlagSnapshot.snapshotVersion)
    }

    func testCorruptDataReturnsNilFromTheDecodeHelper() {
        XCTAssertNil(FeatureFlagSnapshot.decode(Data("not json".utf8)))
        XCTAssertNil(FeatureFlagSnapshot.decode(Data()))
    }

    /// The format saved before this snapshot existed: a bare `FeatureFlags` object with no wrapper,
    /// no schema version, and no developer-diagnostics switch. Read once so nobody who already
    /// toggled a flag loses it (spec §92 migration case).
    func testLegacyBareFeatureFlagsFormatIsReadAndMigrated() {
        let legacyJSON = """
        {
            "automaticHVACDetection": false,
            "qualitativeAirflow": true,
            "airflowStreamlines": true,
            "hvacTrainingDataCapture": true,
            "worldMapPersistence": false
        }
        """
        // The new decode helper does not understand the old bare shape.
        XCTAssertNil(FeatureFlagSnapshot.decode(Data(legacyJSON.utf8)))

        let migrated = FeatureFlagSnapshot.decodeLegacyFlags(Data(legacyJSON.utf8))
        XCTAssertEqual(migrated?.flags.automaticHVACDetection, false)
        XCTAssertEqual(migrated?.flags.qualitativeAirflow, true)
        XCTAssertEqual(migrated?.flags.hvacTrainingDataCapture, true)
        XCTAssertEqual(migrated?.developerDiagnostics, false)
    }

    func testLegacyDecodeHelperReturnsNilForNonsenseData() {
        XCTAssertNil(FeatureFlagSnapshot.decodeLegacyFlags(Data("not json".utf8)))
    }
}
