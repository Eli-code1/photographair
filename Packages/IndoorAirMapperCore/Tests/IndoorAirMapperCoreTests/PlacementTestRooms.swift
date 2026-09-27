import Foundation
import simd
@testable import IndoorAirMapperCore

/// Synthetic rooms for the placement tests. Built by hand here: the owner's real scans never enter the repository.
enum PlacementTestRooms {
    static let date = Date(timeIntervalSince1970: 1_800_000_000)
    static let roomID = UUID(uuidString: "0B7E57A1-0000-4000-8000-000000000001") ?? UUID()

    /// 4 m (X) by 3 m (Z) by 2.5 m, floor at y = 0: a door in the south wall, a table, a chair, a ceiling supply
    /// with a measured downward direction, a wall return, and one unconfirmed vent that must not appear in the facts.
    static func smallRoom() throws -> (geometry: RoomGeometry, annotations: RoomAnnotations) {
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(1, 1, -1.5), width: 0.9, height: 2, yaw: 0)
        let geometry = RoomGeometry(
            source: .fixture,
            surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [door],
            objects: [
                try AirflowTestRooms.object("table", center: SIMD3(-0.5, 0.375, 0), size: SIMD3(1.2, 0.75, 0.8)),
                try AirflowTestRooms.object("chair", center: SIMD3(0.8, 0.45, 0.8), size: SIMD3(0.5, 0.9, 0.5)),
            ],
            capturedAt: date
        )
        var unconfirmed = try AirflowTestRooms.vent(.supply, at: SIMD3(-1.5, 2.5, 1))
        unconfirmed.userConfirmed = false
        let annotations = RoomAnnotations(
            roomID: roomID,
            hvac: [
                try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.5, 0), pattern: .downward, direction: SIMD3(0, -1, 0)),
                try AirflowTestRooms.vent(.returnAir, at: SIMD3(1.99, 2.2, 1), surfaceNormal: SIMD3(-1, 0, 0)),
                unconfirmed,
            ]
        )
        return (geometry, annotations)
    }

    static func facts(_ geometry: RoomGeometry?, _ annotations: RoomAnnotations, kind: String? = "Apollo") -> PlacementRoomFacts {
        SamplerPlacementAdvisor.facts(roomID: annotations.roomID, geometry: geometry, annotations: annotations, samplerKind: kind)
    }
}
