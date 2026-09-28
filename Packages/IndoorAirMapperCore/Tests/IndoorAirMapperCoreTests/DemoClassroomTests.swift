import XCTest
import simd
@testable import IndoorAirMapperCore

final class DemoClassroomTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    func testCounts() {
        let bundle = DemoClassroom.make(now: now)

        XCTAssertEqual(bundle.project.roomIDs.count, 1)
        XCTAssertEqual(bundle.annotations.samplers.count, 2)
        XCTAssertEqual(bundle.annotations.hvac.filter { $0.type == .supply }.count, 2)
        XCTAssertEqual(bundle.annotations.hvac.filter { $0.type == .returnAir }.count, 1)
        XCTAssertEqual(bundle.geometry.surfaces.filter { $0.kind == .window }.count, 1)
        XCTAssertEqual(bundle.geometry.surfaces.filter { $0.kind == .door }.count, 1)
    }

    func testProjectNameAndRoomLinkage() {
        let bundle = DemoClassroom.make(now: now)
        XCTAssertEqual(bundle.project.name, DemoClassroom.projectName)
        XCTAssertEqual(bundle.room.projectID, bundle.project.id)
        XCTAssertEqual(bundle.annotations.roomID, bundle.room.id)
        XCTAssertEqual(bundle.room.geometrySource, .fixture)
        XCTAssertEqual(bundle.geometry.source, .fixture)
    }

    func testEveryAnnotationProvenanceIsFixture() {
        let bundle = DemoClassroom.make(now: now)
        for sampler in bundle.annotations.samplers {
            XCTAssertEqual(sampler.provenance.placementMethod, .fixture)
        }
        for hvac in bundle.annotations.hvac {
            XCTAssertEqual(hvac.provenance.placementMethod, .fixture)
        }
    }

    func testEveryAnnotationPositionLiesInsideRoomBounds() throws {
        let bundle = DemoClassroom.make(now: now)
        let boundsMin = try XCTUnwrap(bundle.geometry.boundsMin)
        let boundsMax = try XCTUnwrap(bundle.geometry.boundsMax)

        func assertInside(_ position: SIMD3<Float>, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(position.x >= boundsMin.x && position.x <= boundsMax.x, "x out of bounds: \(position)", file: file, line: line)
            XCTAssertTrue(position.y >= boundsMin.y && position.y <= boundsMax.y, "y out of bounds: \(position)", file: file, line: line)
            XCTAssertTrue(position.z >= boundsMin.z && position.z <= boundsMax.z, "z out of bounds: \(position)", file: file, line: line)
        }

        for sampler in bundle.annotations.samplers {
            assertInside(sampler.transform.position)
        }
        for hvac in bundle.annotations.hvac {
            assertInside(hvac.transform.position)
        }
    }

    func testSamplerIDsAndPositions() throws {
        let bundle = DemoClassroom.make(now: now)
        let ae104 = try XCTUnwrap(bundle.annotations.samplers.first { $0.samplerID == "AE-104" })
        let ae105 = try XCTUnwrap(bundle.annotations.samplers.first { $0.samplerID == "AE-105" })

        // On the table top: 0.75 m plus the AerosolSense's intake height of 0.368 m.
        XCTAssertEqual(ae104.transform.position, SIMD3<Float>(0.5, 0.75 + 0.368, 0.1))
        XCTAssertEqual(ae105.transform.position, SIMD3<Float>(-2.0, 1.2, -1.0))
    }

    /// One of each known sampler model, so the review shows both illustrations.
    func testSamplerTypesCoverBothKnownModels() throws {
        let bundle = DemoClassroom.make(now: now)
        let types = Dictionary(uniqueKeysWithValues: bundle.annotations.samplers.map { ($0.samplerID, $0.samplerType) })
        XCTAssertEqual(types["AE-104"], "AerosolSense")
        XCTAssertEqual(types["AE-105"], "Apollo")
    }

    func testInstallIntoStoreThenListShowsIt() async throws {
        let fixedNow = now
        let store = InMemoryProjectStore(now: { fixedNow })
        let bundle = try await DemoClassroom.install(into: store, now: now)

        let summaries = try await store.listProjects()
        XCTAssertTrue(summaries.contains { $0.project.id == bundle.project.id })

        let summary = try XCTUnwrap(summaries.first { $0.project.id == bundle.project.id })
        XCTAssertEqual(summary.roomCount, 1)
        XCTAssertEqual(summary.samplerCount, 2)
        XCTAssertEqual(summary.hvacCount, 3)

        let loadedGeometry = try await store.loadGeometry(projectID: bundle.project.id, roomID: bundle.room.id)
        XCTAssertNotNil(loadedGeometry)
    }
}
