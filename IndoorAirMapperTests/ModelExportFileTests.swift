import XCTest
import RealityKit
import simd
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Task 124: "3D Models With Samplers and Vents", end to end as the iPad does it. The service is the one the
/// 3D Models With Samplers screen picks, it runs through that screen's model, and the file it hands to the share sheet
/// is opened with RealityKit, the iPad's own 3D reader. The package tests open the same file with Model I/O on a Mac.
@MainActor
final class ModelExportFileTests: AppModelTestCase {
    /// About 1 cm. The demo's wall vent is marked 1 cm in front of its wall, and the file lays it on the wall as Review
    /// in 3D does, so its node is that 1 cm away.
    private let tolerance: Float = 0.015

    func testTheScreensExportWritesAFileThatHoldsTheRoomAndEverySamplerAndVent() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        XCTAssertFalse(bundle.annotations.samplers.isEmpty)
        XCTAssertFalse(bundle.annotations.hvac.isEmpty)

        let service = ModelExportView.service(for: environment, kind: .withAnnotations)
        XCTAssertTrue(service is AnnotatedRoomModelExportService, "the screen runs the export the package tests cover")
        let model = ModelExportViewModel(service: service, projectID: bundle.project.id)
        await model.run()
        guard case .done(let result) = model.phase else { return XCTFail("the export did not finish: \(model.phase)") }
        let file = try XCTUnwrap(result.files.first)
        XCTAssertEqual(result.files.count, 1)
        XCTAssertEqual(file.url.pathExtension, "usdz")

        let scene = try await Entity(contentsOf: file.url)

        // The room.
        for name in ["Structure", "Wall_1", "Wall_4", "Floor_1", "Door_1", "Window_1"] {
            XCTAssertNotNil(scene.findEntity(named: name), "\(name) is missing")
        }
        XCTAssertGreaterThan(scene.visualBounds(relativeTo: nil).extents.x, 7.9, "the room is 8 m wide")

        // Every sampler and every vent, where it was marked.
        for (index, sampler) in bundle.annotations.samplers.enumerated() {
            let node = try XCTUnwrap(scene.findEntity(named: "Sampler_\(index + 1)"), "Sampler_\(index + 1) is missing")
            assertNear(node.position(relativeTo: nil), sampler.transform.position, "Sampler_\(index + 1) (\(sampler.samplerID))")
            XCTAssertNotNil(node.findEntity(named: "Position"), "the red ball of Sampler_\(index + 1)")
        }
        XCTAssertNil(scene.findEntity(named: "Sampler_\(bundle.annotations.samplers.count + 1)"))
        for (index, vent) in bundle.annotations.hvac.enumerated() {
            let node = try XCTUnwrap(scene.findEntity(named: "Vent_\(index + 1)"), "Vent_\(index + 1) is missing")
            assertNear(node.position(relativeTo: nil), vent.transform.position, "Vent_\(index + 1) (\(vent.type.rawValue))")
            XCTAssertNotNil(node.findEntity(named: "Face"), "the plate of Vent_\(index + 1)")
        }
        XCTAssertNil(scene.findEntity(named: "Vent_\(bundle.annotations.hvac.count + 1)"))
    }

    private func assertNear(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(simd_distance(actual, expected), tolerance, "\(what) is at \(actual), marked at \(expected)", file: file, line: line)
    }
}
