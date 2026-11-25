import Foundation
import IndoorAirMapperCore

/// Task 30: doors and windows in the review. The state is set here and recorded in the room's
/// change log; the name and the hinge flips are annotations, saved through the annotation editor.
extension RoomReviewModel {
    /// Names and current states of every door and window, built fresh from what is loaded.
    var openings: RoomOpenings {
        RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: openingsState.log)
    }

    var selectedOpening: RoomOpeningItem? {
        openingsState.selectedSurfaceID.flatMap { openings.item(for: $0) }
    }

    /// Task b85: the door or window lit up in the scene, the one whose panel shows. The suggestion
    /// panel takes the place of the door's panel, so nothing is lit while it shows.
    var litOpeningID: UUID? {
        suggestionState == nil ? selectedOpening?.id : nil
    }

    var canChangeOpeningStates: Bool { openingsState.editor != nil }

    /// Selecting a door or window closes a sampler's or vent's inspector, and the other way round.
    func selectOpening(_ surfaceID: UUID) {
        guard openings.item(for: surfaceID) != nil else { return }
        selection = nil
        openingsState.selectedSurfaceID = surfaceID
    }

    func clearOpeningSelection() {
        openingsState.selectedSurfaceID = nil
    }

    func loadOpeningStates() async {
        guard let editor = openingsState.editor else { return }
        do {
            openingsState.log = try await editor.load()
        } catch {
            // The drawing then follows the room answer and the scan; the room itself still opens.
            AppLog.persistence.error("opening-states.json could not be read: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A tap on one of the state choices. Tapping the current state records nothing.
    func setOpeningState(_ state: SurfaceOpeningState, for item: RoomOpeningItem) async {
        guard let editor = openingsState.editor else { return }
        let now = Date()
        // Audit REV-17: the change is made from the log as it is stored at that moment, not from the button's item, so
        // a second quick tap neither repeats the change nor records a wrong "from". Review of task 96, L3: the button's
        // item isn't asked whether the state changed either (it may still show the state before a quick first tap);
        // the stored log decides, and an unchanged state records nothing.
        let surface = item.surface, room = room, name = item.name
        do {
            let recorded = try await editor.record(making: { log in
                OpeningStateChange.entries(setting: surface, named: name, to: state, room: room, log: log, at: now)
            })
            guard !recorded.isEmpty else { return }
        } catch {
            AppLog.persistence.error("Door or window state not saved: \(error.localizedDescription, privacy: .public)")
            errorMessage = "The change couldn't be saved: \(error.localizedDescription) Try again (the room is still saved as it was)."
        }
        openingsState.log = await editor.current
        await openingStatesChanged()
    }

    func flipSelectedOpening(hinge: Bool) async {
        guard let item = selectedOpening else { return }
        _ = await performEdit { try await editor.flipOpening(surfaceID: item.id, hinge: hinge) }
    }

    func renameSelectedOpening(to name: String) async {
        guard let item = selectedOpening else { return }
        _ = await performEdit { try await editor.renameOpening(surfaceID: item.id, to: name) }
    }

    #if DEBUG
    /// What is drawn for a door or window, for UI tests only. Never shown on screen.
    func openingDrawnDescription(_ item: RoomOpeningItem) -> String {
        openings.drawingPlan(for: item.surface, depth: RoomSceneBuilder.insetThickness)?.drawnDescription ?? ""
    }

    /// The name of the door or window the scene lights up, or "none", for UI tests only.
    var litOpeningDescription: String {
        litOpeningID.flatMap { openings.item(for: $0)?.name } ?? "none"
    }
    #endif
}
