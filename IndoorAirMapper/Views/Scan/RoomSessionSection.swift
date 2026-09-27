import IndoorAirMapperCore
import SwiftUI

/// The part of the room screen that says whether samplers and vents can be placed in AR, and
/// lets the user end the AR session of the room.
struct RoomSessionSection: View {
    let roomID: UUID
    let scanStatus: ScanStatus
    let geometrySource: GeometrySource?

    @Environment(AppEnvironment.self) private var environment

    private var holdsSession: Bool {
        environment.arSessionManager.activeRoomID == roomID
    }

    var body: some View {
        let note = SessionLifetimeRules.roomNote(
            scanStatus: scanStatus,
            geometrySource: geometrySource,
            sessionHoldsThisRoom: holdsSession
        )
        if let note {
            Section {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(holdsSession ? .primary : .secondary)
                    .accessibilityIdentifier(holdsSession ? "room.sessionActiveNote" : "room.sessionEndedNote")
                if holdsSession {
                    if environment.arSessionManager.worldFrameState == .lost {
                        Text(ARSessionManager.worldFrameLostMessage)
                            .font(.callout)
                            .accessibilityIdentifier("room.frameLostMessage")
                    }
                    Button(SessionLifetimeRules.endSessionButtonTitle, role: .destructive) {
                        RoomSessionController(environment: environment).handle(.endSessionTapped, roomID: roomID)
                    }
                    .accessibilityIdentifier("room.endSessionButton")
                }
            }
        }
    }
}
