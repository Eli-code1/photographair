import Foundation
import simd

/// A place in the room where a CO2 sensor was placed with the camera, in the room's scan space.
/// It is shown in the 3D review and read-only there; it isn't a sampler or a vent and never
/// counts as one.
public struct CO2SensorSpot: Equatable, Identifiable, Sendable {
    /// The place of the running reading at this spot, or else of the newest one.
    public var position: CodableVector3
    /// The readings that used this spot, in the order `CO2SensorSpots` looks at them.
    public var sessionIDs: [UUID]
    public var id: UUID

    init(position: CodableVector3, firstSessionID: UUID) {
        self.position = position
        self.id = firstSessionID
        self.sessionIDs = [firstSessionID]
    }
}

public enum CO2SensorSpots {
    /// Readings placed this close together used one spot. The sensor itself is about 7 cm wide,
    /// and placing it again on the same desk lands a few centimeters off.
    public static let sameSpotMeters: Float = 0.15

    /// Which places to show: every placed sensor of the room's readings, running and past. The
    /// running reading comes first, then newest first, and each reading joins the first spot it
    /// is close to. A position that isn't finite can't be drawn and is left out.
    public static func spots(from sessions: [CO2Session]) -> [CO2SensorSpot] {
        let placed = sessions.filter { session in
            guard let position = session.placement.position else { return false }
            return position.x.isFinite && position.y.isFinite && position.z.isFinite
        }
        let ordered = placed.sorted { first, second in
            if first.isRunning != second.isRunning { return first.isRunning }
            if first.startedAt != second.startedAt { return first.startedAt > second.startedAt }
            return first.id.uuidString < second.id.uuidString
        }
        var spots: [CO2SensorSpot] = []
        for session in ordered {
            guard let position = session.placement.position else { continue }
            if let index = spots.firstIndex(where: { simd_distance($0.position.simd, position.simd) <= sameSpotMeters }) {
                spots[index].sessionIDs.append(session.id)
            } else {
                spots.append(CO2SensorSpot(position: position, firstSessionID: session.id))
            }
        }
        return spots
    }
}
