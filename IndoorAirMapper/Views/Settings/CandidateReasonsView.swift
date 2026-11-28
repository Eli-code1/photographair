import IndoorAirMapperCore
import SwiftUI

/// Task 66, point 4: why each vent candidate of the current room was chosen, for the researchers.
/// The user's screens say only where, how big, and one word; the reasons live here, in the
/// export, and in the flight recorder. Read only: nothing here touches the AR session.
struct CandidateReasonsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var rows: [HVACCandidateRow] = []
    @State private var hasLooked = false

    var body: some View {
        List {
            Group {
                if !hasLooked {
                    ProgressView()
                } else if rows.isEmpty {
                    Text(HVACCandidateReasonsText.none).foregroundStyle(.secondary)
                } else {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(HVACCandidateReasonsText.heading(row)).font(.headline)
                            Text(HVACCandidateReasonsText.reasons(row))
                                .detailLine()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("diagnostics.candidateReasons.\(row.number)")
                    }
                }
            }
            .plainLine()
        }
        .navigationTitle(HVACCandidateReasonsText.title)
        .task {
            defer { hasLooked = true }
            guard !hasLooked, let projectID = environment.diagnostics.currentProjectID,
                  let roomID = environment.diagnostics.currentRoomID else { return }
            let store = environment.projectStore
            guard let candidates = try? await environment.hvacPipeline.loadCandidates(projectID: projectID, roomID: roomID) else { return }
            let annotations = (try? await store.loadAnnotationsInTheScanFrame(projectID: projectID, roomID: roomID)) ?? RoomAnnotations(roomID: roomID)
            // Task 133: as the candidate list reads it.
            let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
            // Task 142: with the floor and ceiling parts the mesh measured, as the list reads them.
            let levels = await LevelPointsFiles.readParts(store: store, projectID: projectID, roomID: roomID)
            let list = HVACCandidateListBuilder.build(
                candidates: candidates, context: geometry?.spatialContext ?? RoomSpatialContext(), annotations: annotations, geometry: geometry,
                levels: levels
            )
            rows = list.likely + list.lessLikely
        }
    }
}
