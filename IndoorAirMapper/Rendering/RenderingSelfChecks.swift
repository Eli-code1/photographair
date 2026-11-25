#if DEBUG
import UIKit
import RealityKit
import IndoorAirMapperCore

/// DEBUG-only runtime checks shown in Diagnostics and read by UI tests. They live here so the
/// view only displays their result strings.
@MainActor
enum RenderingSelfChecks {
    /// The package cannot see SF Symbols, so the app checks every object icon name exists on this OS.
    static var symbolCheck: String {
        let names = RoomObjectPresentation.allSymbolNames
        let missing = names.filter { UIImage(systemName: $0) == nil }
        return missing.isEmpty ? "All \(names.count) present" : "Missing: \(missing.joined(separator: ", "))"
    }

    /// The live AR view has no simulator test, so this checks the shared marker entity tree it uses:
    /// a known type is one true-scale model with no stem or box head; "Other" keeps the spec §24 marker.
    static var samplerMarkerCheck: String {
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
        for type in ["Apollo", "AerosolSense", "OOTA"] {
            let all = names(type)
            if all.filter({ $0 == AnnotationMarkerFactory.trueScaleModelName }).count != 1 { problems.append("\(type) model count") }
            if all.contains("stem") || all.contains("headBox") { problems.append("\(type) has a stem or head") }
        }
        let other = names("Other")
        if other.contains(AnnotationMarkerFactory.trueScaleModelName) || !other.contains("stem") { problems.append("Other is not the generic marker") }
        return problems.isEmpty ? "One true-scale model per known type" : "Problems: \(problems.joined(separator: ", "))"
    }
}
#endif
