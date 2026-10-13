import IndoorAirMapperCore
import SwiftUI

/// The rows of the room screen that say whether samplers and vents can be placed with the
/// camera. They are rows for an existing section of the room screen's form, not a section of
/// their own. Design batch B: no button ends the session by hand; leaving the room does it.
struct RoomSessionRows: View {
    let roomID: UUID
    let scanStatus: ScanStatus
    let geometrySource: GeometrySource?
    /// Read by the room screen and handed in, so these rows have no state of their own.
    let sessionHoldsThisRoom: Bool
    /// What to tell about the coordinate frame (`ARSessionManager.frameMessage`), nil for nothing.
    let frameMessage: String?
    /// What the verdict of today says about a scan that was called fine by an older rule
    /// (`ScanRules.olderScanNote`), nil for nothing. Shown whether or not the session holds
    /// the room.
    var olderScanNote: String?
    /// Task 53: the room has the map of its scan, so "Annotate in AR" can find it again.
    var canComeBack = false

    var body: some View {
        if let olderScanNote {
            Text(olderScanNote)
                .font(.callout)
                .accessibilityIdentifier("room.olderCheckNote")
        }
        if let note = SessionLifetimeRules.roomNote(
            scanStatus: scanStatus,
            geometrySource: geometrySource,
            sessionHoldsThisRoom: sessionHoldsThisRoom,
            canComeBack: canComeBack
        ) {
            Text(note)
                .font(.callout)
                .foregroundStyle(sessionHoldsThisRoom ? .primary : .secondary)
                .accessibilityIdentifier(sessionHoldsThisRoom ? "room.sessionActiveNote" : canComeBack ? "room.comeBackNote" : "room.sessionEndedNote")
            if sessionHoldsThisRoom, let frameMessage {
                Text(frameMessage)
                    .font(.callout)
                    .accessibilityIdentifier("room.frameLostMessage")
            }
        }
    }
}
