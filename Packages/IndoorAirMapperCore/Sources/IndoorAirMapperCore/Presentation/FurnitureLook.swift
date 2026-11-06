import Foundation
import simd

/// How one piece of furniture is drawn in the 3D review.
public enum FurnitureDrawing: String, Equatable, Sendable {
    case hidden, faint, normal
}

/// Furniture that does not hide the room (task 45). A TestFlight tester: "too many chairs in
/// view, turn off furniture and hard to see tables".
public enum FurnitureLookRule {
    /// The controller's choice (task 45): a room with more chairs than this draws them faint.
    /// A classroom or a meeting room has more; a home or an office has fewer.
    public static let faintChairsAboveCount = 6
    /// The controller's choice (task 45): a faint piece keeps a quarter of its look, enough to
    /// see where it stands, little enough to see the room through it.
    public static let faintOpacity: Float = 0.25

    public static let chairsFaintNote = "Chairs are drawn faint when a room has many."

    public static func isChair(_ category: String) -> Bool {
        category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "chair"
    }

    public static func chairsAreFaint(_ geometry: RoomGeometry) -> Bool {
        geometry.objects.filter { isChair($0.category) }.count > faintChairsAboveCount
    }

    /// A faint piece draws no icon label: the label would say "here is a chair" louder than the chair.
    public static func showsIcon(_ drawing: FurnitureDrawing) -> Bool { drawing == .normal }

    /// Every object of the room by ID.
    /// `tops`: the drawn furniture tops built with the geometry (task b85), for what each sampler stands on.
    public static func drawings(geometry: RoomGeometry, samplers: [SamplerAnnotation], visibility: ReviewLayerVisibility, ceilingIsTarget: Bool, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> [UUID: FurnitureDrawing] {
        let carrying = objectsCarryingSamplers(samplers, geometry: geometry, tops: tops)
        let faintChairs = chairsAreFaint(geometry)
        var result: [UUID: FurnitureDrawing] = [:]
        for object in geometry.objects {
            result[object.id] = drawing(of: object, carriesSampler: carrying.contains(object.id), chairsAreFaint: faintChairs, visibility: visibility, ceilingIsTarget: ceilingIsTarget)
        }
        return result
    }

    public static func drawing(of object: RoomObject, in geometry: RoomGeometry, samplers: [SamplerAnnotation], visibility: ReviewLayerVisibility, ceilingIsTarget: Bool) -> FurnitureDrawing {
        drawing(of: object, carriesSampler: objectsCarryingSamplers(samplers, geometry: geometry).contains(object.id), chairsAreFaint: chairsAreFaint(geometry), visibility: visibility, ceilingIsTarget: ceilingIsTarget)
    }

    /// A switch that is off hides, except a top a sampler stands on, which stays faint so the
    /// sampler never floats. The ceiling as the target draws everything faint, so the vents above
    /// are seen. Many chairs are faint; everything else keeps its look.
    private static func drawing(of object: RoomObject, carriesSampler: Bool, chairsAreFaint: Bool, visibility: ReviewLayerVisibility, ceilingIsTarget: Bool) -> FurnitureDrawing {
        let chair = isChair(object.category)
        let switchedOn = visibility.isVisible(chair ? .chairs : .furniture)
        if !switchedOn { return carriesSampler ? .faint : .hidden }
        if ceilingIsTarget || (chair && chairsAreFaint) { return .faint }
        return .normal
    }

    /// The objects whose top a saved sampler stands on (straight below its position).
    private static func objectsCarryingSamplers(_ samplers: [SamplerAnnotation], geometry: RoomGeometry, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> Set<UUID> {
        Set(samplers.compactMap { sampler -> UUID? in
            guard let below = SamplerStand.surfaceBelow(sampler.transform.position, geometry: geometry, tops: tops),
                  case .object(_, let id, .top) = below.target else { return nil }
            return id
        })
    }
}
