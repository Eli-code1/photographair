import XCTest
@testable import IndoorAirMapperCore

/// The consent screen and the privacy policy: what they must say, and how the policy is read.
final class ConsentTextTests: XCTestCase {
    /// No em dash on a screen; none of the words the screens never use (CLAUDE.md).
    private func assertCalm(_ text: String, line: UInt = #line) {
        XCTAssertFalse(text.contains("\u{2014}"), "an em dash", line: line)
        for word in ["tracking", "frame", "coordinate", "relocalize", "features"] {
            XCTAssertFalse(text.lowercased().contains(word), "the word \(word)", line: line)
        }
    }

    func testTheScreenSaysWhatGoesWhereHowPicturesAreCheckedAndHowToStop() {
        let words = ConsentText.rows.map { $0.title + " " + $0.text }.joined(separator: " ")
        XCTAssertTrue(words.contains("research database, which LabKey stores for the lab"), "where it goes")
        for what in ["room", "CO2", "logs", "type", "model", "name"] { XCTAssertTrue(words.contains(what), what) }
        XCTAssertTrue(words.contains("Settings"), "how to stop")
        XCTAssertTrue(words.contains("only after you approve it"), "a person checks the pictures")
        // The owner, 2026-11-18: the line about rooms already on this iPad came out of the screen; Settings, Sync still
        // says the other rooms start going when the switch is turned on.
        XCTAssertTrue(words.contains("charges"), "it also sends with the app closed")
    }

    func testTheScreenPromisesNothingTheCheckCannotKeep() {
        let words = ConsentText.rows.map(\.text).joined(separator: " ").lowercased()
        // The owner, 2026-11-18: it says turning it off doesn't delete, and points to the policy for asking.
        XCTAssertEqual(words.components(separatedBy: "delete").count - 1, 1, "the app can't delete anything at the lab")
        XCTAssertTrue(words.contains("doesn't delete what the lab already has"))
        XCTAssertFalse(words.contains("anonymous"))
        XCTAssertTrue(words.contains("can miss"), "the iPad's own look isn't enough")
    }

    func testEveryTextIsCalmAndIsAMessage() {
        ConsentText.allTexts.forEach { assertCalm($0) }
        XCTAssertEqual(AppMessage.consentScreen.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.settingsConsent.kind, .information)
        XCTAssertEqual(AppMessage.consentScreen.place, .firstScreen)
        XCTAssertEqual(AppMessage.settingsConsent.place, .settings)
    }

    func testTheTitleAndTheWhatIsSentRow() {
        XCTAssertEqual(ConsentText.title, "PhotographAir Privacy Information")
        let sent = ConsentText.rows.first { $0.title == "What's sent" }?.text ?? ""
        XCTAssertTrue(sent.contains("this iPad's model and ID"), sent)
    }

    func testNoTextAsksPleaseOrExclaims() throws {
        for text in ConsentText.allTexts + ConsentText.settingsTexts + [try policy(), SyncText.footer, SettingsText.privacyFooter, PicturesForResearch.noteLine] {
            XCTAssertFalse(text.lowercased().contains("please"), text)
            XCTAssertFalse(text.contains("!"), text)
        }
    }

    func testThePolicyDoesNotClaimTheKeyIsWriteOnly() throws {
        let text = try policy().lowercased()
        for claim in ["write only", "write-only", "submitter", "can only add", "the app can't"] {
            XCTAssertFalse(text.contains(claim), claim)
        }
        XCTAssertFalse(text.contains("can include a picture marked"), "the zip keeps to the marks")
    }

    func testBothChoicesAreOffered() {
        XCTAssertEqual(ConsentText.agreeButton, "Agree and Send")
        XCTAssertEqual(ConsentText.declineButton, "Continue Without Sending")
    }

    func testThePrivacySentenceWhenNothingIsSentDoesNotSayItGoes() {
        XCTAssertFalse(SettingsText.privacyFooterNotSending.contains("go to the research lab"))
        XCTAssertTrue(SettingsText.allTexts.contains(SettingsText.privacyFooterNotSending))
    }

    // MARK: The policy's reader

    func testThePolicyIsReadIntoBlocks() {
        let text = """
        # Title

        DRAFT. Not final.

        ## Part one
        One line
        of a paragraph.

        - a point
        - another

        | What | Where |
        |---|---|
        | CO2 | the lab |

        [OWNER: who to ask]
        """
        XCTAssertEqual(PrivacyPolicyDocument.blocks(of: text), [
            .title("Title"), .marked("DRAFT. Not final."), .heading("Part one"), .paragraph("One line of a paragraph."),
            .bullet("a point"), .bullet("another"), .tableRow(["What", "Where"]), .tableRow(["CO2", "the lab"]), .marked("[OWNER: who to ask]"),
        ])
    }

    // MARK: The policy itself

    /// .../Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/ThisFile.swift, up to the repository.
    private var repository: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func policy() throws -> String {
        try String(contentsOf: repository.appendingPathComponent("docs/PRIVACY-POLICY.md"), encoding: .utf8)
    }

    func testTheCopyInTheAppIsTheSameAsTheOneInDocs() throws {
        let bundled = try String(contentsOf: repository.appendingPathComponent("IndoorAirMapper/Resources/PrivacyPolicy.md"), encoding: .utf8)
        XCTAssertEqual(try policy(), bundled)
    }

    /// The owner, 2026-11-15: this is the policy, not a draft.
    func testThePolicyIsNoLongerMarkedDraft() throws {
        let blocks = PrivacyPolicyDocument.blocks(of: try policy())
        guard case .title = blocks[0] else { return XCTFail("the title first") }
        XCTAssertFalse(try policy().contains("DRAFT"))
    }

    func testThePolicySaysItsOwnVersion() throws {
        XCTAssertTrue(try policy().contains("Policy version \(ConsentRule.currentPolicyVersion)."))
    }

    /// The owner filled in every open fact on 2026-11-15.
    func testEveryOwnerFactIsFilledIn() throws {
        let text = try policy()
        XCTAssertFalse(text.contains("[OWNER:"), "no open line left")
        for fact in [
            "Takes effect 1 December 2026.",
            "aerosolsenseprivacy@gmail.com",
            "PhotographAir support",
            "never sold, and never given to advertisers or data brokers",
            "within 30 days of your request",
            "until you ask for it to be deleted",
            "university's App Store team",
            "LabKey's enterprise edition",
            "TestFlight",
        ] {
            XCTAssertTrue(text.contains(fact), fact)
        }
    }

    /// Task 146 (the owner, 2026-11-30: "available in more places than just the US"): the screen and the policy fit
    /// any country. Both say the lab's database is in the United States; the policy says why the lab may use the data,
    /// what anyone can ask for, and that a person can complain where they live. It still names no law.
    func testTheScreenAndThePolicyFitAnyCountry() throws {
        let whereTo = ConsentText.rows.first { $0.title == "Where it goes" }?.text ?? ""
        XCTAssertTrue(whereTo.contains("which LabKey stores for the lab in the United States"), whereTo)
        let text = try policy()
        XCTAssertFalse(text.contains("meant for use in the United States"), "the app isn't kept to one country")
        XCTAssertTrue(text.contains("in any country where the App Store offers it"))
        XCTAssertTrue(text.contains("The lab's research database is in the United States."))
        XCTAssertTrue(text.contains("where privacy laws may protect it less"))
        XCTAssertTrue(text.contains("## Why we may use it"))
        XCTAssertTrue(text.contains("because you agreed to send it"))
        XCTAssertTrue(text.contains("## Your rights"))
        for right in ["a copy of what your iPad sent", "to correct it", "to delete it", "to stop using it", "data protection authority where you live"] {
            XCTAssertTrue(text.contains(right), right)
        }
        XCTAssertTrue(text.contains("Anyone 18 or older"), "older than any country's age for agreeing")
    }

    /// The owner, 2026-11-15: the David O'Connor lab is who runs it.
    func testThePolicyNamesTheLabThatRunsIt() throws {
        let text = try policy()
        XCTAssertTrue(text.contains("PhotographAir is run by the David O'Connor lab at the University of Wisconsin-Madison."))
        XCTAssertFalse(text.contains("responsible office"))
    }

    /// Legal review 2026-11-15 (S10): the consent screen says who else can see the data.
    func testTheScreenSaysWhoRunsItAndWhoElseCanSeeIt() {
        XCTAssertTrue(ConsentText.intro.contains("David O'Connor lab"))
        let whereItGoes = ConsentText.rows.first { $0.title == "Where it goes" }?.text ?? ""
        XCTAssertTrue(whereItGoes.contains("researchers who work with it can see it for research"))
        XCTAssertTrue(whereItGoes.contains("never made public or sold"))
    }

    func testThePolicyIsCalmAndClaimsNoLaw() throws {
        let text = try policy()
        assertCalm(text)
        for word in ["HIPAA", "FERPA", "GDPR", "CCPA", "complies", "compliant", "anonymous", "anonymized", "de-identified"] {
            XCTAssertFalse(text.lowercased().contains(word.lowercased()), word)
        }
    }

    // MARK: Task b98: the fixes the legal reviews of 2026-11-14 asked for

    func testTheConsentScreenNamesTheMapCellularAndAnExactLocationLine() {
        let sent = ConsentText.rows.first { $0.title == "What's sent" }?.text ?? ""
        XCTAssertTrue(sent.contains("a map of each room made from the camera's pictures"), sent)
        let when = ConsentText.rows.first { $0.title == "When" }?.text ?? ""
        XCTAssertTrue(when.contains("over Wi-Fi (or cellular if you turn it on)"), when)
        let whereTo = ConsentText.rows.first { $0.title == "Where it goes" }?.text ?? ""
        XCTAssertFalse(whereTo.contains("collects no location"), "too broad: what you type and the pictures can show where a room is")
    }

    /// Task b109 (the owner, 2026-11-18): the iPad's location is saved with each room, so the screen says so.
    func testTheConsentScreenSaysTheLocationOfEachRoomIsSent() {
        let sent = ConsentText.rows.first { $0.title == "What's sent" }?.text ?? ""
        XCTAssertTrue(sent.contains("the iPad's location when you scan a room"), sent)
        let whereTo = ConsentText.rows.first { $0.title == "Where it goes" }?.text ?? ""
        XCTAssertFalse(whereTo.contains("never asks for your location"), whereTo)
        XCTAssertFalse(whereTo.contains("GPS"), whereTo)
        XCTAssertTrue(whereTo.contains("The iPad's location is saved with each room you scan"), whereTo)
    }

    /// Task 90 (the owner, 2026-11-24: "Use Apple's lookup"): the room's street and town come from Apple Maps, which
    /// gets the room's location for it, so neither the screen nor the policy says the app sends it to no one else.
    func testTheConsentScreenSaysAppleMapsGetsEachRoomsLocation() {
        let whereTo = ConsentText.rows.first { $0.title == "Where it goes" }?.text ?? ""
        XCTAssertTrue(whereTo.contains("To show each room's street and town, the iPad sends the room's location to Apple Maps once, even when you don't send to the lab."), whereTo)
        XCTAssertFalse(whereTo.contains("The app sends it to no one else."), "no longer true")
        XCTAssertTrue(whereTo.contains("Services that work for the lab help store or process the data."), whereTo)
        XCTAssertFalse(whereTo.contains("the app sends it to no one else"), whereTo)
    }

    func testTheNoticeDescribesSensorHistoryAndResearchUse() throws {
        let history = ConsentText.rows.first { $0.title == "Sensor reading history" }?.text ?? ""
        XCTAssertTrue(history.contains("readings already saved on it"), history)
        XCTAssertTrue(history.contains("including readings from other rooms"), history)
        let uses = ConsentText.rows.first { $0.title == "How the lab uses it" }?.text ?? ""
        XCTAssertTrue(uses.contains("study indoor air"), uses)
        XCTAssertTrue(uses.contains("improve the app and its vent finder"), uses)
    }

    func testThePolicySaysAppleMapsGetsEachRoomsLocation() throws {
        let text = try policy()
        XCTAssertTrue(text.contains("To show each room's street and town on its screen, the iPad sends the room's location to Apple Maps once, even when you don't send to the lab, and saves the street and town with the room. Apple handles it under its own privacy policy."))
        XCTAssertTrue(text.contains("whether it was approximate, when, and the street and town Apple Maps gives for it."), "a row of what we collect")
        XCTAssertTrue(text.contains("- Apple, which gets each room's location once to give its street and town."), "who can see it")
        XCTAssertFalse(text.contains("sends it to no one else"))
        // Review of task 90, item 1: a no still sends each room's location to Apple Maps, so "nothing" is to the lab.
        XCTAssertFalse(text.contains("If you don't agree, nothing is sent."), "untrue now")
        XCTAssertTrue(text.contains("- If you don't agree, nothing is sent to the lab. A no is never sent either."))
        // Item 6: the Apple sentences come after the ones about the iPad, so "It" never reads as Apple.
        XCTAssertTrue(text.contains("it never asks while the app is closed. To show each room's street and town"), "the order of the paragraph")
        XCTAssertFalse(text.contains("Apple Maps Server"), "no server names")
    }

    func testThePolicyLeavesTheTrademarksToAcknowledgements() throws {
        let text = try policy()
        XCTAssertFalse(text.contains("## Trademarks"))
        XCTAssertFalse(text.contains("trademarks of Apple Inc."))
    }

    /// The owner, 2026-11-15: a broad policy; the changes section says how changes work, not a list.
    func testThePolicySaysHowItChanges() throws {
        let text = try policy()
        let changes = try XCTUnwrap(text.components(separatedBy: "## Changes to this policy").last)
        XCTAssertTrue(changes.contains("the app asks you again before it sends anything new"))
        XCTAssertFalse(changes.contains("Version 2 says"))
    }

    /// The parts a broad privacy policy carries (legal review 2026-11-15).
    func testThePolicyHasTheSectionsOfABroadPolicy() throws {
        let text = try policy()
        for section in ["## Who we are", "## What we collect if you agree", "## How we use it", "## Who can see it",
                        "## Where it's kept and how it's protected", "## How long it's kept", "## Your choices",
                        "## Asking for your data to be deleted", "## Changes to this policy", "## Contact"] {
            XCTAssertTrue(text.contains(section), section)
        }
        XCTAssertTrue(text.contains("isn't meant for children"))
        // The owner, 2026-11-15 kept it to the US; 2026-11-30 asked for more countries (task 146).
        XCTAssertTrue(text.contains("in any country where the App Store offers it"))
        XCTAssertTrue(text.contains("## Why we may use it"))
        XCTAssertTrue(text.contains("## Your rights"))
        XCTAssertTrue(text.contains("when the law requires it"))
        XCTAssertTrue(text.contains("no system is perfectly secure"))
    }

    func testThePolicySaysWhatIPadMeansAndWhoMayUseTheApp() throws {
        let text = try policy()
        XCTAssertTrue(text.contains("In this policy, \"iPad\" means the iPad or iPhone the app runs on"))
        XCTAssertTrue(text.contains("## Who may use the app"))
        XCTAssertTrue(text.contains("Anyone 18 or older can use PhotographAir, in any country where the App Store offers it."))
        XCTAssertTrue(text.contains("## Before you scan"))
        XCTAssertTrue(text.contains("tell the people in the room"))
    }

    func testThePolicySaysTheSensorsHistoryGoesToo() throws {
        let text = try policy()
        XCTAssertTrue(text.contains("the history saved on the sensor"))
        XCTAssertTrue(text.contains("to places the sensor was before"))
    }

    func testThePolicySaysAYesGoesToTheLabAsASmallRecord() throws {
        let text = try policy()
        XCTAssertFalse(text.contains("It isn't sent to the lab."), "a yes now goes as a small record")
        XCTAssertTrue(text.contains("the policy's version, the date, the iPad ID and the app's version"), "what ConsentLabRecord holds")
        XCTAssertTrue(text.contains("A no is never sent"))
    }

    /// Task 94 (code audit STORE-8, the owner's choice (a), 2026-11-25): pictures kept on the iPad are in its own backup too.
    func testThePolicySaysTheIPadsOwnBackupHoldsThePictures() throws {
        XCTAssertTrue(try policy().contains("Pictures kept on this iPad are also in the iPad's own iCloud or computer backup, if you use one."))
    }

    /// Task 94 (code audit APP-4): iPadOS gives the app the model word ("iPad"), not the name the owner gave the iPad.
    func testThePolicySaysTheIPadsModelNotItsName() throws {
        XCTAssertFalse(try policy().contains("the iPad's name and model"))
        XCTAssertTrue(try policy().contains("the iPad's model"))
    }

    func testThePolicySaysWhereTheIPadIDIs() throws {
        let text = try policy()
        XCTAssertFalse(text.contains("isn't shown on any screen today"))
        XCTAssertTrue(text.contains("\(DeviceIDText.rowLabel) in \(DeviceIDText.whereItIs)"))
        XCTAssertFalse(text.contains("\(DeviceIDText.rowLabel) in Settings, under Sync"), "it moved to Diagnostics (task b110)")
        XCTAssertTrue(text.contains(DeviceIDText.copyButton))
        XCTAssertTrue(text.contains("To ask for data already at the lab to be deleted, write to PhotographAir support at aerosolsenseprivacy@gmail.com and include the iPad ID"), "who to ask")
    }

    /// Task b109: what is collected, why, who sees it, how long, and that a no changes nothing else.
    func testThePolicysLocationLinesAreExact() throws {
        let text = try policy()
        XCTAssertFalse(text.contains("asks for no location permission"))
        XCTAssertFalse(text.contains("saves no GPS position"))
        XCTAssertTrue(text.contains("| Location | Where the iPad was when you started scanning a room"), "a row of what we collect")
        XCTAssertTrue(text.contains("so we can link rooms to the building they're in"), "why")
        XCTAssertTrue(text.contains("only once, when a room scan starts"), "one place, not a path")
        XCTAssertTrue(text.contains("If you say no, or allow only an approximate location, the app works the same"), "it can be refused")
        XCTAssertTrue(text.contains("seen, kept and deleted like the rest of the room's data"), "who sees it, how long")
        XCTAssertTrue(text.contains("can also show where a room is"))
        XCTAssertTrue(text.contains("your notes and each room's location"), "exports carry it")
    }

    func testThePolicyNamesEveryModelThatRunsOnTheIPadAndTheWorldMapsSource() throws {
        let text = try policy()
        for model in ["vent search", "people and readable text", "vent type suggestions", "sampler placement suggestions"] {
            XCTAssertTrue(text.contains(model), model)
        }
        XCTAssertTrue(text.contains("doesn't recognize anyone"))
        XCTAssertTrue(text.contains("world map of each room, which is built from the camera's pictures of the room"))
    }

    func testThePolicyNamesTheFactsOfTheCode() throws {
        let text = try policy()
        for fact in ["LabKey", "CO2", "world map", "investigator", "Location"] {
            XCTAssertTrue(text.contains(fact), fact)
        }
        // The owner, 2026-11-15: say only what a reader needs, not the server's name, folder or account.
        for detail in [LabKeyClient.defaultBaseURL.host ?? "?", LabKeyClient.defaultFolderPath, "same account", "identifierForVendor"] {
            XCTAssertFalse(text.contains(detail), detail)
        }
        let screen = ConsentText.rows.map(\.text).joined(separator: " ")
        XCTAssertFalse(screen.contains(LabKeyClient.defaultBaseURL.host ?? "?"), "the consent screen too")
    }
}
