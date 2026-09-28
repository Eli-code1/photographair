import IndoorAirMapperCore
import SwiftUI

/// The rows of the room screen that say whether samplers and vents can be placed in AR, and
/// that let the user end the AR session of the room. They are rows for an existing section of
/// the room screen's form, not a section of their own.
struct RoomSessionRows: View {
    let roomID: UUID
    let scanStatus: ScanStatus
    let geometrySource: GeometrySource?
    /// Read by the room screen and handed in, so these rows have no state of their own.
    let sessionHoldsThisRoom: Bool
    /// What to tell about the coordinate frame (`ARSessionManager.frameMessage`), nil for nothing.
    let frameMessage: String?
    /// True when the scan was checked by an older rule and the position is not confirmed yet.
    var showsOlderCheckNote = false
    let onEndSession: () -> Void

    var body: some View {
        if let note = SessionLifetimeRules.roomNote(
            scanStatus: scanStatus,
            geometrySource: geometrySource,
            sessionHoldsThisRoom: sessionHoldsThisRoom
        ) {
            Text(note)
                .font(.callout)
                .foregroundStyle(sessionHoldsThisRoom ? .primary : .secondary)
                .accessibilityIdentifier(sessionHoldsThisRoom ? "room.sessionActiveNote" : "room.sessionEndedNote")
            if sessionHoldsThisRoom {
                if showsOlderCheckNote, frameMessage == nil {
                    Text(ScanRules.olderCheckNote)
                        .font(.callout)
                        .accessibilityIdentifier("room.olderCheckNote")
                }
                if let frameMessage {
                    Text(frameMessage)
                        .font(.callout)
                        .accessibilityIdentifier("room.frameLostMessage")
                }
                Button(SessionLifetimeRules.endSessionButtonTitle, role: .destructive, action: onEndSession)
                    .font(.body)
                    .accessibilityIdentifier("room.endSessionButton")
            }
        }
    }
}
