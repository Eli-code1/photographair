import XCTest
import simd
@testable import IndoorAirMapperCore

final class SamplerCatalogTests: XCTestCase {
    private let millimeter: Float = 0.001
    private var known: [SamplerModelDescription] {
        SamplerKind.allCases.compactMap(SamplerCatalog.description(for:))
    }

    // MARK: Kind matching

    func testApolloMatchesIgnoringCaseAndSurroundingWhitespace() {
        for text in ["apollo", " Apollo ", "APOLLO", "Apollo", "\tapollo\n"] {
            XCTAssertEqual(SamplerCatalog.kind(forSamplerType: text), .apollo, text)
        }
    }

    func testAerosolSenseMatches() {
        for text in ["AerosolSense", "aerosolsense", "  AEROSOLSENSE "] {
            XCTAssertEqual(SamplerCatalog.kind(forSamplerType: text), .aerosolSense, text)
        }
    }

    func testAnythingElseIsOther() {
        for text in [nil, "", "   ", "Other", "SKC", "Apollo 2", "Aerosol Sense"] as [String?] {
            XCTAssertEqual(SamplerCatalog.kind(forSamplerType: text), .other, String(describing: text))
        }
    }

    func testOtherHasNoDescriptionAndBothKnownKindsDo() {
        XCTAssertNil(SamplerCatalog.description(for: .other))
        XCTAssertEqual(SamplerCatalog.description(for: .apollo)?.kind, .apollo)
        XCTAssertEqual(SamplerCatalog.description(for: .aerosolSense)?.kind, .aerosolSense)
        XCTAssertEqual(SamplerCatalog.description(for: .apollo)?.displayName, "InBio Apollo")
        XCTAssertEqual(SamplerCatalog.description(for: .aerosolSense)?.displayName, "Thermo Fisher AerosolSense")
    }

    func testAimHints() {
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: " apollo"), "Aim at the round grille on the front. That is the air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "AerosolSense"), "Aim at the white stack on top. That is the air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "SKC"), "Aim at the sampler's air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: nil), "Aim at the sampler's air intake.")
    }

    // MARK: Geometry

    func testExactlyOneIntakePartContainingTheIntakePoint() {
        for description in known {
            let intakes = description.parts.filter(\.isIntake)
            XCTAssertEqual(intakes.count, 1, description.displayName)
            guard let intake = intakes.first else { continue }
            let bounds = Self.bounds(of: intake)
            let point = description.intakePoint
            XCTAssertTrue(all(point .>= bounds.min - 1e-5) && all(point .<= bounds.max + 1e-5), "\(description.displayName) intake point \(point) outside \(bounds)")
        }
    }

    func testEveryPartLiesInsideTheBoundingSizeOnTheBaseCenter() {
        for description in known {
            let half = description.boundingSize / 2
            let boxMin = SIMD3<Float>(-half.x, 0, -half.z) - millimeter
            let boxMax = SIMD3<Float>(half.x, description.boundingSize.y, half.z) + millimeter
            for part in description.parts {
                let bounds = Self.bounds(of: part)
                XCTAssertTrue(all(bounds.min .>= boxMin) && all(bounds.max .<= boxMax), "\(description.displayName) \(part.name) \(bounds) outside \(description.boundingSize)")
            }
        }
    }

    func testPartsTouchEveryFaceOfTheBoundingSize() throws {
        for description in known {
            let parts = description.parts.map(Self.bounds(of:))
            let low = parts.map(\.min).reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }
            let high = parts.map(\.max).reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
            let size = high - low
            for axis in 0..<3 {
                XCTAssertEqual(size[axis], description.boundingSize[axis], accuracy: millimeter, "\(description.displayName) axis \(axis)")
            }
            XCTAssertEqual(low.y, 0, accuracy: millimeter, "\(description.displayName) sits on its base")
        }
    }

    func testApolloUsesTheCaliperBodySize() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        let body = try XCTUnwrap(apollo.parts.first { $0.name == "body" })
        guard case let .box(size, _) = body.shape else { return XCTFail("body is a box") }
        XCTAssertEqual(size, SIMD3<Float>(0.1105, 0.119, 0.0635))
        XCTAssertEqual(apollo.boundingSize.x, 0.1105)
        XCTAssertEqual(apollo.boundingSize.z, 0.0635)
        XCTAssertGreaterThanOrEqual(apollo.boundingSize.y, 0.119)
        if apollo.boundingSize.y > 0.119 {
            XCTAssertTrue(apollo.facts.contains { $0.label == "Height with cartridge" }, "A fact explains the taller bounding height")
        }
    }

    func testApolloIntakeIsOnTheFrontFace() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        XCTAssertEqual(apollo.intakePoint.z, apollo.boundingSize.z / 2, accuracy: millimeter)
        XCTAssertEqual(apollo.intakePoint.x, 0, accuracy: millimeter)
    }

    func testAerosolSenseIntakeIsOnTopTowardTheBack() throws {
        let sense = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        let body = try XCTUnwrap(sense.parts.first { $0.name == "body" })
        guard case let .box(size, _) = body.shape else { return XCTFail("body is a box") }
        XCTAssertGreaterThan(sense.intakePoint.y, size.y)
        XCTAssertLessThan(sense.intakePoint.z, 0)
    }

    // MARK: Colors

    func testColorHexParses() throws {
        let rgb = try XCTUnwrap(ColorHex.rgb("#E7E4DD"))
        XCTAssertEqual(rgb.x, 231.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(rgb.y, 228.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(rgb.z, 221.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(ColorHex.rgb("#000000"), SIMD3<Float>(0, 0, 0))
        XCTAssertEqual(ColorHex.rgb("#ffffff"), SIMD3<Float>(1, 1, 1))
    }

    func testColorHexRejectsMalformedText() {
        for text in ["", "#", "E7E4DD", "#E7E4D", "#E7E4DDA", "#GGGGGG", "#E7 4DD", "##E7E4D"] {
            XCTAssertNil(ColorHex.rgb(text), text)
        }
    }

    func testEveryPartColorParses() {
        for description in known {
            for part in description.parts {
                XCTAssertNotNil(ColorHex.rgb(part.colorHex), "\(description.displayName) \(part.name) \(part.colorHex)")
            }
        }
    }

    // MARK: Facts and text

    func testNoEmDashesInAnyText() {
        for description in known {
            let texts = description.facts.flatMap { [$0.label, $0.value, $0.source.rawValue] }
                + [description.displayName, description.aimHint, description.intakeDescription, description.placementDescription]
            for text in texts {
                XCTAssertFalse(text.contains("\u{2014}"), text)
            }
        }
    }

    /// Spec §67: the app never shows airflow numbers, so even the makers' published flow rates stay out.
    func testNoSpeedFlowOrAirChangeFigures() {
        let pattern = #"(?i)(\d+([.,]\d+)?\s*(m/s|cfm|ach|l/min|lpm|lps))|flow rate|air change|litres per|liters per"#
        for description in known {
            let texts = description.facts.flatMap { [$0.label, $0.value] } + [description.intakeDescription, description.placementDescription]
            for text in texts {
                XCTAssertNil(text.range(of: pattern, options: .regularExpression), text)
            }
        }
    }

    func testFactsCiteOnlyTheKnownSources() {
        for description in known {
            XCTAssertFalse(description.facts.isEmpty)
            for fact in description.facts {
                XCTAssertFalse(fact.label.isEmpty)
                XCTAssertFalse(fact.value.isEmpty)
            }
            XCTAssertTrue(description.facts.contains { $0.source == .estimate }, "\(description.displayName) says which sizes are estimated")
        }
        XCTAssertEqual(Set(SamplerFactSource.allCases.map(\.rawValue)), ["Owner's measurement", "Manufacturer", "Reseller listing", "Estimate"])
    }

    /// Only the Apollo body (owner's calipers) and its cartridge (owner's CAD part) are sized from a
    /// source. The AerosolSense body height is derived from the listing's overall height minus an
    /// estimated stack, so it counts as estimated. Every other part is sized by eye.
    func testEveryEstimatedDimensionIsFlagged() {
        let sourced: Set<String> = ["apollo.body", "apollo.cartridge"]
        for description in known {
            for part in description.parts {
                let key = "\(description.kind.rawValue).\(part.name)"
                XCTAssertEqual(part.dimensionsAreEstimated, !sourced.contains(key), key)
            }
        }
    }

    func testPartNamesAreUniqueAndRotationsAreUsable() {
        for description in known {
            XCTAssertEqual(Set(description.parts.map(\.name)).count, description.parts.count, description.displayName)
            for part in description.parts where part.rotationRadians != 0 {
                XCTAssertEqual(simd_length(part.rotationAxis), 1, accuracy: 1e-5, part.name)
            }
        }
    }

    // MARK: Helpers

    /// Axis-aligned bounds of a part placed on the base center, after its rotation.
    static func bounds(of part: SamplerPart) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        let half: SIMD3<Float>
        switch part.shape {
        case let .box(size, _): half = size / 2
        case let .cylinder(radius, height): half = SIMD3(radius, height / 2, radius)
        case let .sphere(radius): half = SIMD3(repeating: radius)
        }
        let rotation = part.rotationRadians == 0
            ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            : simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        for corner in 0..<8 {
            let sign = SIMD3<Float>(corner & 1 == 0 ? -1 : 1, corner & 2 == 0 ? -1 : 1, corner & 4 == 0 ? -1 : 1)
            let point = part.position + rotation.act(sign * half)
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        return (low, high)
    }
}
