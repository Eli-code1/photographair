import XCTest
@testable import IndoorAirMapperCore

final class SystemStatusEvaluatorTests: XCTestCase {
    private func input(
        isLiDARSupported: Bool = true,
        cameraPermission: CameraPermissionState = .authorized,
        sceneReconstructionSupported: Bool = true,
        freeBytes: Int64? = 10_000_000_000,
        storageWritable: StorageWritableState = .writable,
        storageWarning: String? = nil,
        automaticHVACEnabled: Bool = true,
        airflowEnabled: Bool = true
    ) -> SystemStatusInput {
        SystemStatusInput(
            isLiDARSupported: isLiDARSupported,
            cameraPermission: cameraPermission,
            sceneReconstructionSupported: sceneReconstructionSupported,
            freeBytes: freeBytes,
            storageWritable: storageWritable,
            storageWarning: storageWarning,
            automaticHVACEnabled: automaticHVACEnabled,
            airflowEnabled: airflowEnabled
        )
    }

    private func row(_ id: String, in rows: [SystemStatusRow]) -> SystemStatusRow? {
        rows.first { $0.id == id }
    }

    func testRowOrderMatchesTheFieldReadinessChecklist() {
        let rows = SystemStatusEvaluator.evaluate(input())
        XCTAssertEqual(rows.map(\.id), [
            "lidar", "camera", "sceneReconstruction", "storageAvailable", "storageWritable", "automaticHVAC", "airflow"
        ])
    }

    func test499MBFreeGivesWarning() {
        let rows = SystemStatusEvaluator.evaluate(input(freeBytes: 499_000_000))
        XCTAssertEqual(row("storageAvailable", in: rows)?.level, .warning)
    }

    func test500MBFreeGivesOK() {
        let rows = SystemStatusEvaluator.evaluate(input(freeBytes: 500_000_000))
        XCTAssertEqual(row("storageAvailable", in: rows)?.level, .ok)
    }

    func test99MBFreeGivesCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(freeBytes: 99_000_000))
        XCTAssertEqual(row("storageAvailable", in: rows)?.level, .critical)
    }

    func testUnknownFreeSpaceGivesCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(freeBytes: nil))
        XCTAssertEqual(row("storageAvailable", in: rows)?.level, .critical)
    }

    func testFreeSpaceFormattingIsStableUnderGermanLocale() {
        let deLocale = Locale(identifier: "de_DE")
        XCTAssertEqual(SystemStatusEvaluator.formatFreeSpace(12_400_000_000, locale: deLocale), "12.4 GB free")
        XCTAssertEqual(SystemStatusEvaluator.formatFreeSpace(350_000_000, locale: deLocale), "350 MB free")
    }

    func testFreeSpaceFormattingIsStableUnderUSLocale() {
        let usLocale = Locale(identifier: "en_US")
        XCTAssertEqual(SystemStatusEvaluator.formatFreeSpace(12_400_000_000, locale: usLocale), "12.4 GB free")
        XCTAssertEqual(SystemStatusEvaluator.formatFreeSpace(350_000_000, locale: usLocale), "350 MB free")
    }

    func testCameraDeniedOffersSettingsActionAndIsCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(cameraPermission: .denied))
        let cameraRow = row("camera", in: rows)
        XCTAssertEqual(cameraRow?.level, .critical)
        XCTAssertEqual(cameraRow?.showsOpenSettingsAction, true)
    }

    func testCameraAuthorizedDoesNotOfferSettingsAction() {
        let rows = SystemStatusEvaluator.evaluate(input(cameraPermission: .authorized))
        XCTAssertEqual(row("camera", in: rows)?.showsOpenSettingsAction, false)
    }

    func testCameraNotDeterminedIsAWarningNotACross() {
        let rows = SystemStatusEvaluator.evaluate(input(cameraPermission: .notDetermined))
        XCTAssertEqual(row("camera", in: rows)?.level, .warning)
    }

    func testCameraRestrictedIsCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(cameraPermission: .restricted))
        XCTAssertEqual(row("camera", in: rows)?.level, .critical)
    }

    func testNonNilStorageWarningMakesStorageRowCriticalWithTheWarningText() {
        let rows = SystemStatusEvaluator.evaluate(input(storageWritable: .writable, storageWarning: "Disk is unhappy."))
        let storageRow = row("storageWritable", in: rows)
        XCTAssertEqual(storageRow?.level, .critical)
        XCTAssertEqual(storageRow?.detail, "Disk is unhappy.")
    }

    func testWritableStorageIsOK() {
        let rows = SystemStatusEvaluator.evaluate(input(storageWritable: .writable))
        XCTAssertEqual(row("storageWritable", in: rows)?.level, .ok)
    }

    func testNotWritableStorageIsCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(storageWritable: .notWritable))
        XCTAssertEqual(row("storageWritable", in: rows)?.level, .critical)
    }

    func testInMemoryTestingStoreShowsTheTestingLabel() {
        let rows = SystemStatusEvaluator.evaluate(input(storageWritable: .inMemoryTesting))
        XCTAssertEqual(row("storageWritable", in: rows)?.detail, "In-memory store (testing)")
        XCTAssertEqual(row("storageWritable", in: rows)?.level, .ok)
    }

    func testFeatureFlagRowsReflectOnAndOff() {
        let rows = SystemStatusEvaluator.evaluate(input(automaticHVACEnabled: true, airflowEnabled: false))
        XCTAssertEqual(row("automaticHVAC", in: rows)?.detail, "Experimental, on")
        XCTAssertEqual(row("airflow", in: rows)?.detail, "Experimental, off")
    }

    func testUnsupportedLiDARIsCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(isLiDARSupported: false))
        XCTAssertEqual(row("lidar", in: rows)?.level, .critical)
    }

    func testUnsupportedSceneReconstructionIsCritical() {
        let rows = SystemStatusEvaluator.evaluate(input(sceneReconstructionSupported: false))
        XCTAssertEqual(row("sceneReconstruction", in: rows)?.level, .critical)
    }

    /// Review Focus and spec §140 style both rule out em dashes anywhere user facing.
    func testRowsNeverContainAnEmDash() {
        let happy = SystemStatusEvaluator.evaluate(input())
        let unhappy = SystemStatusEvaluator.evaluate(input(
            isLiDARSupported: false,
            cameraPermission: .restricted,
            sceneReconstructionSupported: false,
            freeBytes: nil,
            storageWritable: .notWritable,
            storageWarning: "Storage could not be opened."
        ))
        for row in happy + unhappy {
            XCTAssertFalse(row.title.contains("\u{2014}"), "\(row.id) title has an em dash")
            XCTAssertFalse(row.detail.contains("\u{2014}"), "\(row.id) detail has an em dash")
        }
    }
}

final class SystemStatusVentSuggestionRowTests: XCTestCase {
    private func input(ventDetail: String?) -> SystemStatusInput {
        SystemStatusInput(
            isLiDARSupported: true, cameraPermission: .authorized, sceneReconstructionSupported: true,
            freeBytes: 10_000_000_000, storageWritable: .writable, storageWarning: nil,
            automaticHVACEnabled: true, airflowEnabled: true, ventTypeSuggestionDetail: ventDetail
        )
    }

    func testRowShowsTheAvailabilityDescription() throws {
        let detail = VentSuggestionText.availability(.deviceNotEligible)
        let row = try XCTUnwrap(SystemStatusEvaluator.evaluate(input(ventDetail: detail)).first { $0.id == "ventTypeSuggestions" })
        XCTAssertEqual(row.title, "Vent type suggestions")
        XCTAssertEqual(row.detail, detail)
        XCTAssertEqual(row.level, .ok)
    }

    func testNoRowWithoutADetail() {
        XCTAssertFalse(SystemStatusEvaluator.evaluate(input(ventDetail: nil)).contains { $0.id == "ventTypeSuggestions" })
    }
}
