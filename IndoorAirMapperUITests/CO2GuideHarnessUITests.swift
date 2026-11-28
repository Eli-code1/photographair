import XCTest

/// Task 104, the CO2 sensor guide's first version (co2-placement-ar-design.md, "How to test it"): the simulator has
/// no camera, so the guide's screen pieces run in their harness (`-co2GuideHarness`) with made-up phases: the edge
/// arrow at eight angles and straight behind, the two hint lines, Another Spot only with two spots, the marker
/// without a line on the green, Larger Text, Reduce Motion and the VoiceOver labels. Every moment gets a screenshot,
/// attached and written to CO2GUIDE_SCREENSHOT_DIR when it is set (TEST_RUNNER_ in front of it on the xcodebuild side).
@MainActor
final class CO2GuideHarnessUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        // Task 131: the Test Walk switch is saved on the simulator, so every test says whether it is on.
        let walk = arguments.contains("-diagnostics.testWalk") ? [] : ["-diagnostics.testWalk", "NO"]
        app.launchArguments = ["-co2GuideHarness"] + arguments + walk
        app.launch()
        XCTAssertTrue(element("co2GuideHarness.readout", in: app).waitUntilExists(timeout: 15), "the harness opens")
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func readout(_ app: XCUIApplication) -> String {
        element("co2GuideHarness.readout", in: app).label
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["CO2GUIDE_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// Moments B and C: far away, one line, the plain cross (nothing under the camera is judged), no Another Spot
    /// with one spot.
    func testFarAwayTheGuideSaysGoToTheGreenSpotAndJudgesNothing() {
        let app = launch(["-co2GuidePhase", "far"])
        XCTAssertEqual(element("annotate.hint", in: app).label, "Go to the green spot")
        XCTAssertFalse(element("annotate.sensorAim", in: app).exists, "the plain cross, no verdict")
        XCTAssertFalse(element("annotate.anotherSpot", in: app).exists, "one spot: no Another Spot")
        XCTAssertEqual(element("annotate.place", in: app).label, "Place Here")
        XCTAssertFalse(app.staticTexts["Aim at the CO2 sensor"].exists, "the old line is gone")
        save("co2guide-B-far")
    }

    /// The edge arrow at eight angles round the screen and for a spot straight behind, each with its VoiceOver side.
    func testTheEdgeArrowAtEightAnglesAndBehindReadsItsSide() {
        let app = launch(["-co2GuidePhase", "far", "-co2GuideArrows"])
        let window = app.windows.firstMatch.frame
        var labels: [String] = []
        for index in 0..<9 {
            let arrow = element("annotate.co2Guide.arrow.\(index)", in: app)
            XCTAssertTrue(arrow.waitUntilExists(timeout: 5), "arrow \(index)")
            XCTAssertTrue(window.contains(arrow.frame), "arrow \(index) inside the screen: \(arrow.frame)")
            XCTAssertFalse(arrow.isHittable && arrow.elementType == .button, "status, not a button")
            labels.append(arrow.label)
        }
        // Right, down right, down, down left, left, up left, up, up right; then straight behind.
        XCTAssertEqual(labels[0], "Green spot to your right")
        XCTAssertEqual(labels[4], "Green spot to your left")
        XCTAssertEqual(labels[2], "Green spot ahead", "below the screen, in front")
        XCTAssertEqual(labels[6], "Green spot ahead", "above the screen, in front")
        XCTAssertEqual(labels[8], "Green spot behind you")
        // Straight behind sits at the bottom middle.
        let behind = element("annotate.co2Guide.arrow.8", in: app).frame
        XCTAssertEqual(behind.midX, window.midX, accuracy: 2)
        XCTAssertGreaterThan(behind.midY, window.midY)
        save("co2guide-B-arrows")
    }

    /// Moment D: up close the line changes once, the marker is still the plain cross until the aim rests on a surface.
    func testUpCloseTheGuideSaysSetTheSensorOnTheGreen() {
        let app = launch(["-co2GuidePhase", "close"])
        XCTAssertEqual(element("annotate.hint", in: app).label, "Set the sensor on the green")
        XCTAssertFalse(element("annotate.sensorAim", in: app).exists)
        save("co2guide-D-close")
    }

    /// Moment E: on the green the marker has a check mark and no line; VoiceOver hears "Good spot".
    func testOnTheGreenTheMarkerHasACheckAndNoLine() {
        let app = launch(["-co2GuidePhase", "onGreen"])
        let marker = element("annotate.sensorAim", in: app)
        XCTAssertTrue(marker.waitUntilExists(timeout: 5))
        XCTAssertEqual(marker.label, "Good spot")
        XCTAssertTrue(readout(app).contains("line=hidden"), readout(app))
        XCTAssertFalse(app.staticTexts["Good spot, place it here"].exists)
        save("co2guide-E-on-green")
    }

    /// Moment F: off the green, up close and rested, the amber marker says what to move from.
    func testOffTheGreenTheMarkerSaysWhatToMoveFrom() {
        let app = launch(["-co2GuidePhase", "offGreen"])
        let marker = element("annotate.sensorAim", in: app)
        XCTAssertTrue(marker.waitUntilExists(timeout: 5))
        XCTAssertEqual(marker.label, "Farther from the door")
        XCTAssertTrue(readout(app).contains("line=shown"), readout(app))
        XCTAssertEqual(element("annotate.hint", in: app).label, "Set the sensor on the green")
        save("co2guide-F-off-green")
    }

    /// Moment H: the marked spot of a room with no green says so; one on the floor asks for something table high.
    func testTheMarkedSpotSaysItIsTheBestAndAFloorSpotAsksForSomethingTableHigh() {
        let best = launch(["-co2GuidePhase", "bestInRoom"])
        XCTAssertEqual(element("annotate.sensorAim", in: best).label, "Best spot in this room")
        XCTAssertTrue(readout(best).contains("line=shown"), readout(best))
        save("co2guide-H-best-in-room")
        best.terminate()
        let floor = launch(["-co2GuidePhase", "floor"])
        XCTAssertEqual(element("annotate.hint", in: floor).label, "Set it on a table or shelf near here")
        save("co2guide-H-floor")
    }

    /// Moment I: Another Spot shows only with two spots or more, and moves the guide on.
    func testAnotherSpotShowsOnlyWithTwoSpotsAndMovesTheGuide() {
        let app = launch(["-co2GuidePhase", "far", "-co2GuideSpots", "2"])
        let another = element("annotate.anotherSpot", in: app)
        XCTAssertTrue(another.waitUntilExists(timeout: 5))
        XCTAssertEqual(another.label, "Another Spot")
        XCTAssertTrue(readout(app).contains("target=0"), readout(app))
        save("co2guide-I-another-spot")
        another.tap()
        XCTAssertTrue(QuickWait.until(timeout: 3) { self.readout(app).contains("target=1") }, readout(app))
        another.tap()
        XCTAssertTrue(QuickWait.until(timeout: 3) { self.readout(app).contains("target=0") }, "round to the best again")
    }

    /// Moment G: Place Here, then the check mark; Another Spot goes.
    func testPlaceHereShowsTheCheckMark() {
        let app = launch(["-co2GuidePhase", "onGreen", "-co2GuideSpots", "2"])
        element("annotate.place", in: app).tap()
        XCTAssertTrue(QuickWait.until(timeout: 3) { self.readout(app).contains("phase=placed") }, readout(app))
        XCTAssertEqual(element("annotate.sensorAim", in: app).label, "Good spot")
        XCTAssertFalse(element("annotate.anotherSpot", in: app).exists)
        save("co2guide-G-placed")
    }

    /// Larger Text: the hint and the buttons still fit on the screen; Reduce Motion: the same screen, no grow.
    func testLargerTextAndReduceMotionKeepEverythingOnTheScreen() {
        let app = launch(["-co2GuidePhase", "offGreen", "-co2GuideSpots", "2", "-co2GuideLargeText", "-co2GuideReduceMotion"])
        let window = app.windows.firstMatch.frame
        for identifier in ["annotate.hint", "annotate.place", "annotate.anotherSpot", "annotate.sensorAim"] {
            let item = element(identifier, in: app)
            XCTAssertTrue(item.waitUntilExists(timeout: 5), identifier)
            XCTAssertTrue(window.contains(item.frame), "\(identifier) inside the screen: \(item.frame)")
        }
        save("co2guide-larger-text")
    }

    // MARK: - Task 116: the big arrow, the route and the sensor in a made-up room

    /// The owner, build 99: "if you're not looking for the arrows or the spot, it is a little confusing". Facing the
    /// route, no big arrow; turned away from it, the big arrow and "The arrows are this way"; close to the desk and
    /// turned away from it, "The spot is this way".
    func testTheBigArrowShowsOnlyWhenNeitherTheArrowsNorTheSpotAreInView() {
        var app = launch(["-co2GuidePhase", "far", "-co2GuideScene", "facing"])
        XCTAssertTrue(readout(app).contains("cue=none"), readout(app))
        XCTAssertFalse(element("annotate.co2Guide.turnCue", in: app).exists, "the arrows are in view")
        _ = QuickWait.until(timeout: 1.5) { false }
        save("co2guide-116-facing-the-arrows")
        app.terminate()

        app = launch(["-co2GuidePhase", "far", "-co2GuideScene", "awayFromArrows"])
        XCTAssertTrue(readout(app).contains("cue=toTheArrows"), readout(app))
        let cue = element("annotate.co2Guide.turnCue", in: app)
        XCTAssertTrue(cue.waitUntilExists(timeout: 5))
        // Review S6: one label, naming the arrows and where they are.
        XCTAssertEqual(cue.label, "Arrows behind you")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(cue.frame), "on the screen: \(cue.frame)")
        XCTAssertGreaterThanOrEqual(cue.frame.width, 88, "clearly bigger than the edge arrow")
        // Review S1: behind, it turns the person to a side, never the down arrow at the bottom middle.
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(cue.frame.midX < window.width / 4 || cue.frame.midX > window.width * 3 / 4, "at a side: \(cue.frame)")
        XCTAssertFalse(element("annotate.co2Guide.arrow", in: app).exists, "the small arrow gives way")
        _ = QuickWait.until(timeout: 1.5) { false }
        save("co2guide-116-turned-away-from-the-arrows")
        app.terminate()

        app = launch(["-co2GuidePhase", "close", "-co2GuideScene", "awayFromSpot"])
        XCTAssertTrue(readout(app).contains("cue=toTheSpot"), readout(app))
        XCTAssertTrue(element("annotate.co2Guide.turnCue", in: app).label.hasPrefix("Green spot "))
        _ = QuickWait.until(timeout: 1.5) { false }
        save("co2guide-116-turned-away-from-the-spot")
        app.terminate()

        // Review m3: at the largest text the line wraps inside the screen, on the disc's side toward the middle.
        app = launch(["-co2GuidePhase", "close", "-co2GuideScene", "awayFromSpot", "-co2GuideLargeText"])
        XCTAssertTrue(element("annotate.co2Guide.turnCue", in: app).waitUntilExists(timeout: 5))
        _ = QuickWait.until(timeout: 1.5) { false }
        save("co2guide-116-turn-arrow-larger-text")
    }

    /// The owner: "there's like a green circle in the thing ... under the circle, it's like transparent". Task 119 (the
    /// owner, build 100: "more like the white box from before"): a white box with a light grey screen standing on the
    /// green, a soft green glow at its base on the green and a grey one off it, solid with Reduce Transparency, solid
    /// white once placed; no ring round it; the aim marker a small dot so it doesn't hide the sensor's screen.
    func testTheSensorAtTheSpotReadsAsTheRealOne() {
        for (view, phase) in [("sensorGreen", "onGreen"), ("sensorGrey", "offGreen"), ("sensorClearer", "onGreen"), ("placed", "placed")] {
            let app = launch(["-co2GuidePhase", phase, "-co2GuideScene", view])
            XCTAssertTrue(element("co2GuideHarness.scene", in: app).waitUntilExists(timeout: 5), view)
            XCTAssertTrue(readout(app).contains("cue=none"), readout(app))
            // Let the scene draw before the picture.
            _ = QuickWait.until(timeout: 1.5) { false }
            save("co2guide-119-\(view)")
            app.terminate()
        }
    }

    // MARK: - Task 119: the arrows to the table

    /// The owner, build 100: "why do the arrows seem to get cut off and stopped??". Walking to the desk (far, 1 m and
    /// 0.5 m from its edge, at the route's end): the whole chevrons run on to the desk's edge at full strength until
    /// the person is there. Task 122: no mark on the floor where to stand.
    func testWalkingToTheTableTheArrowsReachTheTable() {
        for view in ["walkFar", "walk1m", "walkHalf", "walkAtTable"] {
            let app = launch(["-co2GuidePhase", view == "walkFar" ? "far" : "close", "-co2GuideScene", view])
            XCTAssertTrue(element("co2GuideHarness.scene", in: app).waitUntilExists(timeout: 5), view)
            let line = readout(app)
            if view != "walkAtTable" {
                XCTAssertTrue(line.contains("stripHidden=none"), "\(view): \(line)")
                XCTAssertTrue(line.contains("stripOpacity=0.90"), "full strength up close too: \(line)")
                XCTAssertTrue(line.contains("stripEndToDesk=0.1"), "the arrows reach the desk's edge: \(line)")
            } else {
                XCTAssertTrue(line.contains("stripHidden=reachedTheEnd"), "at the table the sensor takes over: \(line)")
            }
            _ = QuickWait.until(timeout: 1.5) { false }
            save("co2guide-119-\(view)")
            app.terminate()
        }
    }

    /// The owner: "as if the arrows are animated within a box ... cut off as they move and hit the edge". Three moments
    /// of the chevrons' motion a third of a period apart: every chevron whole, faint as it nears the strip's ends.
    func testTheMovingChevronsAreNeverCutOff() {
        for (index, seconds) in ["0.0", "0.33", "0.66"].enumerated() {
            let app = launch(["-co2GuidePhase", "close", "-co2GuideScene", "walk1m", "-co2GuideSeconds", seconds])
            XCTAssertTrue(element("co2GuideHarness.scene", in: app).waitUntilExists(timeout: 5))
            _ = QuickWait.until(timeout: 1.5) { false }
            save("co2guide-119-moving-\(index + 1)")
            app.terminate()
        }
    }

    // MARK: - Task 131: the test walk of a dev copy

    /// With the Test Walk switch off the camera screen is as it was: no step line, no Mark Corner, no questions.
    func testWithTheTestWalkSwitchOffThereIsNoWalk() {
        let app = launch(["-co2GuidePhase", "onGreen", "-diagnostics.testWalk", "NO"])
        XCTAssertFalse(element("annotate.testWalk", in: app).waitUntilExists(timeout: 2), "no walk card")
        XCTAssertFalse(element("annotate.testWalk.markCorner", in: app).exists)
        XCTAssertFalse(readout(app).contains("walk="), readout(app))
        XCTAssertEqual(element("annotate.place", in: app).label, "Place Here", "the panel as before")
    }

    /// The step line through the walk: look around while the room is found, follow the arrows, hold still at the spot
    /// (Mark Corner shows from there on).
    func testTheTestWalkSaysOneStepAtATime() {
        let steps: [([String], String, Bool, String)] = [
            (["-co2GuidePhase", "far", "-co2GuideTestWalkFinding"], "Look at the walls on your left, ahead and on your right, then the floor", false, "co2guide-131-look-around"),
            (["-co2GuidePhase", "far"], "Follow the arrows", false, "co2guide-131-follow"),
            (["-co2GuidePhase", "close"], "Hold the iPad still over the green for 5 seconds", true, "co2guide-131-hold-still"),
        ]
        for (arguments, line, marks, name) in steps {
            let app = launch(arguments + ["-diagnostics.testWalk", "YES"])
            let shown = element("annotate.testWalk.line", in: app)
            XCTAssertTrue(shown.waitUntilExists(timeout: 5), name)
            XCTAssertEqual(shown.label, line)
            XCTAssertEqual(element("annotate.testWalk.markCorner", in: app).exists, marks, name)
            XCTAssertFalse(element("annotate.testWalk.greenQuestion", in: app).exists, "no questions yet")
            let card = element("annotate.testWalk", in: app).frame
            XCTAssertTrue(app.windows.firstMatch.frame.contains(card), "the card is on the screen: \(card)")
            XCTAssertLessThanOrEqual(card.maxY, element("annotate.place", in: app).frame.minY, "above the panel")
            XCTAssertLessThan(card.height, 160, "a small card: \(card)")
            save(name)
            app.terminate()
        }
    }

    /// After the 5 still seconds: Mark Corner twice, then the two questions with their buttons in Title Case; the answers
    /// and both corners go into the one recorder line (here in the readout), and an answer can be changed.
    func testTheTestWalkMarksTwoCornersThenAsksTheTwoQuestions() {
        let app = launch(["-co2GuidePhase", "onGreen", "-diagnostics.testWalk", "YES"])
        let line = element("annotate.testWalk.line", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "Aim at the near left corner of the top, then tap Mark Corner")
        let mark = element("annotate.testWalk.markCorner", in: app)
        XCTAssertEqual(mark.label, "Mark Corner")
        // Review 1 round: the card stays small with the longer corner line (it once stretched down the screen).
        XCTAssertLessThan(element("annotate.testWalk", in: app).frame.height, 160, "a small card")
        save("co2guide-131-corners")
        mark.tap()
        XCTAssertTrue(QuickWait.until(timeout: 3) { line.label == "Now aim at the near right corner, then tap Mark Corner" }, line.label)
        mark.tap()
        let green = element("annotate.testWalk.greenQuestion", in: app)
        XCTAssertTrue(green.waitUntilExists(timeout: 3), "the questions")
        XCTAssertEqual(green.label, "The green was:")
        XCTAssertEqual(element("annotate.testWalk.sensorQuestion", in: app).label, "The white sensor was:")
        XCTAssertFalse(element("annotate.testWalk.markCorner", in: app).exists, "two corners are enough")
        XCTAssertFalse(element("annotate.testWalk.line", in: app).exists, "the questions take the line's place")
        for (id, title) in [("green.onTheTop", "On the Top"), ("green.partlyOff", "Partly Off"), ("green.off", "Off"),
                            ("sensor.still", "Still"), ("sensor.jumpy", "Jumpy")] {
            let button = element("annotate.testWalk.\(id)", in: app)
            XCTAssertTrue(button.exists, id)
            XCTAssertEqual(button.label, title)
            XCTAssertTrue(button.isHittable, id)
        }
        XCTAssertTrue(readout(app).contains("green=none sensor=none"), readout(app))
        XCTAssertLessThan(element("annotate.testWalk", in: app).frame.height, 200, "the questions stay small")
        save("co2guide-131-questions")
        element("annotate.testWalk.green.partlyOff", in: app).tap()
        element("annotate.testWalk.sensor.jumpy", in: app).tap()
        element("annotate.testWalk.green.onTheTop", in: app).tap()
        XCTAssertTrue(QuickWait.until(timeout: 3) { self.readout(app).contains("green=onTheTop sensor=jumpy") }, readout(app))
        XCTAssertTrue(element("annotate.testWalk.green.onTheTop", in: app).isSelected, "the chosen answer shows as chosen")
        let walk = readout(app)
        XCTAssertTrue(walk.contains("walk=questions test walk: build="), walk)
        XCTAssertTrue(walk.contains(" copy=dev room=1A2B3C4D visit=1 step=questions green=onTheTop sensor=jumpy corner1=(-0.470,0.750,-1.710) "
                                    + "corner2=(0.500,0.750,-1.750) box1=7AB1E131 box2=7AB1E131 cornerToBox1=0.050m cornerToBox2=0.000m"), walk)
        save("co2guide-131-answered")
    }
}
