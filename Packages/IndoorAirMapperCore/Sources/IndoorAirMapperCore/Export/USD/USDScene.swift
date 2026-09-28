import simd

// A small description of a 3D scene, with only what a room with its annotations needs. It is
// plain data, so the scene of a room can be built and tested without any 3D framework, and
// `USDAWriter` turns it into a file that other programs open.

/// How a shape looks. Shapes with the same material name share one material in the file.
struct USDMaterial: Equatable, Hashable, Sendable {
    /// A plain identifier, for example "Wall".
    var name: String
    /// Red, green, blue, each 0 to 1.
    var color: SIMD3<Float>
    /// 1 is solid. Walls are see-through so what stands in the room can be seen from outside.
    var opacity: Float = 1
}

/// All sizes are meters. Every shape is centered on the origin of its node unless it says otherwise.
enum USDShape: Equatable, Sendable {
    /// `size` are the full extents along local X, Y, Z. `center` moves the box within its node.
    case box(size: SIMD3<Float>, center: SIMD3<Float>)
    /// A flat rectangle in the local XY plane, seen from both sides. Its normal is local Z,
    /// which is how the room scan describes walls, floors, doors, and windows.
    case rectangle(width: Float, height: Float)
    /// Along local Y.
    case cylinder(radius: Float, height: Float)
    case sphere(radius: Float)
}

/// A text value written next to a shape, for example the ID of a sampler.
struct USDAttribute: Equatable, Sendable {
    /// Without the namespace, for example "samplerID". A plain identifier.
    var name: String
    var value: String
}

struct USDNode: Equatable, Sendable {
    /// A plain identifier such as "Sampler_1". Never text the user typed, because names in a
    /// USD file allow only letters, digits, and underscores.
    var name: String
    /// What the user called it. Any text.
    var displayName: String?
    /// The pose in the frame of the parent node.
    var transform: simd_float4x4 = matrix_identity_float4x4
    var shape: USDShape?
    var material: USDMaterial?
    var attributes: [USDAttribute] = []
    var children: [USDNode] = []
}

struct USDScene: Equatable, Sendable {
    /// Name of the one node at the top that holds everything.
    var rootName: String = "Room"
    var displayName: String?
    /// Read by people who open the file as text. Says what the file is and how far to trust it.
    var documentation: String
    /// Facts about the file for programs, as names and text values.
    var layerData: [USDAttribute] = []
    var children: [USDNode] = []
}
