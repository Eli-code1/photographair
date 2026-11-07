import Foundation

/// Build 79: the room screen's CO2 model, for Review in 3D of the same room, which is pushed over it. A
/// reading opened from the Airflow tab then edits the same sessions as the room screen and its CO2 page:
/// two models of one room would each write their own copy of `co2-sessions.json`.
@MainActor enum OpenRoomSensors {
    private final class Held {
        weak var model: RoomSensorModel?
        init(_ model: RoomSensorModel) { self.model = model }
    }

    private static var held: [UUID: Held] = [:]

    static func hold(_ model: RoomSensorModel, roomID: UUID) {
        held = held.filter { $0.value.model != nil }
        held[roomID] = Held(model)
    }

    static func model(roomID: UUID) -> RoomSensorModel? {
        held[roomID]?.model
    }

    /// Build 84: every room screen's CO2 model still open, for the stop at the sensor's limit.
    static var models: [RoomSensorModel] {
        held.values.compactMap(\.model)
    }
}
