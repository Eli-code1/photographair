import XCTest

/// Task b98 (privacy review N15, App Store review N7, N8, E8): the privacy manifest says what the policy says. Everything
/// is filed under the iPad's ID, so every collected type is linked; the investigator field is a name; nothing tracks.
final class PrivacyManifestTests: XCTestCase {
    /// .../Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/ThisFile.swift, up to the repository.
    private var repository: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: repository.appendingPathComponent("IndoorAirMapper/Resources/PrivacyInfo.xcprivacy"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func collected() throws -> [[String: Any]] {
        try XCTUnwrap(try manifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
    }

    func testEveryCollectedTypeIsLinkedAndNoneTracks() throws {
        XCTAssertEqual(try manifest()["NSPrivacyTracking"] as? Bool, false)
        for type in try collected() {
            let name = type["NSPrivacyCollectedDataType"] as? String ?? "?"
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeLinked"] as? Bool, true, name)
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeTracking"] as? Bool, false, name)
            XCTAssertFalse((type["NSPrivacyCollectedDataTypePurposes"] as? [String] ?? []).isEmpty, name)
        }
    }

    func testTheManifestNamesTheInvestigatorsNameAndWhatTheLogsRecord() throws {
        let names = Set(try collected().compactMap { $0["NSPrivacyCollectedDataType"] as? String })
        XCTAssertEqual(names, [
            "NSPrivacyCollectedDataTypeName", "NSPrivacyCollectedDataTypePhotosorVideos", "NSPrivacyCollectedDataTypeOtherUserContent",
            "NSPrivacyCollectedDataTypeOtherDataTypes", "NSPrivacyCollectedDataTypeDeviceID", "NSPrivacyCollectedDataTypeProductInteraction",
            "NSPrivacyCollectedDataTypePerformanceData", "NSPrivacyCollectedDataTypeOtherDiagnosticData",
            "NSPrivacyCollectedDataTypeEnvironmentScanning", "NSPrivacyCollectedDataTypePreciseLocation",
            "NSPrivacyCollectedDataTypeCoarseLocation",
        ])
        // Apple's audit 2026-11-15: room scans, the 3D model and the world map are Apple's Environment Scanning type.
        let scans = try XCTUnwrap(try collected().first { $0["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataTypeEnvironmentScanning" })
        XCTAssertEqual(scans["NSPrivacyCollectedDataTypePurposes"] as? [String], ["NSPrivacyCollectedDataTypePurposeOther"])
        let name = try XCTUnwrap(try collected().first { $0["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataTypeName" })
        XCTAssertEqual(name["NSPrivacyCollectedDataTypePurposes"] as? [String], ["NSPrivacyCollectedDataTypePurposeOther"])
    }

    /// Task b109: the room's location is precise location, and coarse when the person allows only an approximate one
    /// (fix round 1), linked, not tracking, for the research only.
    func testThePreciseAndCoarseLocationOfEachRoomAreDeclared() throws {
        for type in ["NSPrivacyCollectedDataTypePreciseLocation", "NSPrivacyCollectedDataTypeCoarseLocation"] {
            let location = try XCTUnwrap(try collected().first { $0["NSPrivacyCollectedDataType"] as? String == type }, type)
            XCTAssertEqual(location["NSPrivacyCollectedDataTypeLinked"] as? Bool, true, type)
            XCTAssertEqual(location["NSPrivacyCollectedDataTypeTracking"] as? Bool, false, type)
            XCTAssertEqual(location["NSPrivacyCollectedDataTypePurposes"] as? [String], ["NSPrivacyCollectedDataTypePurposeOther"], type)
        }
    }

    func testTheBootTimeReasonIsOnlyForTimeBetweenEvents() throws {
        let apis = try XCTUnwrap(try manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let boot = try XCTUnwrap(apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategorySystemBootTime" })
        XCTAssertEqual(boot["NSPrivacyAccessedAPITypeReasons"] as? [String], ["35F9.1"])
    }
}
