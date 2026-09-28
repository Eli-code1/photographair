import Foundation
import simd

/// The directions a vent's air is chosen to leave in, as a list: the chosen direction, and its
/// opposite as well for a vent that blows both ways ("To two sides"). Empty for a vent that is
/// not a supply and for a supply whose direction was not chosen (then the discharge pattern and
/// the surface are all that is known, which the airflow estimate reads on its own).
public enum VentDischargeDirections {
    public static func directions(for vent: HVACAnnotation) -> [SIMD3<Float>] {
        guard vent.type == .supply, let chosen = VentDirectionFrame.unit(vent.direction?.simd) else { return [] }
        return vent.blowsBothWays == true ? [chosen, -chosen] : [chosen]
    }
}
