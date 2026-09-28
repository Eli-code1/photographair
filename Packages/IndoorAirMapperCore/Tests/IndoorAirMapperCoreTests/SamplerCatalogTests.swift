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
        guard case let .roundedPrism(size, cornerRadius, _, hole) = body.shape else { return XCTFail("body is a rounded prism") }
        XCTAssertEqual(size, SamplerCatalog.apolloBodySize)
        XCTAssertEqual(cornerRadius, size.x / 5, accuracy: 0.002, "corners about a fifth of the width")
        XCTAssertGreaterThan(hole.z, 0, "the front face is open where the grille is")
        XCTAssertEqual(Self.bounds(of: body).min.y, 0, accuracy: 1e-6, "stands on its flat bottom")
        XCTAssertFalse(apollo.parts.contains { $0.name.hasPrefix("foot") }, "no feet")
        XCTAssertEqual(apollo.boundingSize.x, 0.1105, accuracy: 0.001)
        XCTAssertEqual(apollo.boundingSize.z, 0.0635, accuracy: 0.002, "only the jack and back details stand proud")
        // The collection strip stands about 35 mm above the body.
        XCTAssertEqual(apollo.boundingSize.y, 0.119 + 0.035, accuracy: 0.002)
    }

    func testApolloGrilleMatchesThePhotos() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        let grille = try XCTUnwrap(apollo.parts.first { $0.name == "grille" })
        guard case let .swirlGrille(hub, outer, slats, sweep, _) = grille.shape else { return XCTFail("grille is a swirl grille") }
        XCTAssertEqual(slats, 28)
        XCTAssertLessThan(sweep, 0, "slats curve clockwise going outward")
        XCTAssertEqual(hub / outer, 0.3, accuracy: 0.05)
        XCTAssertEqual(outer * 2 / SamplerCatalog.apolloBodySize.x, 0.8, accuracy: 0.08, "opening about 80 percent of the face")
        XCTAssertGreaterThan(grille.position.y, SamplerCatalog.apolloBodySize.y / 2, "a little above the middle")
        XCTAssertTrue(grille.isIntake)
        let strip = try XCTUnwrap(apollo.parts.first { $0.name == "collectionStrip" })
        XCTAssertLessThan(strip.opacity, 1, "translucent")
        XCTAssertLessThan(strip.position.x, 0, "slightly left of center seen from the front")
        for removed in ["cassette", "grilleRing0", "grilleSpoke0", "statusLight", "accentDot"] {
            XCTAssertFalse(apollo.parts.contains { $0.name == removed }, removed)
        }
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

    /// The Apollo is matte white plastic; the owner confirmed the AerosolSense body is brushed grey
    /// with a slight metallic finish, and its sampling head is white.
    func testBodyMaterials() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo)?.parts.first { $0.name == "body" })
        XCTAssertGreaterThan(try XCTUnwrap(ColorHex.rgb(apollo.colorHex)).min(), 0.85)
        XCTAssertGreaterThanOrEqual(apollo.roughness, 0.5)
        XCTAssertEqual(apollo.metallic, 0)
        let sense = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        let body = try XCTUnwrap(sense.parts.first { $0.name == "body" })
        XCTAssertEqual(body.colorHex, "#B7B9BA")
        XCTAssertEqual(body.roughness, 0.4, accuracy: 0.05)
        XCTAssertGreaterThan(body.metallic, 0.5)
        let head = try XCTUnwrap(sense.parts.first { $0.name == "samplingHead" })
        XCTAssertGreaterThan(try XCTUnwrap(ColorHex.rgb(head.colorHex)).min(), 0.9)
    }

    func testAerosolSenseHeadAndLid() throws {
        let sense = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        let width = SamplerCatalog.aerosolSenseOverallSize.x
        let head = try XCTUnwrap(sense.parts.first { $0.name == "samplingHead" })
        let cap = try XCTUnwrap(sense.parts.first { $0.name == "headCap" })
        guard case let .cylinder(headRadius, headHeight) = head.shape, case let .cylinder(capRadius, _) = cap.shape else { return XCTFail("cylinders") }
        XCTAssertEqual(headRadius * 2 / width, 0.25, accuracy: 0.03)
        XCTAssertEqual(headHeight / width, 0.20, accuracy: 0.03)
        XCTAssertEqual(capRadius / headRadius, 1.4, accuracy: 0.1)
        XCTAssertEqual(head.position.x, 0, accuracy: 1e-6)
        XCTAssertLessThan(head.position.z, 0, "toward the back")
        XCTAssertTrue(cap.isIntake)
        XCTAssertTrue(sense.parts.contains { $0.name == "lid" })
        XCTAssertTrue(sense.parts.contains { $0.name == "frontSlot" })
        for removed in ["door", "doorLock", "statusLight", "controlPanel", "intakeSlot", "stackCollar"] {
            XCTAssertFalse(sense.parts.contains { $0.name.hasPrefix(removed) }, removed)
        }
    }

    func testAerosolSenseUsesTheListingSize() throws {
        let sense = try XCTUnwrap(SamplerCatalog.description(for: .aerosolSense))
        XCTAssertEqual(sense.boundingSize.x, 0.356, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.y, 0.368, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.z, 0.330, accuracy: 0.001)
    }

    func testApolloIntakeIsOnTheFrontFace() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        // The grille sits a few millimeters behind the front face, at the bottom of the dished bevel.
        XCTAssertLessThanOrEqual(apollo.intakePoint.z, SamplerCatalog.apolloBodySize.z / 2)
        XCTAssertGreaterThan(apollo.intakePoint.z, SamplerCatalog.apolloBodySize.z / 2 - 0.008)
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

    /// Only the Apollo body (owner's calipers) is sized from a source. The AerosolSense body height
    /// is the listing's overall height less an estimated head and feet. Everything else is by eye.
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
        case let .roundedPrism(size, _, _, _): half = size / 2
        case let .bevelRing(_, outerRadius, depth): half = SIMD3(outerRadius, outerRadius, depth / 2)
        case let .swirlGrille(_, outerRadius, _, _, thickness): half = SIMD3(outerRadius, outerRadius, thickness / 2)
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
