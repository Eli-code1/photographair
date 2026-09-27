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

    /// The body is centered on the base center, so the sampler stands where its annotation says.
    func testBodyIsCenteredOnTheBaseCenter() throws {
        for description in known {
            let body = try XCTUnwrap(description.parts.first { $0.name == "body" }, description.displayName)
            XCTAssertEqual(body.position.x, 0, accuracy: 1e-6)
            XCTAssertEqual(body.position.z, 0, accuracy: 1e-6)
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
        XCTAssertEqual(SamplerCatalog.apolloBodySize, SIMD3<Float>(0.1105, 0.119, 0.0635))
        let body = try XCTUnwrap(apollo.parts.first { $0.name == "body" })
        guard case let .box(size, _) = body.shape else { return XCTFail("body is a box") }
        // The caliper height includes the rubber feet the body stands on.
        let bodyBounds = Self.bounds(of: body)
        XCTAssertEqual(size.x, 0.1105)
        XCTAssertEqual(size.z, 0.0635)
        XCTAssertEqual(bodyBounds.max.y, 0.119, accuracy: 1e-6)
        let feet = apollo.parts.filter { $0.name.hasPrefix("foot") }
        XCTAssertFalse(feet.isEmpty)
        for foot in feet {
            XCTAssertEqual(Self.bounds(of: foot).min.y, 0, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(Self.bounds(of: foot).max.y, bodyBounds.min.y)
        }
        XCTAssertEqual(apollo.boundingSize.x, 0.1105, accuracy: 1e-6)
        // Taller and deeper than the body only by the cassette hanging on the front and its tabs.
        XCTAssertGreaterThanOrEqual(apollo.boundingSize.y, 0.119)
        XCTAssertLessThan(apollo.boundingSize.y, 0.119 + 0.010)
        XCTAssertGreaterThanOrEqual(apollo.boundingSize.z, 0.0635)
        XCTAssertLessThan(apollo.boundingSize.z, 0.0635 + 0.008)
    }

    func testApolloHasTheDetailCounts() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        XCTAssertEqual(apollo.parts.filter { $0.name.hasPrefix("fanBlade") }.count, SamplerCatalog.apolloFanBladeCount * 2, "two segments per curved blade")
        XCTAssertEqual(SamplerCatalog.apolloFanBladeCount, 7)
        XCTAssertEqual(apollo.parts.filter { $0.name.hasPrefix("grilleRing") }.count, SamplerCatalog.apolloGrilleRingCount)
        XCTAssertEqual(apollo.parts.filter { $0.name.hasPrefix("grilleSpoke") }.count, SamplerCatalog.apolloGrilleSpokeCount)
        XCTAssertTrue(apollo.parts.contains { $0.name == "cassette" })
        XCTAssertEqual(apollo.parts.filter { $0.name.hasPrefix("cassetteRib") }.count, 2, "an X of two ribs")
        XCTAssertEqual(apollo.parts.filter { $0.name.hasPrefix("cassetteTab") }.count, 2)
    }

    /// The owner asked for depictions only: no lettering and no maker's logo on the models.
    func testNoLetteringOrLogoParts() {
        for description in known {
            for part in description.parts {
                let name = part.name.lowercased()
                XCTAssertFalse(name.contains("logo") || name.contains("text") || name.contains("letter"), part.name)
            }
        }
    }

    func testBodyMaterials() throws {
        let apolloBody = try XCTUnwrap(SamplerCatalog.description(for: .apollo)?.parts.first { $0.name == "body" })
        XCTAssertEqual(apolloBody.colorHex, "#E7E4DD")
        XCTAssertEqual(apolloBody.roughness, 0.35, accuracy: 0.05)
        XCTAssertLessThan(apolloBody.metallic, 0.1)
        let senseBody = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense)?.parts.first { $0.name == "body" })
        XCTAssertEqual(senseBody.colorHex, "#B7B9BA")
        XCTAssertEqual(senseBody.roughness, 0.4, accuracy: 0.05)
        XCTAssertGreaterThan(senseBody.metallic, 0.5)
    }

    func testAerosolSenseUsesTheListingSize() throws {
        let sense = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        XCTAssertEqual(sense.boundingSize.x, 0.356, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.y, 0.368, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.z, 0.330, accuracy: 0.001)
    }

    func testApolloIntakeIsOnTheFrontFace() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        XCTAssertEqual(apollo.intakePoint.z, SamplerCatalog.apolloBodySize.z / 2, accuracy: millimeter)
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

    /// Only the Apollo body (owner's calipers) is sized from a source. The cassette is the owner's
    /// CAD proportions scaled to fit, and the AerosolSense body height is the listing's overall
    /// height less estimated feet and stack, so both count as estimated. Everything else is by eye.
    func testEveryEstimatedDimensionIsFlagged() {
        let sourced: Set<String> = ["apollo.body"]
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
        case let .ring(_, outerRadius, thickness): half = SIMD3(outerRadius, outerRadius, thickness / 2)
        case let .paddle(width, height, thickness, _): half = SIMD3(width / 2, height / 2, thickness / 2)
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
