import XCTest

/// The vent type suggestion must work with no internet and never send anything anywhere
/// (spec §1, §153). This reads the feature's own source files and fails on any networking code.
final class VentSuggestionNoNetworkTests: XCTestCase {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // IndoorAirMapperCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // IndoorAirMapperCore
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent()

    private static let featureFiles = [
        "IndoorAirMapper/HVACDetection/VentType/VentImageFeatureExtractor.swift",
        "IndoorAirMapper/HVACDetection/VentType/AppleIntelligenceVentTypeSuggester.swift",
        "IndoorAirMapper/HVACDetection/VentType/VentTypeSuggestionService.swift",
        "IndoorAirMapper/Views/Shared/VentTypeSuggestionRow.swift",
        "IndoorAirMapper/Views/Shared/VentTypeHelpSheet.swift",
        "IndoorAirMapper/Views/Settings/VentSuggestionTestView.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeSuggestion.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeFeatureSummary.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeRules.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeSanitizer.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeSuggestionText.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeModelPrompt.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeSamples.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/VentTypeHelp.swift",
    ]

    private static let forbidden = ["URLSession", "http", "URLRequest", "NWConnection", "import Network", "CFNetwork"]

    func testNoFeatureFileContainsNetworkingCode() throws {
        for path in Self.featureFiles {
            let url = Self.repositoryRoot.appendingPathComponent(path)
            let text = try String(contentsOf: url, encoding: .utf8)
            for word in Self.forbidden {
                XCTAssertFalse(text.contains(word), "\(path) contains \(word)")
            }
        }
    }
}
