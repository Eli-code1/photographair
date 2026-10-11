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

    func testUnsupportedSchemaVersionReturnsNilFromTheDecodeHelper() {
        let json = #"{"schemaVersion": 2, "flags": {}, "developerDiagnostics": false}"#
        XCTAssertNil(FeatureFlagSnapshot.decode(Data(json.utf8)))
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
