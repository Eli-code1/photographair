import XCTest
@testable import IndoorAirMapperCore

/// Task 40: two facts of a candidate from its thumbnail, how many colors it has and whether it
/// has a frame. A vent is one color with darker slots; a framed picture has many colors inside a
/// border. Pictures made here as pixel arrays: 120 by 90 pixels, a beige wall, the rectangle in
/// the middle half (x 30 to 90, y 22 to 68).
final class HVACThumbnailFactsTests: XCTestCase {
    private typealias RGB = (r: UInt8, g: UInt8, b: UInt8)
    private let width = 120
    private let height = 90
    private let wall: RGB = (222, 212, 192)
    private let corners = [
        HVACThumbnailPoint(x: 0.25, y: 0.25), HVACThumbnailPoint(x: 0.75, y: 0.25),
        HVACThumbnailPoint(x: 0.75, y: 0.75), HVACThumbnailPoint(x: 0.25, y: 0.75),
    ]

    /// `inside(x, y)` gives the color of a pixel of the rectangle, x and y from 0 to 1 across it.
    private func picture(frame: RGB? = nil, frameShare: Double = 0.1, inside: (Double, Double) -> RGB) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let u = (Double(x) + 0.5) / Double(width), v = (Double(y) + 0.5) / Double(height)
                var color = wall
                if u >= 0.25, u < 0.75, v >= 0.25, v < 0.75 {
                    let a = (u - 0.25) / 0.5, b = (v - 0.25) / 0.5
                    if let frame, a < frameShare || a > 1 - frameShare || b < frameShare || b > 1 - frameShare {
                        color = frame
                    } else {
                        color = inside(a, b)
                    }
                }
                let index = (y * width + x) * 4
                pixels[index] = color.r
                pixels[index + 1] = color.g
                pixels[index + 2] = color.b
            }
        }
        return pixels
    }

    private func facts(_ pixels: [UInt8]) throws -> HVACThumbnailFacts {
        try XCTUnwrap(HVACThumbnailFacts.compute(rgba: pixels, width: width, height: height, corners: corners))
    }

    private let checker: (Double, Double) -> (r: UInt8, g: UInt8, b: UInt8) = { a, b in
        let colors: [(r: UInt8, g: UInt8, b: UInt8)] = [(220, 40, 40), (40, 170, 60), (40, 70, 210), (230, 200, 40)]
        return colors[(Int(a * 6) + Int(b * 6) * 2) % colors.count]
    }

    func testPlainWhiteAndGreyStripesAreOneColorWithoutAFrame() throws {
        let stripes = try facts(picture { a, _ in Int(a * 12).isMultiple(of: 2) ? (245, 245, 245) : (120, 120, 120) })
        XCTAssertLessThan(stripes.colorfulness, 0.1)
        XCTAssertFalse(stripes.hasFrame)
    }

    /// The owner's wooden floor register: brown wood with dark brown slots.
    func testAWoodenGrilleIsOneColor() throws {
        let wood = try facts(picture { a, _ in Int(a * 10).isMultiple(of: 2) ? (176, 120, 66) : (78, 48, 24) })
        XCTAssertLessThan(wood.colorfulness, HVACDetectionConstants.colorfulnessForNoPoints)
    }

    /// The owner's wall return: a fine grey mesh.
    func testAPlainGreyMeshIsOneColorWithoutAFrame() throws {
        let mesh = try facts(picture { a, b in (Int(a * 30) + Int(b * 30)).isMultiple(of: 2) ? (170, 170, 168) : (140, 140, 138) })
        XCTAssertLessThan(mesh.colorfulness, 0.1)
        XCTAssertFalse(mesh.hasFrame)
    }

    func testAColorfulCheckerHasManyColorsAndNoFrame() throws {
        let colorful = try facts(picture(inside: checker))
        XCTAssertGreaterThan(colorful.colorfulness, HVACDetectionConstants.colorfulnessForAllPoints)
        XCTAssertFalse(colorful.hasFrame, "a border of many colors is not a frame")
    }

    func testAFramedColorfulCheckerHasManyColorsAndAFrame() throws {
        let framed = try facts(picture(frame: (30, 30, 30), inside: checker))
        XCTAssertGreaterThan(framed.colorfulness, HVACDetectionConstants.colorfulnessForAllPoints)
        XCTAssertTrue(framed.hasFrame)
    }

    /// Vision can find the inside edge of a frame, not the outside one: the frame lies just outside
    /// the rectangle then.
    func testAFrameJustOutsideTheRectangleIsFound() throws {
        var pixels = picture(inside: checker)
        for y in 0..<height {
            for x in 0..<width {
                let u = (Double(x) + 0.5) / Double(width), v = (Double(y) + 0.5) / Double(height)
                let inBand = u >= 0.20 && u < 0.80 && v >= 0.18 && v < 0.82
                let inside = u >= 0.25 && u < 0.75 && v >= 0.25 && v < 0.75
                if inBand && !inside {
                    let index = (y * width + x) * 4
                    pixels[index] = 25; pixels[index + 1] = 25; pixels[index + 2] = 25
                }
            }
        }
        XCTAssertTrue(try facts(pixels).hasFrame)
    }

    func testTooFewPixelsOrBadCornersGiveNothing() {
        XCTAssertNil(HVACThumbnailFacts.compute(rgba: [], width: 0, height: 0, corners: corners))
        XCTAssertNil(HVACThumbnailFacts.compute(rgba: [UInt8](repeating: 0, count: 16), width: 2, height: 2, corners: corners))
        XCTAssertNil(HVACThumbnailFacts.compute(rgba: picture(inside: checker), width: width, height: height, corners: Array(corners.prefix(3))))
    }

    // MARK: - The score

    private func onWall(colorfulness: Double?, hasFrame: Bool?, grille: Double = 0.6) -> HVACCandidate {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.2, z: -1.49), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.4, heightMeters: 0.3, observationCount: 10, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable
        )
        candidate.colorfulness = colorfulness
        candidate.hasFrame = hasFrame
        return candidate
    }

    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.5)

    func testManyColorsTakePointsAwayByDegreeUpToTwenty() {
        let scorer = HVACCandidateScorer()
        XCTAssertNil(scorer.score(onWall(colorfulness: nil, hasFrame: nil), context: room).components["manyColors"])
        XCTAssertNil(scorer.score(onWall(colorfulness: 0.1, hasFrame: false), context: room).components["manyColors"])
        XCTAssertEqual(scorer.score(onWall(colorfulness: 0.4, hasFrame: false), context: room).components["manyColors"], -10)
        XCTAssertEqual(scorer.score(onWall(colorfulness: 0.9, hasFrame: false), context: room).components["manyColors"], -20)
    }

    func testAFrameAroundAColorfulInsideTakesTenMore() {
        let scorer = HVACCandidateScorer()
        XCTAssertEqual(scorer.score(onWall(colorfulness: 0.9, hasFrame: true), context: room).components["framedPicture"], -10)
        // A frame around one color is a grille's own frame.
        XCTAssertNil(scorer.score(onWall(colorfulness: 0.05, hasFrame: true), context: room).components["framedPicture"])
    }

    func testAWhiteOrWoodenGrilleLosesNoPoints() {
        let scorer = HVACCandidateScorer()
        let plain = scorer.score(onWall(colorfulness: nil, hasFrame: nil), context: room)
        let grille = scorer.score(onWall(colorfulness: 0.05, hasFrame: true), context: room)
        XCTAssertEqual(plain.total, grille.total)
    }

    func testTheFactsAreKeptInTheAnswers() {
        let facts = HVACAnswerEntryBuilder.facts(of: onWall(colorfulness: 0.7, hasFrame: true), surface: .upperWall, context: room)
        XCTAssertEqual(facts.colorfulness, 0.7)
        XCTAssertEqual(facts.hasFrame, true)
    }

    func testTheFactsOfAThumbnailGoToItsCandidate() {
        let candidate = onWall(colorfulness: nil, hasFrame: nil)
        var info = HVACCandidateThumbnailInfo(candidateID: candidate.id, corners: corners, orientation: .up, pixelWidth: 120, pixelHeight: 90, visionConfidence: 0.9)
        info.colorfulness = 0.66
        info.hasFrame = true
        let other = HVACCandidateThumbnailInfo(candidateID: UUID(), corners: corners, orientation: .up, pixelWidth: 120, pixelHeight: 90, visionConfidence: 0.9)
        let withFacts = HVACCandidate.addingThumbnailFacts(to: [candidate], from: [other, info])
        XCTAssertEqual(withFacts.first?.colorfulness, 0.66)
        XCTAssertEqual(withFacts.first?.hasFrame, true)
    }
}
