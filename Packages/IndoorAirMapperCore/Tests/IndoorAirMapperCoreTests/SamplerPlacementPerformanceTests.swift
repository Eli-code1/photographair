import XCTest
import simd
@testable import IndoorAirMapperCore

final class SamplerPlacementPerformanceTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func seconds(_ work: () -> Void) -> TimeInterval {
        let start = Date()
        work()
        return Date().timeIntervalSince(start)
    }

    func testDemoClassroomIsFast() throws {
        let bundle = DemoClassroom.make(now: date)
        let airflow = try QualitativeAirflowEstimator().estimate(
            AirflowInput(geometry: bundle.geometry, hvac: bundle.annotations.hvac, includeStreamlines: true)
        )
        let elapsed = seconds {
            _ = SamplerPlacementAdvisor.advise(
                roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
                airflow: airflow, samplerKind: "AerosolSense", now: date
            )
        }
        XCTAssertLessThan(elapsed, 0.5)
    }

    func testLargeRoomWithThirtyObjectsIsFast() throws {
        var objects: [RoomObject] = []
        for index in 0..<30 {
            let x = Float(index % 6) * 3 - 7.5
            let z = Float(index / 6) * 3.5 - 7
            let category = index.isMultiple(of: 3) ? "chair" : (index.isMultiple(of: 2) ? "storage" : "table")
            objects.append(try AirflowTestRooms.object(category, center: SIMD3(x, 0.375, z), size: SIMD3(1.2, 0.75, 0.7)))
        }
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 20, length: 20, height: 3), objects: objects, capturedAt: date
        )
        let roomID = UUID()
        let hvac = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-5, 3, -5), pattern: .fourWay),
            try AirflowTestRooms.vent(.supply, at: SIMD3(5, 3, 5), pattern: .downward),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(9.9, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        var advice: SamplerPlacementAdvice?
        let elapsed = seconds {
            advice = SamplerPlacementAdvisor.advise(
                roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
                airflow: nil, samplerKind: "AerosolSense", now: date
            )
        }
        XCTAssertLessThan(elapsed, 2)
        XCTAssertEqual(advice?.suggestions.count, 3)
    }
}
