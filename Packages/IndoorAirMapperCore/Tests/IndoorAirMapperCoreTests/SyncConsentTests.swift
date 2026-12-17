import XCTest
@testable import IndoorAirMapperCore

/// The first-launch ask: nothing goes to the lab before a person agreed to the current policy.
final class SyncConsentTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ choice: ConsentChoice, version: Int = ConsentRule.currentPolicyVersion) -> ConsentRecord {
        ConsentRecord(policyVersion: version, choice: choice, answeredAt: date)
    }

    // MARK: The rule

    func testAnInstallThatNeverAnsweredIsAskedAndDoesNotSend() {
        XCTAssertTrue(ConsentRule.needsAsking(nil, hasKey: true), "a new install, and an existing one on its next launch")
        XCTAssertFalse(ConsentRule.allowsSending(nil))
    }

    func testAnAnswerToThisVersionIsNotAskedAgain() {
        XCTAssertFalse(ConsentRule.needsAsking(record(.agreed), hasKey: true))
        XCTAssertFalse(ConsentRule.needsAsking(record(.declined), hasKey: true))
    }

    func testAgreeingAllowsSendingAndDecliningDoesNot() {
        XCTAssertTrue(ConsentRule.allowsSending(record(.agreed)))
        XCTAssertFalse(ConsentRule.allowsSending(record(.declined)))
    }

    func testANewPolicyVersionAsksEveryoneAgainAndStopsSendingUntilAnswered() {
        let agreedBefore = record(.agreed, version: 1)
        let declinedBefore = record(.declined, version: 1)
        XCTAssertTrue(ConsentRule.needsAsking(agreedBefore, policyVersion: 2, hasKey: true))
        XCTAssertTrue(ConsentRule.needsAsking(declinedBefore, policyVersion: 2, hasKey: true))
        XCTAssertFalse(ConsentRule.allowsSending(agreedBefore, policyVersion: 2))
        XCTAssertTrue(ConsentRule.allowsSending(record(.agreed, version: 2), policyVersion: 2))
    }

    /// Version 2 (no build with it has shipped yet) says the CO2 sensor's saved history goes too, a yes goes to the lab as
    /// a small record, the iPad ID is in Settings, who may use the app and what to do before a scan, and that the app
    /// runs on an iPhone too. So an answer given in build 86 or before asks again, once.
    func testAnAnswerToVersionOneAsksAgainInBuild87() {
        XCTAssertTrue(ConsentRule.needsAsking(record(.agreed, version: 1), hasKey: true))
        XCTAssertFalse(ConsentRule.allowsSending(record(.agreed, version: 1)))
    }

    /// Task b109: version 3 adds the iPad's location for each room scanned. The policy promises "the app asks you again
    /// before it sends anything new", so a yes to version 2 asks again, once, and nothing goes until the answer.
    func testAnAnswerToVersionTwoAsksAgainForTheLocation() {
        XCTAssertTrue(ConsentRule.needsAsking(record(.agreed, version: 2), hasKey: true))
        XCTAssertFalse(ConsentRule.allowsSending(record(.agreed, version: 2)))
    }

    /// Task 90: version 4 says each room's location goes to Apple Maps once for its street and town, so a yes to
    /// version 3 asks again, once, and nothing goes to the lab until the answer.
    func testAnAnswerToVersionThreeAsksAgainForApplesLookup() {
        XCTAssertTrue(ConsentRule.needsAsking(record(.agreed, version: 3), hasKey: true))
        XCTAssertFalse(ConsentRule.allowsSending(record(.agreed, version: 3)))
    }

    /// Task 146: version 5 says the lab's database is in the United States and adds why the lab may use the data and
    /// what anyone can ask for, so a yes to version 4 asks again, once, and nothing goes to the lab until the answer.
    func testAnAnswerToVersionFourAsksAgainForTheCountryAndTheRights() {
        XCTAssertEqual(ConsentRule.currentPolicyVersion, 5)
        XCTAssertTrue(ConsentRule.needsAsking(record(.agreed, version: 4), hasKey: true))
        XCTAssertFalse(ConsentRule.allowsSending(record(.agreed, version: 4)))
        XCTAssertTrue(ConsentRule.allowsSending(record(.agreed, version: 5)))
    }

    func testABuildThatCannotSendDoesNotAsk() {
        XCTAssertFalse(ConsentRule.needsAsking(nil, hasKey: false))
    }

    // MARK: Kept on the iPad

    private func temporaryDefaults() throws -> UserDefaults {
        let name = "consent-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return defaults
    }

    func testTheAnswerIsKeptAcrossLaunches() throws {
        let defaults = try temporaryDefaults()
        XCTAssertNil(ConsentStore.load(from: defaults))
        ConsentStore.save(record(.declined), to: defaults)
        XCTAssertEqual(ConsentStore.load(from: defaults), record(.declined))
        ConsentStore.save(record(.agreed), to: defaults)
        XCTAssertEqual(ConsentStore.load(from: defaults), record(.agreed))
    }

    func testAnUnreadableAnswerCountsAsNoAnswer() throws {
        let defaults = try temporaryDefaults()
        defaults.set(Data("not json".utf8), forKey: ConsentStore.defaultsKey)
        XCTAssertNil(ConsentStore.load(from: defaults))
        XCTAssertFalse(ConsentRule.allowsSending(ConsentStore.load(from: defaults)))
    }

    // MARK: The rules of when to send

    private let ready = SyncConditions(hasKey: true, consented: true, paused: false, onWiFi: true, onCellular: false, cellularAllowed: false, lowDataMode: false, batteryFraction: 0.8, onPower: false)

    func testWithoutConsentThePolicyHoldsEverySend() {
        var conditions = ready
        XCTAssertNil(SyncPolicy.hold(conditions))
        conditions.consented = false
        XCTAssertEqual(SyncPolicy.hold(conditions), .noConsent)
        conditions.paused = true
        XCTAssertEqual(SyncPolicy.hold(conditions), .noConsent, "the choice is what the person sees, not the pause")
        conditions.hasKey = false
        XCTAssertEqual(SyncPolicy.hold(conditions), .notSetUp, "a build without a key says so")
    }

    func testTheStatusSaysSendingIsOff() {
        let status = SyncStatus(hold: .noConsent, filesLeft: 12, isSending: false, failedBefore: true, lastRefused: true)
        XCTAssertEqual(status, .notSending)
        XCTAssertEqual(SyncText.statusLine(status), "Not sending to the lab")
        XCTAssertEqual(SyncText.look(of: status), .paused)
        XCTAssertTrue(SyncText.allTexts.contains("Not sending to the lab"))
    }

    func testWithoutConsentIOSIsNotAskedToLaunchTheApp() {
        let work = SyncWorkLeft(files: 3, rowsWaiting: true, logsWaiting: true)
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(work, hasKey: true, consented: true, paused: false), .schedule)
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(work, hasKey: true, consented: false, paused: false), .cancel)
    }

    func testWithoutConsentNoBigFileIsHandedToTheBackgroundSession() {
        let big = SyncFile(kind: .model, localURL: URL(fileURLWithPath: "/m"), relativePath: "room.usdz", sha256: "abc", bytes: SyncHandoff.minimumBytes + 1, labKeyPath: "devices/D/m.usdz", picture: nil)
        XCTAssertEqual(SyncHandoff.files(toHandOff: [big], book: SyncHandoffBook(), inFlight: nil, hold: nil), [big])
        XCTAssertTrue(SyncHandoff.files(toHandOff: [big], book: SyncHandoffBook(), inFlight: nil, hold: .noConsent).isEmpty)
    }
}

/// The gate at the last step: every request of the client passes it, so a closed gate means that
/// not one request leaves, whatever the engine asks for.
final class SyncSendGateTests: XCTestCase {
    private typealias Stub = LabKeyClientTests.Stub
    private let gate = SyncSendGate(isOpen: false)
    private var client: LabKeyClient!

    override func setUp() {
        super.setUp()
        Stub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        client = LabKeyClient(baseURL: ExampleLab.baseURL, folderPath: ExampleLab.folderPath, apiKey: "test-key-not-real", configuration: configuration, gate: gate)
    }

    private var seen: Int { Stub.lock.withLock { Stub.seen.count } }

    private func assertRefused<T>(_ work: () async throws -> T, line: UInt = #line) async {
        do {
            _ = try await work()
            XCTFail("it went out", line: line)
        } catch {
            XCTAssertEqual(error as? LabKeyError, .notAllowed, line: line)
        }
    }

    func testAClosedGateLetsNoRequestOut() async throws {
        let file = try SyncTestFixtures.temporaryDirectory("gate").appendingPathComponent("a.jpg")
        try Data("picture".utf8).write(to: file)
        let client = try XCTUnwrap(client)
        await assertRefused { try await client.putFile(at: file, to: "devices/D/a.jpg") }
        await assertRefused { try await client.putBytes(Data("log".utf8), to: "devices/D/logs/a.log") }
        await assertRefused { try await client.insertRows(into: .devices, rows: [["deviceID": .text("D")]]) }
        await assertRefused { try await client.exists("devices/D/a.jpg") }
        XCTAssertEqual(seen, 0, "not one request, not even the one that fetches the token")
    }

    func testAnOpenGateSendsAndClosingItStopsTheNextRequest() async throws {
        let file = try SyncTestFixtures.temporaryDirectory("gate").appendingPathComponent("a.jpg")
        try Data("picture".utf8).write(to: file)
        gate.isOpen = true
        let client = try XCTUnwrap(client)
        let answer = try await client.putFile(at: file, to: "devices/D/a.jpg")
        XCTAssertEqual(answer, .created)
        XCTAssertEqual(seen, 1)
        gate.isOpen = false
        await assertRefused { try await client.putFile(at: file, to: "devices/D/b.jpg") }
        XCTAssertEqual(seen, 1)
    }
}
