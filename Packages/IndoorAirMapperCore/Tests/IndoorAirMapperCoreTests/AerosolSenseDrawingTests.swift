import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 148: the AerosolSense drawing rebuilt from the owner's photos of the lab's unit (about 45, every side).
/// Metres, +Y up, +Z toward the front, +X to the right as you face the front, origin at the base centre.
final class AerosolSenseDrawingTests: XCTestCase {
    private var sense: SamplerModelDescription { SamplerCatalog.aerosolSense }

    private func part(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> SamplerPart {
        try XCTUnwrap(sense.parts.first { $0.name == name }, "\(name) is drawn", file: file, line: line)
    }

    private func rotation(of part: SamplerPart) -> simd_quatf {
        part.rotationRadians == 0 ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) : simd_quatf(angle: part.rotationRadians, axis: part.rotationAxis)
    }

    /// The way a flat part's +Z face (a box or plate) points after its rotation.
    private func faceNormal(_ part: SamplerPart) -> SIMD3<Float> { rotation(of: part).act(SIMD3(0, 0, 1)) }

    private func bounds(_ part: SamplerPart) -> (min: SIMD3<Float>, max: SIMD3<Float>) { SamplerCatalog.boundingBox(of: [part]) }

    // MARK: Size

    func testTheDrawingKeepsTheListedOverallSize() {
        XCTAssertEqual(SamplerCatalog.aerosolSenseOverallSize, SIMD3<Float>(0.356, 0.368, 0.330))
        let box = SamplerCatalog.boundingBox(of: sense.parts)
        XCTAssertEqual(box.max.x - box.min.x, 0.356, accuracy: 0.001)
        XCTAssertEqual(box.min.y, 0, accuracy: 1e-5, "the feet stand on the surface")
        XCTAssertEqual(box.max.y, 0.368, accuracy: 0.0005, "the top of the cap is the top of the unit")
        XCTAssertEqual(box.max.z - box.min.z, 0.330, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.x, 0.356, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.y, 0.368, accuracy: 0.001)
        XCTAssertEqual(sense.boundingSize.z, 0.330, accuracy: 0.001)
    }

    // MARK: Body, plinth and feet

    func testTheBodyStandsOnAPlinthAndFourFeet() throws {
        let body = bounds(try part("body"))
        XCTAssertEqual(body.min.y, 0.016, accuracy: 0.001, "feet and plinth about 16 mm")
        XCTAssertEqual(body.max.y, 0.230, accuracy: 0.001, "about 214 mm of body")
        XCTAssertEqual(body.max.x - body.min.x, 0.356, accuracy: 0.001)
        let plinth = bounds(try part("plinth"))
        XCTAssertEqual(plinth.max.y, 0.016, accuracy: 0.001)
        XCTAssertLessThan(plinth.max.x - plinth.min.x, 0.356, "a little inset from the body")
        // The first pictures showed it sticking out under the bottom bevel; it stays under the body's bottom face.
        let bottomEdge = bounds(try part("bottomBevelBlock"))
        XCTAssertLessThan(plinth.max.z, (bottomEdge.min.z + bottomEdge.max.z) / 2, "inset from the bottom of the bevelled front")
        XCTAssertGreaterThan(plinth.min.z, bounds(try part("body")).min.z, "inset from the back")
        for index in 0..<4 {
            let foot = try part("foot\(index)")
            guard case let .cylinder(radius, _) = foot.shape else { return XCTFail("round feet") }
            XCTAssertEqual(radius * 2, 0.012, accuracy: 0.003, "about 12 mm across")
            XCTAssertEqual(bounds(foot).min.y, 0, accuracy: 1e-5)
            XCTAssertGreaterThan(abs(foot.position.x), 0.12, "near a corner")
            XCTAssertLessThanOrEqual(bounds(foot).max.z, plinth.max.z, "under the plinth")
            XCTAssertGreaterThanOrEqual(bounds(foot).min.z, plinth.min.z, "under the plinth")
            XCTAssertEqual(foot.colorHex, "#2B2B2D")
        }
    }

    func testTheBodyIsAboutTwentySevenCentimetresDeepWithTheBackBlockBehind() throws {
        let front = bounds(try part("panelFront")).max.z
        let bodyBack = bounds(try part("body")).min.z
        XCTAssertEqual(front - bodyBack, 0.27, accuracy: 0.005)
        let back = bounds(try part("backBlock"))
        XCTAssertEqual(bodyBack - SamplerCatalog.boundingBox(of: sense.parts).min.z, 0.06, accuracy: 0.003, "the back block is about 6 cm deep")
        XCTAssertEqual((back.max.x - back.min.x) / 0.356, 0.7, accuracy: 0.05, "about 0.7 of the body width, centred")
        XCTAssertEqual((back.max.x + back.min.x) / 2, 0, accuracy: 1e-5)
        let bevel = bounds(try part("backBevelBlock"))
        XCTAssertEqual((max(back.max.y, bevel.max.y) - 0.016) / (0.230 - 0.016), 0.7, accuracy: 0.05, "lower than the body")
        XCTAssertNotEqual(try part("backBevelBlock").rotationRadians, 0, "its top back edge is bevelled")
        XCTAssertTrue(sense.parts.contains { $0.name == "powerCable" })
    }

    // MARK: The front: bevels, strip, panel

    /// A rectangle with its two front corners cut off at 45 degrees, about 37 mm tall and 35 mm deep each.
    func testTheTopAndBottomFrontEdgesAreBevelledAtFortyFiveDegrees() throws {
        let up = SIMD3<Float>(0, 1, 1) / sqrt(2), down = SIMD3<Float>(0, -1, 1) / sqrt(2)
        for (name, normal) in [("panelTopBevel", up), ("stripTopBevel", up), ("panelBottomBevel", down), ("stripBottomBevel", down)] {
            let plate = try part(name)
            XCTAssertEqual(simd_dot(faceNormal(plate), normal), 1, accuracy: 1e-4, "\(name) faces \(normal)")
            let box = bounds(plate)
            XCTAssertEqual(box.max.y - box.min.y, 0.036, accuracy: 0.004, "\(name): about 37 mm tall")
            XCTAssertEqual(box.max.z - box.min.z, 0.036, accuracy: 0.004, "\(name): about 35 mm deep")
        }
        XCTAssertEqual(bounds(try part("panelTopBevel")).max.y, 0.230, accuracy: 0.001, "the top bevel starts at the top")
        XCTAssertEqual(bounds(try part("panelBottomBevel")).min.y, 0.016, accuracy: 0.001, "the bottom bevel ends at the plinth")
        // The bottom bevel faces down and reads darker, the top one faces up and reads lighter: both are the brushed metal.
        XCTAssertEqual(try part("panelBottomBevel").colorHex, try part("panelTopBevel").colorHex)
    }

    func testOnlyTheFrontIsBevelled() throws {
        let bodyMiddle = (bounds(try part("body")).min.z + bounds(try part("panelFront")).max.z) / 2
        for plate in sense.parts where plate.name.contains("Bevel") {
            if plate.name.hasPrefix("back") {
                XCTAssertLessThan(bounds(plate).max.y, 0.2, "\(plate.name): the back block's bevel is below the body top")
                continue
            }
            XCTAssertGreaterThan(plate.position.z, bodyMiddle, "\(plate.name) is on the front")
        }
        // The body's back corners stay square: nothing turned at the back of the body above the back block.
        let backBlockTop = bounds(try part("backBevelBlock")).max.y
        for other in sense.parts where other.rotationRadians != 0 && other.position.z < bodyMiddle {
            XCTAssertLessThanOrEqual(bounds(other).max.y, backBlockTop + 1e-4, other.name)
        }
    }

    func testTheFrontIsANarrowLeftStripAndTheMainPanelWithAThinDarkGap() throws {
        let strip = bounds(try part("stripFront"))
        let panel = bounds(try part("panelFront"))
        let gap = bounds(try part("gapFront"))
        XCTAssertEqual(strip.min.x, -0.178, accuracy: 0.004, "from the left edge as you face it")
        XCTAssertEqual(strip.max.x - (-0.178), 0.052, accuracy: 0.003, "about 52 mm wide")
        XCTAssertEqual(gap.max.x - gap.min.x, 0.0025, accuracy: 0.0006, "2 to 3 mm")
        XCTAssertEqual(gap.min.x, strip.max.x, accuracy: 1e-4)
        XCTAssertEqual(panel.min.x, gap.max.x, accuracy: 1e-4)
        XCTAssertEqual(panel.max.x, 0.178, accuracy: 0.004)
        XCTAssertEqual(try part("gapFront").colorHex, "#1C1C1E")
        XCTAssertLessThan(gap.max.z, panel.max.z, "the gap is a dark slot, not a raised bar")
        for name in ["gapTopBevel", "gapBottomBevel"] { _ = try part(name) }
        // The strip has the same bevelled profile as the main panel.
        XCTAssertEqual(bounds(try part("stripTopBevel")).min.y, bounds(try part("panelTopBevel")).min.y, accuracy: 1e-5)
        XCTAssertEqual(bounds(try part("stripBottomBevel")).max.y, bounds(try part("panelBottomBevel")).max.y, accuracy: 1e-5)
    }

    func testTheFrontIsBrushedMetalAndTheSidesAndTopArePaintedLightGrey() throws {
        for name in ["panelFront", "panelTopBevel", "panelBottomBevel", "stripFront", "stripTopBevel", "stripBottomBevel"] {
            let plate = try part(name)
            XCTAssertEqual(plate.colorHex, "#A8AAAD", name)
            XCTAssertGreaterThan(plate.metallic, 0.5, name)
            XCTAssertEqual(plate.roughness, 0.4, accuracy: 0.05, name)
        }
        for name in ["body", "frontBlock", "topBevelBlock", "bottomBevelBlock"] {
            let painted = try part(name)
            XCTAssertEqual(painted.colorHex, "#D7D8D8", name)
            XCTAssertEqual(painted.metallic, 0, name)
        }
        XCTAssertEqual(try part("backBlock").colorHex, "#C8C8C6")
    }

    func testAGreenLightNearTheTopOfTheStrip() throws {
        let light = try part("statusLight")
        XCTAssertEqual(light.colorHex, "#3BD16F")
        let box = bounds(light)
        XCTAssertEqual(max(box.max.x - box.min.x, box.max.y - box.min.y), 0.004, accuracy: 0.0015, "about 4 mm across")
        let strip = bounds(try part("stripFront"))
        XCTAssertTrue((strip.min.x...strip.max.x).contains(light.position.x), "on the strip")
        XCTAssertLessThan(light.position.y, strip.max.y, "just below the top bevel")
        XCTAssertGreaterThan(light.position.y, strip.max.y - 0.02)
        XCTAssertGreaterThanOrEqual(box.max.z, strip.max.z, "on the face, not inside it")
    }

    /// A black recessed pull handle on the top bevel of the main panel, a little right of centre, a round key lock at its left end.
    func testTheHandleAndLockSitOnTheTopBevel() throws {
        let handle = try part("handle")
        let bevel = try part("panelTopBevel")
        XCTAssertEqual(handle.colorHex, "#1C1C1E")
        guard case let .roundedPrism(size, cornerRadius, _, _, _) = handle.shape else { return XCTFail("a rounded rectangle") }
        XCTAssertEqual(size.x, 0.116, accuracy: 0.002)
        XCTAssertEqual(size.y, 0.03, accuracy: 0.002, "along the bevel")
        XCTAssertGreaterThan(cornerRadius, 0, "rounded")
        XCTAssertEqual(handle.position.x, 0.025, accuracy: 0.002)
        XCTAssertEqual(simd_dot(faceNormal(handle), faceNormal(bevel)), 1, accuracy: 1e-4, "lies on the bevel")
        let middleOfBevel = (bounds(bevel).min + bounds(bevel).max) / 2
        XCTAssertEqual(handle.position.y, middleOfBevel.y, accuracy: 0.004)
        XCTAssertEqual(handle.position.z, middleOfBevel.z, accuracy: 0.004)
        let lock = try part("lock")
        XCTAssertEqual(lock.colorHex, "#C9CBCC")
        XCTAssertLessThan(lock.position.x, handle.position.x - size.x / 2 + 0.012, "at its left end")
        XCTAssertGreaterThan(lock.position.x, handle.position.x - size.x / 2 - 0.012)
        XCTAssertEqual(simd_dot(rotation(of: lock).act(SIMD3(0, 1, 0)), faceNormal(bevel)), 1, accuracy: 1e-4, "its face lies on the bevel")
    }

    // MARK: The sampling head

    func testTheHeadIsAStemUnderAWiderCapAboutAsTall() throws {
        let stem = try part("samplingHead")
        let cap = try part("headCap")
        guard case let .cylinder(stemRadius, _) = stem.shape else { return XCTFail("the stem is a cylinder") }
        XCTAssertEqual(stemRadius * 2, 0.068, accuracy: 0.002)
        let capBox = bounds(cap)
        let capWidth = capBox.max.x - capBox.min.x
        let capHeight = capBox.max.y - capBox.min.y
        XCTAssertEqual(capWidth, 0.114, accuracy: 0.002)
        XCTAssertEqual(capBox.max.z - capBox.min.z, 0.114, accuracy: 0.002, "round")
        XCTAssertEqual(capHeight, 0.070, accuracy: 0.002)
        XCTAssertEqual(capBox.max.y, 0.368, accuracy: 0.0005, "the top of the unit")
        let visibleStem = capBox.min.y - 0.230
        XCTAssertEqual(visibleStem, 0.068, accuracy: 0.002, "68 mm of stem shows above the top")
        XCTAssertGreaterThan(capWidth, stemRadius * 2 * 1.5, "the cap is much wider than the stem")
        XCTAssertEqual(capHeight / visibleStem, 1, accuracy: 0.1, "about as tall as the stem")
        XCTAssertEqual(bounds(stem).min.y, 0.230, accuracy: 0.002, "the stem stands on the top")
        XCTAssertGreaterThanOrEqual(bounds(stem).max.y, capBox.min.y, "the stem goes up into the cap")
        // A slightly rounded top edge.
        guard case let .roundedPrism(_, _, edgeRadius, _, _) = cap.shape else { return XCTFail("a round cap with a rounded edge") }
        XCTAssertGreaterThan(edgeRadius, 0)
        XCTAssertEqual(simd_dot(faceNormal(cap), SIMD3(0, 1, 0)), 1, accuracy: 1e-4, "its rounded face is the top")
        for name in ["samplingHead", "headCap"] {
            let white = try part(name)
            XCTAssertEqual(white.colorHex, "#E3E2DE", name)
            XCTAssertEqual(white.roughness, 0.8, accuracy: 0.05, name)
        }
    }

    /// The cap is an upside-down cup: open underneath, so a dark gap shows round the stem inside its rim.
    func testTheCapIsOpenUnderneath() throws {
        let underside = try part("capUnderside")
        XCTAssertEqual(underside.colorHex, "#1C1C1E")
        let cap = bounds(try part("headCap"))
        let dark = bounds(underside)
        XCTAssertLessThanOrEqual(dark.min.y, cap.min.y, "seen from under the rim")
        XCTAssertGreaterThan(dark.max.y, cap.min.y - 0.002)
        XCTAssertLessThan(dark.max.x - dark.min.x, cap.max.x - cap.min.x, "inside the rim")
        guard case let .cylinder(stemRadius, _) = try part("samplingHead").shape else { return XCTFail("cylinder") }
        XCTAssertGreaterThan(dark.max.x - dark.min.x, stemRadius * 2, "round the stem")
    }

    func testAFlatRingWithSixScrewsHoldsTheStem() throws {
        let flange = try part("headFlange")
        guard case let .cylinder(radius, height) = flange.shape else { return XCTFail("a flat ring") }
        XCTAssertEqual(radius * 2, 0.10, accuracy: 0.004)
        XCTAssertGreaterThanOrEqual(height, 0.001)
        XCTAssertLessThanOrEqual(height, 0.002)
        XCTAssertEqual(bounds(flange).min.y, 0.230, accuracy: 0.0005)
        XCTAssertEqual(flange.colorHex, "#C9CBCC")
        XCTAssertGreaterThan(flange.metallic, 0.5)
        let screws = sense.parts.filter { $0.name.hasPrefix("flangeScrew") }
        XCTAssertEqual(screws.count, 6)
        for screw in screws {
            let out = simd_distance(SIMD2(screw.position.x, screw.position.z), SIMD2(flange.position.x, flange.position.z))
            XCTAssertGreaterThan(out, 0.034, "outside the stem")
            XCTAssertLessThan(out, radius, "on the ring")
        }
    }

    /// About the middle of the top front to back (a little forward of the body's middle), about 3 cm right of centre.
    func testTheHeadStandsNearTheMiddleOfTheTopARightOfCentre() throws {
        let stem = try part("samplingHead")
        XCTAssertEqual(stem.position.x, 0.03, accuracy: 0.005, "right of centre as you face the front")
        let bodyBack = bounds(try part("body")).min.z
        let front = bounds(try part("panelFront")).max.z
        let middle = (bodyBack + front) / 2
        XCTAssertGreaterThan(stem.position.z, middle, "slightly forward of the body's middle")
        XCTAssertLessThan(stem.position.z, middle + 0.02)
        for name in ["headCap", "headFlange", "capUnderside"] {
            let part = try part(name)
            XCTAssertEqual(part.position.x, stem.position.x, accuracy: 1e-5, name)
            XCTAssertEqual(part.position.z, stem.position.z, accuracy: 1e-5, name)
        }
    }

    // MARK: The intake

    /// The person aims at the cap from above (the iPad held higher than a unit on a table or the floor), so the aim lands
    /// on the middle of the cap's top: that is the intake point, and the drawing's cap lands on it.
    func testTheIntakeIsTheMiddleOfTheTopOfTheCap() throws {
        let cap = try part("headCap")
        XCTAssertTrue(cap.isIntake)
        XCTAssertEqual(sense.parts.filter(\.isIntake).map(\.name), ["headCap"])
        XCTAssertEqual(sense.intakePoint.x, cap.position.x, accuracy: 1e-5)
        XCTAssertEqual(sense.intakePoint.z, cap.position.z, accuracy: 1e-5)
        XCTAssertEqual(sense.intakePoint.y, bounds(cap).max.y, accuracy: 1e-5)
        XCTAssertEqual(sense.intakePoint.y, 0.368, accuracy: 1e-5)
    }

    func testTheAimHintNamesTheRoundWhiteCap() {
        XCTAssertEqual(sense.aimHint, "Aim at the round white cap on top. That's the air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "AerosolSense"), sense.aimHint)
        XCTAssertEqual(SamplerTypeQuestion.aimHint(for: .aerosolSense), sense.aimHint)
    }

    /// The ghost box and a wall placement read the mount; it agrees with the drawing on where the intake is.
    func testTheMountMatchesTheDrawing() throws {
        let body = SamplerMount.body(forSamplerType: "AerosolSense")
        let size = try XCTUnwrap(body.size)
        let box = SamplerCatalog.boundingBox(of: sense.parts)
        XCTAssertEqual(size, SamplerCatalog.aerosolSenseOverallSize)
        XCTAssertEqual(body.intakeAboveBaseMeters, sense.intakePoint.y, accuracy: 1e-5)
        XCTAssertEqual(body.intakeInFrontOfBackMeters, sense.intakePoint.z - box.min.z, accuracy: 0.001)
        XCTAssertEqual(SamplerDimensions.aerosolSense.intakeHeightAboveBaseMeters ?? .nan, Double(sense.intakePoint.y), accuracy: 1e-5)
    }

    func testNoLetteringOrLogo() {
        for part in sense.parts {
            let name = part.name.lowercased()
            XCTAssertFalse(name.contains("logo") || name.contains("text") || name.contains("letter") || name.contains("label"), part.name)
        }
    }
}
