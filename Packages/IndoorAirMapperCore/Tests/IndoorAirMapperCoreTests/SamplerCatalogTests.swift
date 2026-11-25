import XCTest
import simd
@testable import IndoorAirMapperCore

final class SamplerCatalogTests: XCTestCase {
    private let millimeter: Float = 0.001
    private var known: [SamplerModelDescription] {
        SamplerKind.allCases.compactMap { SamplerCatalog.description(for: $0) } + [SamplerCatalog.description(for: .apollo, onTripod: true)].compactMap { $0 }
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
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: " apollo"), "Aim at the grille on the side with the logo, not the one above the power jack. That's the air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "AerosolSense"), "Aim at the white stack on top. That is the air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "SKC"), "Aim at the sampler's air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: nil), "Aim at the sampler's air intake.")
    }

    // MARK: Geometry

    /// A model whose intake is not confirmed yet (the OOTA, task 105) has no intake part; its own test says so.
    func testExactlyOneIntakePartContainingTheIntakePoint() {
        for description in known where !description.measurementsAreProvisional {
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
        guard case let .roundedPrism(size, cornerRadius, _, frontHole, backHole) = body.shape else { return XCTFail("body is a rounded prism") }
        XCTAssertEqual(size, SamplerCatalog.apolloBodySize)
        // The owner's video, frame 46: the corners round over 17 to 20 mm.
        XCTAssertEqual(cornerRadius, 0.019, accuracy: 0.0015)
        XCTAssertGreaterThan(frontHole.z, 0, "the front face is open where the grille is")
        XCTAssertEqual(backHole, frontHole, "the back has the same round opening")
        XCTAssertEqual(Self.bounds(of: body).min.y, SamplerCatalog.apolloFootHeight, accuracy: 1e-6, "the shell sits on its rubber strips")
        XCTAssertEqual(apollo.boundingSize.x, 0.1105, accuracy: 0.001)
        XCTAssertEqual(apollo.boundingSize.z, 0.0635, accuracy: 0.002, "only the jack and the label stand proud")
        // The strips under the shell, the shell, and the cartridge standing about 27 mm above it.
        XCTAssertEqual(apollo.boundingSize.y, 0.003 + 0.119 + 0.027, accuracy: 0.002)
    }

    /// The owner's video, frames 46 and 47: 25 slats, curving a little clockwise going outward.
    func testApolloGrilleMatchesTheVideo() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        let grille = try XCTUnwrap(apollo.parts.first { $0.name == "grille" })
        guard case let .swirlGrille(hub, outer, slats, sweep, _) = grille.shape else { return XCTFail("grille is a swirl grille") }
        XCTAssertEqual(slats, 25)
        XCTAssertLessThan(sweep, -0.2, "slats curve clockwise going outward")
        XCTAssertGreaterThan(sweep, -0.5, "a gentle curve, not a spiral")
        XCTAssertEqual(hub / outer, 0.33, accuracy: 0.03)
        XCTAssertEqual(outer * 2, 0.0845, accuracy: 0.002, "84.5 mm across")
        XCTAssertEqual(grille.position.y - SamplerCatalog.apolloFootHeight, 0.064, accuracy: 0.001, "64 mm above the bottom of the shell")
        XCTAssertTrue(grille.isIntake)
        // Frame 46: the grille and hub are near black with a hint of navy (about #24232A in the
        // video), and the middle of the hub has a small dark dot, not a light.
        let tone = try XCTUnwrap(ColorHex.rgb(grille.colorHex))
        XCTAssertLessThan(tone.max(), 0.2, "near black")
        XCTAssertGreaterThan(tone.z, tone.x, "a hint of navy")
        let dot = try XCTUnwrap(apollo.parts.first { $0.name == "hubDot" })
        XCTAssertLessThan(try XCTUnwrap(ColorHex.rgb(dot.colorHex)).max(), 0.35, "a dark dot")
        guard case let .cylinder(dotRadius, _) = dot.shape else { return XCTFail("the dot is round") }
        XCTAssertEqual(dotRadius * 2, 0.0045, accuracy: 0.001)
        // Seen at an angle through the slats, only the dark inside shows: the dark disc behind the
        // grille reaches past the opening in the face and sits close behind the slats.
        let cavity = try XCTUnwrap(apollo.parts.first { $0.name == "cavity" })
        let body = try XCTUnwrap(apollo.parts.first { $0.name == "body" })
        guard case let .cylinder(cavityRadius, _) = cavity.shape, case let .roundedPrism(_, _, _, opening, _) = body.shape else { return XCTFail("shapes") }
        XCTAssertGreaterThan(cavityRadius, opening.z)
        XCTAssertLessThanOrEqual(grille.position.z - cavity.position.z, 0.0025)
        for removed in ["cassette", "grilleRing0", "grilleSpoke0", "statusLight", "accentDot", "collectionStrip", "backSlotLeft", "backSlotRight", "backLabel", "hubLight"] {
            XCTAssertFalse(apollo.parts.contains { $0.name == removed }, removed)
        }
    }

    /// The owner's video, frames 33 to 39 and 61: the back has a round grille like the front (seen
    /// from behind, its slats curve the same way), with no slots or label.
    func testApolloBackHasARoundGrilleToo() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        let front = try XCTUnwrap(apollo.parts.first { $0.name == "grille" })
        let back = try XCTUnwrap(apollo.parts.first { $0.name == "backGrille" })
        XCTAssertEqual(back.shape, front.shape)
        XCTAssertEqual(back.position, SIMD3(front.position.x, front.position.y, -front.position.z))
        XCTAssertEqual(back.rotationRadians, .pi, accuracy: 1e-5, "turned to face the back")
        XCTAssertEqual(back.rotationAxis, SIMD3<Float>(0, 1, 0))
        XCTAssertFalse(back.isIntake)
        for name in ["backBevel", "backCavity", "backHubDot"] {
            XCTAssertTrue(apollo.parts.contains { $0.name == name }, name)
        }
    }

    /// The owner's video, frames 46, 61, 13 and 73: an opaque white cartridge standing 27 mm out of a
    /// slot across the top near the intake (logo) face, five pockets on its face toward the jack, and
    /// three short marks behind the slot. Measured again with the camera's nearness allowed for (task
    /// b82, frames 30, 45, 46, 47, 59, 61 and 73): about 68 mm wide, the slot about 19 mm in from the
    /// logo face, at the seam.
    func testApolloCartridgeStandsInTheSlotNearTheIntake() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        let top = SamplerCatalog.apolloFootHeight + SamplerCatalog.apolloBodySize.y
        let cartridge = try XCTUnwrap(apollo.parts.first { $0.name == "cartridge" })
        guard case let .box(size, _) = cartridge.shape else { return XCTFail("the cartridge is a box") }
        XCTAssertEqual(cartridge.opacity, 1, "opaque")
        XCTAssertEqual(size.x, 0.068, accuracy: 0.001)
        XCTAssertEqual(size.z, 0.004, accuracy: 0.001)
        XCTAssertEqual(Self.bounds(of: cartridge).max.y - top, 0.027, accuracy: 0.001)
        XCTAssertLessThan(Self.bounds(of: cartridge).min.y, top, "seated in the slot")
        XCTAssertEqual(cartridge.position.z, SamplerCatalog.apolloBodySize.z / 2 - 0.019, accuracy: 0.001, "19 mm in from the front, at the seam")
        XCTAssertEqual(cartridge.position.x, 0, accuracy: 0.001)
        let slot = try XCTUnwrap(apollo.parts.first { $0.name == "topSlot" })
        XCTAssertEqual(slot.position.z, cartridge.position.z, accuracy: 1e-6)
        let pockets = apollo.parts.filter { $0.name.hasPrefix("cartridgePocket") }
        XCTAssertEqual(pockets.count, 5)
        for pocket in pockets {
            XCTAssertLessThan(pocket.position.z, cartridge.position.z, "on the face toward the back, where the jack is")
            XCTAssertGreaterThan(pocket.position.y, top)
        }
        let marks = apollo.parts.filter { $0.name.hasPrefix("topMark") }
        XCTAssertEqual(marks.count, 3, "three short marks on top, behind the slot")
        for mark in marks {
            XCTAssertLessThan(mark.position.z, slot.position.z)
            XCTAssertEqual(Self.bounds(of: mark).min.y, top, accuracy: 0.0005)
        }
    }

    /// The owner's video, frames 7, 13, 34, 36 and 39: a 5 mm tripod mount, its long side across the
    /// width, blue on its sides and a black pad over the whole of its bottom, with a blue threaded
    /// insert under the middle of the base, where the stand meets it. Measured again with the camera's
    /// nearness allowed for (task b82, s_013, s_014, t_009, r4_009, r4_010): about 58 by 40 mm, its
    /// middle about 4.5 mm toward the front, the insert about 22 mm across.
    func testApolloOnATripodStandsOnItsMount() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo, onTripod: true))
        XCTAssertTrue(apollo.isOnTripod)
        XCTAssertEqual(SamplerCatalog.apolloTripodMountThickness, 0.005)
        XCTAssertFalse(apollo.parts.contains { $0.name.hasPrefix("rubberStrip") || $0.name.hasPrefix("rubberFoot") }, "no rubber strips on the tripod mount")
        XCTAssertEqual(apollo.intakePoint.y, 0.069, accuracy: 1e-5, "5 mm mount and 64 mm up the shell")
        let body = try XCTUnwrap(apollo.parts.first { $0.name == "body" })
        XCTAssertEqual(Self.bounds(of: body).min.y, 0.005, accuracy: 1e-6)
        let mount = try XCTUnwrap(apollo.parts.first { $0.name == "tripodMount" })
        guard case let .box(size, _) = mount.shape else { return XCTFail("the mount is a box") }
        XCTAssertEqual(size.x, 0.058, accuracy: 0.001)
        XCTAssertEqual(size.z, 0.040, accuracy: 0.001)
        XCTAssertEqual(Self.bounds(of: mount).max.y, 0.005, accuracy: 1e-6)
        XCTAssertEqual(mount.position.x, 0, accuracy: 1e-6, "centered across the width")
        XCTAssertEqual(mount.position.z, 0.0045, accuracy: 0.001, "toward the front (logo) face")
        let pad = try XCTUnwrap(apollo.parts.first { $0.name == "tripodPad" })
        guard case let .box(padSize, _) = pad.shape else { return XCTFail("the pad is a box") }
        XCTAssertEqual(padSize.x, size.x, accuracy: 1e-6, "no blue frame shows around the pad from below")
        XCTAssertEqual(padSize.z, size.z, accuracy: 1e-6)
        XCTAssertEqual(pad.position.z, mount.position.z, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(Self.bounds(of: pad).max.y, Self.bounds(of: mount).min.y + 1e-6, "under the mount, not through its sides")
        let insert = try XCTUnwrap(apollo.parts.first { $0.name == "tripodInsert" })
        guard case let .cylinder(radius, _) = insert.shape else { return XCTFail("the insert is round") }
        XCTAssertEqual(radius * 2, 0.022, accuracy: 0.001)
        XCTAssertEqual(insert.position.x, 0, accuracy: 1e-6)
        XCTAssertEqual(insert.position.z, 0, accuracy: 1e-6, "under the middle of the base")
        XCTAssertLessThanOrEqual(abs(insert.position.z - mount.position.z) + radius, size.z / 2, "within the mount")
        XCTAssertTrue(apollo.parts.contains { $0.name == "tripodThread" })
        let lowest = apollo.parts.map { Self.bounds(of: $0).min.y }.min()
        XCTAssertEqual(lowest ?? -1, 0, accuracy: 1e-6, "the mount is what stands on the surface")
    }

    /// The owner (2026-11-03, 2026-11-05): an Apollo without a tripod stands on two strips of rubber in
    /// the two little grooves on its bottom. The video (frames 34, 36 and 39, and the frames at 16.3 to
    /// 19.9 s) shows the grooves empty beside the maker's label, running front to back, about 30 mm
    /// apart and 6 to 7 mm wide, mostly under the tripod mount. The strips themselves aren't in the
    /// video, so their size is flagged as estimated; 3 mm high as before.
    func testApolloOnASurfaceStandsOnTwoRubberStrips() throws {
        let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        XCTAssertFalse(apollo.isOnTripod)
        XCTAssertEqual(SamplerCatalog.apolloFootHeight, 0.003)
        XCTAssertEqual(apollo.intakePoint.y, 0.067, accuracy: 1e-5, "3 mm strips and 64 mm up the shell")
        for name in ["tripodMount", "tripodPad", "tripodInsert", "tripodThread"] {
            XCTAssertFalse(apollo.parts.contains { $0.name == name }, name)
        }
        XCTAssertFalse(apollo.parts.contains { $0.name.hasPrefix("rubberFoot") }, "no round feet any more")
        let strips = apollo.parts.filter { $0.name.hasPrefix("rubberStrip") }
        XCTAssertEqual(strips.count, 2)
        // Where the flat of the bottom ends: the shell's front and back edges round over 10 mm.
        let flatHalfDepth = SamplerCatalog.apolloBodySize.z / 2 - 0.010
        for strip in strips {
            guard case let .box(size, cornerRadius) = strip.shape else { return XCTFail("a strip is a box") }
            XCTAssertEqual(cornerRadius, 0, "plain boxes: a rounded box costs about 600 triangles")
            XCTAssertEqual(size.y, 0.003, accuracy: 1e-6)
            XCTAssertEqual(size.x, 0.006, accuracy: 0.001, "the grooves are 6 to 7 mm wide")
            XCTAssertEqual(size.z, 0.040, accuracy: 0.004, "front to back along the grooves")
            XCTAssertTrue(strip.dimensionsAreEstimated, "the strips are not in the video")
            XCTAssertEqual(Self.bounds(of: strip).min.y, 0, accuracy: 1e-6, "on the surface")
            XCTAssertEqual(Self.bounds(of: strip).max.y, SamplerCatalog.apolloFootHeight, accuracy: 1e-6, "up to the shell")
            XCTAssertEqual(abs(strip.position.x), 0.015, accuracy: 0.002, "about 30 mm apart, either side of the label")
            XCTAssertEqual(strip.position.z, 0, accuracy: 1e-6, "centered front to back")
            XCTAssertLessThanOrEqual(abs(strip.position.z) + size.z / 2, flatHalfDepth + 1e-6, "on the flat of the bottom")
        }
        XCTAssertEqual(Set(strips.map { $0.position.x > 0 }).count, 2, "one on each side of the middle")
        XCTAssertEqual(SamplerCatalog.description(for: .aerosolSense, onTripod: true), SamplerCatalog.description(for: .aerosolSense), "no tripod for an AerosolSense")
    }

    /// The owner (2026-11-03): the air goes in through the face with the logo, the face without the
    /// power jack. That face is the model's front (+Z): the intake grille, the cartridge near it,
    /// the jack on the back, the lab's label on the left seen from the front.
    func testTheLogoFaceIsTheApolloFront() throws {
        for apollo in [SamplerCatalog.description(for: .apollo), SamplerCatalog.description(for: .apollo, onTripod: true)].compactMap({ $0 }) {
            let front = SamplerCatalog.apolloBodySize.z / 2
            let grille = try XCTUnwrap(apollo.parts.first { $0.name == "grille" })
            XCTAssertTrue(grille.isIntake)
            XCTAssertGreaterThan(grille.position.z, 0)
            XCTAssertGreaterThan(apollo.intakePoint.z, front - 0.008)
            let jack = try XCTUnwrap(apollo.parts.first { $0.name == "powerJack" })
            XCTAssertLessThan(jack.position.z, -front, "the jack is on the back")
            let label = try XCTUnwrap(apollo.parts.first { $0.name == "sideLabel" })
            XCTAssertLessThan(label.position.x, 0, "the label's side is on the left seen from the front")
            let seam = try XCTUnwrap(apollo.parts.first { $0.name == "seam" })
            XCTAssertEqual(seam.position.z, front - 0.019, accuracy: 1e-6, "19 mm in from the logo face")
        }
    }

    /// Task b82, frames 45, 46, 11 and 66: the power jack's center is about 10 mm above the bottom of
    /// the shell (one jack's width above the edge), not 14.5 mm (that was measured from the bottom of
    /// the tripod mount). Its silver ring is about 8.4 mm across, its dark middle about 5.6 mm.
    func testApolloPowerJackSitsLowOnTheBack() throws {
        for onTripod in [false, true] {
            let apollo = try XCTUnwrap(SamplerCatalog.description(for: .apollo, onTripod: onTripod))
            let body = try XCTUnwrap(apollo.parts.first { $0.name == "body" })
            let shellBottom = Self.bounds(of: body).min.y
            let jack = try XCTUnwrap(apollo.parts.first { $0.name == "powerJack" })
            let hole = try XCTUnwrap(apollo.parts.first { $0.name == "powerJackHole" })
            XCTAssertEqual(jack.position.y - shellBottom, 0.010, accuracy: 0.001)
            XCTAssertEqual(jack.position.x, 0, accuracy: 1e-6)
            guard case let .cylinder(jackRadius, _) = jack.shape, case let .cylinder(holeRadius, _) = hole.shape else { return XCTFail("round") }
            XCTAssertEqual(jackRadius * 2, 0.0084, accuracy: 0.0005)
            XCTAssertEqual(holeRadius * 2, 0.0056, accuracy: 0.0005)
            XCTAssertEqual(hole.position.y, jack.position.y, accuracy: 1e-6)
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
        XCTAssertEqual(apollo.intakePoint.y, 0.067, accuracy: 1e-5, "3 mm feet and 64 mm up the shell")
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
        case let .roundedPrism(size, _, _, _, _): half = size / 2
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
