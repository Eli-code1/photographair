import Foundation
import simd

/// Task 131 (B1 of the AR testing plan, section 5, "The five minute walk"): a dev copy's test walk, so the owner can walk
/// the same short route in each test room twice per build and each build can be compared fairly. With the switch on
/// (Settings > Diagnostics, Developer, dev copies only), the CO2 sensor's camera screen shows one small step line
/// through the walk, a Mark Corner button for two corners of the top, and two questions at the end. When the screen
/// closes, one recorder line holds the answers and the corners for the scorer. With the switch off nothing changes.
public enum TestWalkConstants {
    /// Review 1, I1: the hold starts when the guide's own stage says the person is close (`CO2GuidePhase`, from
    /// `CO2GuideConstants.closeEnterMeters` to the spot). It goes on until the person is clearly away again: farther
    /// than this from the edge of the spot's top, seen from above. So a spot deep inside a big top can't stick the walk,
    /// and readings round a metre never stop it.
    public static let awayMeters: Float = 1.2
    /// Review 1, M1, and review 2, I4: a mark more than this under the top met the floor behind the edge, not the
    /// corner. The top is the live one the green stands on, or the box's when none was read. Tops are 0.5 to 1.5 m up,
    /// so every floor hit is far more than this under one, while a box the live tops accept (up to 20 cm off,
    /// `MonitorSpotLiveTops.searchMeters`) still takes a real corner.
    public static let cornerBelowTheTopMeters: Float = 0.25
    /// How long the iPad is held still at the spot before the corners are asked for.
    public static let holdSeconds: TimeInterval = 5
    /// The iPad counts as held still while it stays within this of where the hold began.
    public static let stillMeters: Float = 0.15
    /// A pause in the looks longer than this starts the hold again.
    public static let longestGapSeconds: TimeInterval = 0.5
    /// Corners of the top marked on one visit.
    public static let cornerCount = 2
}

/// "The green was:" On the Top, Partly Off or Off.
public enum TestWalkGreenAnswer: String, CaseIterable, Sendable {
    case onTheTop, partlyOff, off

    public var title: String {
        switch self {
        case .onTheTop: return "On the Top"
        case .partlyOff: return "Partly Off"
        case .off: return "Off"
        }
    }
}

/// "The white sensor was:" Still or Jumpy.
public enum TestWalkSensorAnswer: String, CaseIterable, Sendable {
    case still, jumpy

    public var title: String {
        switch self {
        case .still: return "Still"
        case .jumpy: return "Jumpy"
        }
    }
}

/// Every text of the test walk (`AppMessage.annotateTestWalk` and `.settingsTestWalk`).
public enum TestWalkText {
    public static let storageKey = "diagnostics.testWalk"
    public static let isOnByDefault = false
    /// The recorder line's start, which Diagnostics and the scorer look for.
    public static let linePrefix = "test walk:"

    public static let lookAround = "Look at the walls on your left, ahead and on your right, then the floor"
    public static let followArrows = "Follow the arrows"
    /// Review 1, I3: the plan's step 4 holds still aimed at the green; step 5 aims at the near left corner, then the
    /// near right one, the same two on every visit.
    public static let holdStill = "Hold the iPad still over the green for 5 seconds"
    public static let tapCorners = "Aim at the near left corner of the top, then tap Mark Corner"
    public static let tapOneMoreCorner = "Now aim at the near right corner, then tap Mark Corner"
    public static let markCorner = "Mark Corner"
    public static let greenQuestion = "The green was:"
    public static let sensorQuestion = "The white sensor was:"

    /// Review 1, M6 and M7: the switch's section has a header, and a short line under it.
    public static let switchSection = "Test walk"
    public static let switchTitle = "Show the Steps"
    public static let switchFooter = "Shows the steps of a short walk on the CO2 sensor's camera screen, so builds can be compared fairly."
    public static let lastScoresSection = "Last scores"
    public static let visitScoreRow = "Visit score"
    public static let ventScoreRow = "Vent score"
    public static let testWalkRow = "Test walk"
    public static let noLineYet = "None yet"

    /// What the camera screen shows.
    public static var screenTexts: [String] {
        [lookAround, followArrows, holdStill, tapCorners, tapOneMoreCorner, markCorner, greenQuestion, sensorQuestion]
            + TestWalkGreenAnswer.allCases.map(\.title) + TestWalkSensorAnswer.allCases.map(\.title)
    }

    /// What Settings > Diagnostics shows.
    public static var settingsTexts: [String] {
        [switchSection, switchTitle, switchFooter, lastScoresSection, visitScoreRow, ventScoreRow, testWalkRow, noLineYet]
    }
}

/// One visit's walk: the step it is at, the corners marked and the answers given.
public struct TestWalk: Equatable, Sendable {
    public enum Step: String, CaseIterable, Sendable {
        case lookAround, followArrows, holdStill, tapCorners, questions
    }

    /// A marked corner, with the box of the top it was marked on (review 1, I2: the guide's target can change after).
    public struct Corner: Equatable, Sendable {
        public let point: SIMD3<Float>
        public let box: RoomObject?
    }

    /// What Mark Corner did.
    public enum CornerMark: String, Equatable, Sendable {
        case marked
        /// Not at this step, or both corners are marked.
        case notAskedFor
        /// Review 1, M1: well under the top of its box (the floor behind the edge).
        case belowTheTop
    }

    private struct Hold: Equatable, Sendable {
        var startedAt: TimeInterval
        var at: SIMD3<Float>
        var lastLookAt: TimeInterval
    }

    public private(set) var step: Step = .lookAround
    public private(set) var corners: [Corner] = []
    public private(set) var green: TestWalkGreenAnswer?
    public private(set) var sensor: TestWalkSensorAnswer?
    private var hold: Hold?

    public init() {}

    /// The step line, nil while the questions show.
    public var line: String? {
        switch step {
        case .lookAround: return TestWalkText.lookAround
        case .followArrows: return TestWalkText.followArrows
        case .holdStill: return TestWalkText.holdStill
        case .tapCorners: return corners.isEmpty ? TestWalkText.tapCorners : TestWalkText.tapOneMoreCorner
        case .questions: return nil
        }
    }

    /// Mark Corner shows from the spot on, until the two corners are marked.
    public var showsMarkCorner: Bool { step == .holdStill || step == .tapCorners }
    public var asksTheQuestions: Bool { step == .questions }
    /// The coordinator, review 1: a visit counts once placing opened. One closed before is still written, with
    /// `visit=none step=lookAround`.
    public var countsAsAVisit: Bool { step != .lookAround }

    /// Every look of the camera screen: whether placing is open (the room found and the iPad's place checked), whether
    /// the guide's own stage says the person is close (true in a room with no spot to lead to), how far the person is
    /// from the edge of the spot's top seen from above (nil when there's no box), and where the iPad is. The walk only
    /// goes forward, never back a step.
    public mutating func look(placingIsOpen: Bool, isClose: Bool, awayMeters: Float?, camera: SIMD3<Float>, now: TimeInterval) {
        if step == .lookAround, placingIsOpen { step = .followArrows }
        if step == .followArrows, placingIsOpen, isClose { step = .holdStill }
        guard step == .holdStill else { return }
        let clearlyAway = awayMeters.map { $0 > TestWalkConstants.awayMeters } ?? !isClose
        guard placingIsOpen, !clearlyAway else {
            hold = nil
            return
        }
        if var held = hold, now - held.lastLookAt <= TestWalkConstants.longestGapSeconds,
           simd_distance(held.at, camera) <= TestWalkConstants.stillMeters {
            held.lastLookAt = now
            hold = held
        } else {
            hold = Hold(startedAt: now, at: camera, lastLookAt: now)
        }
        if let hold, now - hold.startedAt >= TestWalkConstants.holdSeconds - 1e-6 {
            step = .tapCorners
            self.hold = nil
        }
    }

    /// Mark Corner: where the middle of the screen met something, in the scan's numbers, with the box of the spot's
    /// top at that moment (nil for a spot on the floor or none) and the height of the live top the green stands on
    /// (review 2, I4: nil when none was read, and then the box's top decides).
    @discardableResult
    public mutating func markCorner(_ point: SIMD3<Float>, box: RoomObject?, topY: Float? = nil) -> CornerMark {
        guard showsMarkCorner, corners.count < TestWalkConstants.cornerCount else { return .notAskedFor }
        if let top = topY ?? box.map(Self.topY(of:)), point.y < top - TestWalkConstants.cornerBelowTheTopMeters { return .belowTheTop }
        corners.append(Corner(point: point, box: box))
        hold = nil
        step = corners.count >= TestWalkConstants.cornerCount ? .questions : .tapCorners
        return .marked
    }

    /// An answer may change until the screen closes.
    public mutating func answer(_ answer: TestWalkGreenAnswer) { green = answer }
    public mutating func answer(_ answer: TestWalkSensorAnswer) { sensor = answer }

    /// The 4 top corners of a furniture box, in the scan's numbers.
    public static func topCorners(of box: RoomObject) -> [SIMD3<Float>] {
        let half = box.dimensions.simd / 2
        let matrix = box.transform.simdMatrix
        let local: [SIMD3<Float>] = [
            SIMD3(-half.x, half.y, -half.z), SIMD3(half.x, half.y, -half.z),
            SIMD3(half.x, half.y, half.z), SIMD3(-half.x, half.y, half.z),
        ]
        return local.map { point in
            let world = matrix * SIMD4<Float>(point, 1)
            return SIMD3(world.x, world.y, world.z)
        }
    }

    /// The height of the box's top.
    public static func topY(of box: RoomObject) -> Float {
        topCorners(of: box).map(\.y).max() ?? 0
    }

    /// How far a marked corner lies from the nearest top corner of the box, seen from above.
    public static func cornerToBox(_ corner: SIMD3<Float>, box: RoomObject) -> Float {
        topCorners(of: box).map { simd_distance(SIMD2($0.x, $0.z), SIMD2(corner.x, corner.z)) }.min() ?? .infinity
    }

    /// Review 1, I1: how far a point lies from the box's outline seen from above, 0 over the box.
    public static func distanceToTop(from point: SIMD3<Float>, box: RoomObject) -> Float {
        let inverse = box.transform.simdMatrix.inverse
        let local = inverse * SIMD4<Float>(point, 1)
        let half = box.dimensions.simd / 2
        let outside = SIMD2<Float>(max(abs(local.x) - half.x, 0), max(abs(local.z) - half.z, 0))
        return simd_length(outside)
    }

    /// The recorder line, every key in this order, "none" where nothing was given:
    /// `test walk: build=103 copy=dev room=1A2B3C4D visit=1 step=questions green=onTheTop sensor=still corner1=(x,y,z)
    /// corner2=(x,y,z) box1=D35C0001 box2=D35C0001 cornerToBox1=0.042m cornerToBox2=0.031m`. `build` and `copy` are the
    /// visit score line's (the coordinator, task 127's review: the same build number, then a dev copy or the archive,
    /// `CO2GuideVisitMeasures.Copy`). `visit` is nil for a visit that never opened placing. `step` is the last step
    /// reached. The corners are in the scan's numbers (as room-geometry.json), in metres to the millimetre; each is
    /// measured against the box it was marked on, named by the first 8 of its id; the room is the first 8 of its id, as
    /// other lines give it.
    public func recordLine(build: Int?, copy: CO2GuideVisitMeasures.Copy?, roomID: UUID, visit: Int?) -> String {
        func number(_ value: Float) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value) }
        func corner(_ index: Int) -> Corner? { corners.indices.contains(index) ? corners[index] : nil }
        let slots = 0..<TestWalkConstants.cornerCount
        var fields = [
            "build=\(build.map(String.init) ?? "none")",
            "copy=\(copy?.rawValue ?? "none")",
            "room=\(roomID.uuidString.prefix(8))",
            "visit=\(visit.map(String.init) ?? "none")",
            "step=\(step.rawValue)",
            "green=\(green?.rawValue ?? "none")",
            "sensor=\(sensor?.rawValue ?? "none")",
        ]
        fields += slots.map { index in
            "corner\(index + 1)=" + (corner(index).map { "(\(number($0.point.x)),\(number($0.point.y)),\(number($0.point.z)))" } ?? "none")
        }
        fields += slots.map { index in
            "box\(index + 1)=" + (corner(index)?.box.map { String($0.id.uuidString.prefix(8)) } ?? "none")
        }
        fields += slots.map { index in
            let distance = corner(index).flatMap { corner in corner.box.map { Self.cornerToBox(corner.point, box: $0) } }
            return "cornerToBox\(index + 1)=" + (distance.map { number($0) + "m" } ?? "none")
        }
        return TestWalkText.linePrefix + " " + fields.joined(separator: " ")
    }

    /// The coordinator, review 1: the visit score line ends in `testWalk=on` when the walk was on, so walk visits are
    /// told apart from ordinary ones (the card covers part of the screen, which changes what the guide counts as in
    /// view).
    public static func visitLine(_ line: String, walkIsOn: Bool) -> String {
        walkIsOn ? line + " testWalk=on" : line
    }
}

/// Which visit of a build to a room this is (the walk is done twice per build and room). Saved on the iPad. Review 2,
/// m1: keyed by the copy too (`CO2GuideVisitMeasures.Copy`, by the build's configuration), so a dev copy and the
/// archive of one build count apart.
public struct TestWalkVisits: Codable, Equatable, Sendable {
    private var counts: [String: Int] = [:]

    public init() {}

    /// Counts this visit and says its number, 1 for the first of this build in this room.
    public mutating func next(build: Int?, copy: CO2GuideVisitMeasures.Copy?, roomID: UUID) -> Int {
        let key = "\(build.map(String.init) ?? "none") \(copy?.rawValue ?? "none") \(roomID.uuidString)"
        let visit = (counts[key] ?? 0) + 1
        counts[key] = visit
        return visit
    }
}
