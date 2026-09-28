import SwiftUI
import UIKit
import IndoorAirMapperCore

/// The development diagnostics panel of spec §91, reachable from Settings in DEBUG builds or once
/// "Developer diagnostics" is switched on there. Every field just displays `AppEnvironment.diagnostics`;
/// no domain logic lives in this view.
struct DiagnosticsView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let diagnostics = environment.diagnostics
        List {
            Section("Scanning") {
                LabeledContent("AR tracking state", value: diagnostics.arTrackingState)
                LabeledContent("World mapping status", value: diagnostics.worldMappingStatus)
                LabeledContent("Mesh anchor count", value: "\(diagnostics.meshAnchorCount)")
                LabeledContent("RoomPlan state", value: diagnostics.roomPlanState)
                LabeledContent("HVAC candidate count", value: "\(diagnostics.hvacCandidateCount)")
            }
            Section("Current context") {
                LabeledContent("Project ID", value: diagnostics.currentProjectID?.uuidString ?? "None")
                LabeledContent("Room ID", value: diagnostics.currentRoomID?.uuidString ?? "None")
            }
            Section("Save and export") {
                LabeledContent("Last save status", value: diagnostics.lastSaveStatus)
                if let lastSaveAt = diagnostics.lastSaveAt {
                    LabeledContent("Last save at") { Text(lastSaveAt, format: .dateTime) }
                }
                LabeledContent("Last export status", value: diagnostics.lastExportStatus)
                if let lastExportAt = diagnostics.lastExportAt {
                    LabeledContent("Last export at") { Text(lastExportAt, format: .dateTime) }
                }
            }
            #if DEBUG
            Section("Development") {
                NavigationLink("Sampler model preview") { SamplerModelPreviewView() }
                    .accessibilityIdentifier("diagnostics.samplerPreviewLink")
                NavigationLink("Furniture preview") { FurniturePreviewView() }
                    .accessibilityIdentifier("diagnostics.furniturePreviewLink")
                LabeledContent("Object symbols", value: Self.symbolCheck)
                    .accessibilityIdentifier("diagnostics.symbolCheck")
            }
            #endif
            // MARK: - Task 22 additions
            #if DEBUG
            Section("Placement") {
                NavigationLink(PlacementSuggestionTestView.title) { PlacementSuggestionTestView() }
                    .accessibilityIdentifier("diagnostics.placementTestLink")
            }
            #endif
            // MARK: - End Task 22 additions
        }
        .accessibilityIdentifier("diagnostics.list")
        .navigationTitle("Diagnostics")
    }

    #if DEBUG
    /// The package cannot see SF Symbols, so the app checks every object icon name exists on this OS.
    private static var symbolCheck: String {
        let names = RoomObjectPresentation.allSymbolNames
        let missing = names.filter { UIImage(systemName: $0) == nil }
        return missing.isEmpty ? "All \(names.count) present" : "Missing: \(missing.joined(separator: ", "))"
    }
    #endif
}
