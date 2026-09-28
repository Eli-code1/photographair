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
                LabeledContent("Sampler markers", value: Self.samplerMarkerCheck)
                    .accessibilityIdentifier("diagnostics.samplerMarkerCheck")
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
            #if DEBUG
            Section("Tests") {
                NavigationLink(VentSuggestionText.diagnosticsTitle) { VentSuggestionTestView() }
                    .accessibilityIdentifier("diagnostics.ventSuggestionTestLink")
            }
            #endif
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

    /// The live AR view has no simulator test, so this checks the shared marker entity tree it uses:
    /// a known type is one true-scale model with no stem or box head; "Other" keeps the spec §24 marker.
    private static var samplerMarkerCheck: String {
        func names(_ type: String) -> [String] {
            let sampler = SamplerAnnotation(id: UUID(), samplerID: "check", samplerType: type, transform: .identity, createdAt: Date(), updatedAt: Date(),
                                            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .notApplicable, estimated: false))
            var result: [String] = []
            var stack = [AnnotationMarkerFactory.samplerMarker(for: sampler)]
            while let entity = stack.popLast() {
                result.append(entity.name)
                stack.append(contentsOf: entity.children)
            }
            return result
        }
        var problems: [String] = []
        for type in ["Apollo", "AerosolSense"] {
            let all = names(type)
            if all.filter({ $0 == AnnotationMarkerFactory.trueScaleModelName }).count != 1 { problems.append("\(type) model count") }
            if all.contains("stem") || all.contains("headBox") { problems.append("\(type) has a stem or head") }
        }
        let other = names("Other")
        if other.contains(AnnotationMarkerFactory.trueScaleModelName) || !other.contains("stem") { problems.append("Other is not the generic marker") }
        return problems.isEmpty ? "One true-scale model per known type" : "Problems: \(problems.joined(separator: ", "))"
    }
    #endif
}
