import XCTest
@testable import IndoorAirMapperCore

/// Task b102: every export ZIP carries the lab's term map at its top, as it ships, and manifest.json
/// and README.txt name it.
final class OntologyExportTests: ExportServiceTestCase {
    private func export(withTerms data: Data?) async throws -> ExportResult {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let service = ExportService(store: store, outputDirectory: outputDirectory, appVersion: "1.0-test", ontologyTerms: data)
        return try await service.exportProject(id: project.id)
    }

    func testTheTermMapIsInTheZipAndTheManifestNamesIt() async throws {
        let shipped = try OntologyTermsTests.shippedData
        let version = try OntologyTermsTests.shipped().ontology.version
        let result = try await export(withTerms: shipped)
        XCTAssertEqual(try entry(result, OntologyTerms.fileName), shipped, "byte for byte")
        let manifest = try jsonObject(result, "manifest.json")
        XCTAssertEqual(manifest["ontologyTerms"] as? String, "OntologyTerms.json")
        XCTAssertEqual(manifest["ontologyVersion"] as? String, version)
        XCTAssertTrue(try text(result, "README.txt").contains("OntologyTerms.json"))
        // Fix round: the check's name shows on the Export screen, so it never says "ontology".
        XCTAssertTrue(result.report.checks.contains { $0.name == ExportCheckNames.termMapParses && $0.passed })
        XCTAssertEqual(ExportCheckNames.termMapParses, "Term map parses")
        XCTAssertEqual(ExportCheckNames.termMapFailed, "The lab's term map failed validation.")
        XCTAssertTrue(AppMessage.exportCheckFailed.texts.contains(ExportCheckNames.termMapParses))
        XCTAssertTrue(AppMessage.exportCheckFailed.texts.contains(ExportCheckNames.termMapFailed))
        for check in result.report.checks {
            XCTAssertFalse(check.name.lowercased().contains("ontology"), check.name)
        }
    }

    func testAnExportWithoutTheMapLeavesTheKeysOut() async throws {
        let result = try await export(withTerms: nil)
        let manifest = try jsonObject(result, "manifest.json")
        XCTAssertNil(manifest["ontologyTerms"])
        XCTAssertNil(manifest["ontologyVersion"])
        XCTAssertFalse(try text(result, "README.txt").contains("OntologyTerms.json"))
        XCTAssertFalse(try reader(result).entries.contains { $0.path.hasSuffix(OntologyTerms.fileName) })
    }

    func testAMapThatCannotBeReadStopsTheExport() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let service = ExportService(store: store, outputDirectory: outputDirectory, appVersion: "1.0-test", ontologyTerms: Data("broken".utf8))
        do {
            _ = try await service.exportProject(id: project.id)
            XCTFail("an unreadable map went into the export")
        } catch {}
        XCTAssertEqual(try zipFilesInOutput(), [])
    }
}
