import IndoorAirMapperCore
import SwiftUI

/// The rows of the room screen about placing samplers and vents with the camera. They are rows
/// for an existing section of the room screen's form, not a section of their own.
///
/// Task 73: the room screen says nothing about the iPad's place. The camera runs only while a
/// camera screen shows, and the map saved with the scan brings the iPad back when one opens
/// again (`SessionLifetimeRules`). So there is no line while the session holds the room, no line
/// about where the iPad stands, and no line for a room that can come back: its button is there.
/// The one line left is for a scanned room without the map of its scan, which has no button.
struct RoomSessionRows: View {
    let roomID: UUID
    let scanStatus: ScanStatus
    let geometrySource: GeometrySource?
    /// Read by the room screen and handed in, so these rows have no state of their own.
    let sessionHoldsThisRoom: Bool
    /// What the verdict of today says about a scan that was called fine by an older rule
    /// (`ScanRules.olderScanNote`), nil for nothing. Shown whether or not the session holds
    /// the room.
    var olderScanNote: String?
    /// Task 53: the room has the map of its scan, so "Place Samplers and Vents" can find it again.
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
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("room.sessionEndedNote")
        }
    }
}
