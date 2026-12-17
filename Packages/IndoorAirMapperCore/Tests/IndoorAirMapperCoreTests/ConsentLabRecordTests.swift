import XCTest
@testable import IndoorAirMapperCore

/// Task b99: the lab keeps a record of each yes (the legal review, N8). One small JSON file per
/// answer, `devices/<deviceID>/consent/consent-v<version>-<answeredAt>.json`, sent once with the same
/// PUT and the same done bookkeeping as the other files. A no is never sent.
final class ConsentLabRecordTests: XCTestCase {
    /// 2026-11-15 09:30:05.4 UTC: the fraction of a second is dropped in the name and the contents.
    private let answeredAt = Date(timeIntervalSince1970: 1_794_735_005.4)
    private let laterAnswer = Date(timeIntervalSince1970: 1_794_821_405)

    private func consent(_ choice: ConsentChoice, version: Int = 2, at date: Date? = nil) -> ConsentRecord {
        ConsentRecord(policyVersion: version, choice: choice, answeredAt: date ?? answeredAt)
    }

    private func due(_ consent: ConsentRecord?, policyVersion: Int = 2, record: SendRecord = SendRecord()) -> ConsentLabRecord? {
        ConsentLabRecord.due(consent: consent, policyVersion: policyVersion, deviceID: SyncTestFixtures.deviceID, appVersion: "0.2.0", appBuild: "87", record: record)
    }

    // MARK: The name and the place

    func testTheFileNameAndItsPlaceInTheLab() throws {
        let lab = try XCTUnwrap(due(consent(.agreed)))
        XCTAssertEqual(lab.fileName, "consent-v2-20261115T093005Z.json")
        XCTAssertEqual(lab.labKeyPath, "devices/DEVICE-1/consent/consent-v2-20261115T093005Z.json")
        XCTAssertEqual(SyncFileKind.consent.folder, "consent")
        XCTAssertNil(SyncFileKind.consent.pictureKind, "no Pictures row")
    }

    func testTheNameIsInUTCWhateverTheIPadsTimeZone() throws {
        let saved = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "America/Chicago")!
        defer { NSTimeZone.default = saved }
        XCTAssertEqual(try XCTUnwrap(due(consent(.agreed))).fileName, "consent-v2-20261115T093005Z.json")
    }

    // MARK: The contents

    func testTheContentsHoldTheSixFactsInSortedOrderAndNothingElse() throws {
        let data = try XCTUnwrap(due(consent(.agreed))).encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["deviceID", "policyVersion", "choice", "answeredAt", "appVersion", "appBuild"])
        XCTAssertEqual(object["deviceID"] as? String, "DEVICE-1")
        XCTAssertEqual(object["policyVersion"] as? Int, 2)
        XCTAssertEqual(object["choice"] as? String, "agreed")
        XCTAssertEqual(object["answeredAt"] as? String, "2026-11-15T09:30:05Z")
        XCTAssertEqual(object["appVersion"] as? String, "0.2.0")
        XCTAssertEqual(object["appBuild"] as? String, "87")
        let text = String(decoding: data, as: UTF8.self)
        let positions = ["answeredAt", "appBuild", "appVersion", "choice", "deviceID", "policyVersion"].map { text.range(of: "\"\($0)\"")!.lowerBound }
        XCTAssertEqual(positions, positions.sorted(), "sorted keys")
    }

    func testTheSameAnswerGivesTheSameBytes() throws {
        let one = try XCTUnwrap(due(consent(.agreed))).encoded()
        let two = try XCTUnwrap(due(consent(.agreed))).encoded()
        XCTAssertEqual(one, two, "a retry sends the same file")
    }

    // MARK: When it is due

    func testOnlyAYesToThisPolicyIsDue() {
        XCTAssertNil(due(nil), "no answer yet")
        XCTAssertNil(due(consent(.declined)), "a no is never sent")
        XCTAssertNil(due(consent(.agreed, version: 1)), "a yes to an older policy is not a yes to this one")
        XCTAssertNotNil(due(consent(.agreed)))
    }

    func testANoIsNeverSentAndNothingGoesWithoutConsent() {
        XCTAssertNil(due(consent(.declined)))
        let ready = SyncConditions(hasKey: true, consented: false, paused: false, onWiFi: true, onCellular: false, cellularAllowed: false, lowDataMode: false, batteryFraction: 0.8, onPower: false)
        XCTAssertEqual(SyncPolicy.hold(ready), .noConsent, "the run itself is held, as before")
    }

    func testItGoesOnce() throws {
        let lab = try XCTUnwrap(due(consent(.agreed)))
        var record = SendRecord()
        record.record(SyncFile(kind: .consent, localURL: URL(fileURLWithPath: "/c.json"), relativePath: lab.fileName, sha256: "abc", bytes: 10, labKeyPath: lab.labKeyPath, picture: nil), answer: .created, at: laterAnswer)
        XCTAssertNil(due(consent(.agreed), record: record))
    }

    func testANewAnswerIsANewFileSoTheLabKeepsTheHistory() throws {
        let first = try XCTUnwrap(due(consent(.agreed)))
        var record = SendRecord()
        record.record(SyncFile(kind: .consent, localURL: URL(fileURLWithPath: "/c.json"), relativePath: first.fileName, sha256: "abc", bytes: 10, labKeyPath: first.labKeyPath, picture: nil), answer: .created, at: answeredAt)
        let againLater = try XCTUnwrap(due(consent(.agreed, at: laterAnswer), record: record), "off and then on again")
        XCTAssertEqual(againLater.fileName, "consent-v2-20261116T093005Z.json")
        let newPolicy = try XCTUnwrap(due(consent(.agreed, version: 3), policyVersion: 3, record: record), "a new policy version")
        XCTAssertEqual(newPolicy.fileName, "consent-v3-20261115T093005Z.json")
    }

    func testAnAnswerKeptBeforeThisBuildGoesWithItsOwnDate() throws {
        let old = Date(timeIntervalSince1970: 1_790_000_000)
        let lab = try XCTUnwrap(due(consent(.agreed, at: old)))
        XCTAssertEqual(lab.answeredAt, old)
        XCTAssertEqual(lab.fileName, "consent-v2-20260921T141320Z.json")
    }
}

/// The send itself, against the stub that answers like the lab: one PUT with `If-None-Match: *`, the
/// record written after the answer, a retry after a failure, and not one request for a no.
final class ConsentLabRecordSendTests: XCTestCase {
    private typealias Stub = LabKeyClientTests.Stub
    private let answeredAt = Date(timeIntervalSince1970: 1_794_735_005)
    private var gate: SyncSendGate!
    private var client: LabKeyClient!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        Stub.reset()
        gate = SyncSendGate(isOpen: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        client = LabKeyClient(baseURL: ExampleLab.baseURL, folderPath: ExampleLab.folderPath, apiKey: "test-key-not-real", configuration: configuration, gate: gate)
        directory = try? SyncTestFixtures.temporaryDirectory("consent")
    }

    private var seen: [LabKeyClientTests.Stub.Seen] { Stub.lock.withLock { Stub.seen } }

    private func send(_ choice: ConsentChoice?) async throws -> ConsentLabRecord.Sent? {
        let consent = choice.map { ConsentRecord(policyVersion: 2, choice: $0, answeredAt: answeredAt) }
        return try await ConsentLabRecord.sendIfDue(consent: consent, policyVersion: 2, deviceID: SyncTestFixtures.deviceID, appVersion: "0.2.0", appBuild: "87", directory: directory, client: client, now: answeredAt)
    }

    func testAYesGoesAsOnePutAndThenNeverAgain() async throws {
        let sent = try await send(.agreed)
        XCTAssertEqual(sent?.answer, .created)
        XCTAssertEqual(seen.count, 1)
        let request = try XCTUnwrap(seen.first?.request)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/_webdav/lab/projects/example/photographair/@files/devices/DEVICE-1/consent/consent-v2-20261115T093005Z.json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "*")
        let expected = try XCTUnwrap(ConsentLabRecord.due(consent: ConsentRecord(policyVersion: 2, choice: .agreed, answeredAt: answeredAt), policyVersion: 2, deviceID: "DEVICE-1", appVersion: "0.2.0", appBuild: "87", record: SendRecord())).encoded()
        XCTAssertEqual(seen.first?.body, expected)
        let record = SendRecord.load(fromDirectory: directory)
        XCTAssertEqual(record.entries.map(\.labKeyPath), ["devices/DEVICE-1/consent/consent-v2-20261115T093005Z.json"])
        XCTAssertEqual(record.entries.first?.kind, .consent)

        let again = try await send(.agreed)
        XCTAssertNil(again)
        XCTAssertEqual(seen.count, 1, "done is done")
    }

    func testANoAndNoAnswerSendNothing() async throws {
        let declined = try await send(.declined)
        let none = try await send(nil)
        XCTAssertNil(declined)
        XCTAssertNil(none)
        XCTAssertEqual(seen.count, 0)
        XCTAssertTrue(SendRecord.load(fromDirectory: directory).entries.isEmpty)
    }

    func testAShutGateLetsNothingOutAndTheRecordStaysDue() async throws {
        gate.isOpen = false
        do {
            _ = try await send(.agreed)
            XCTFail("it went out")
        } catch {
            XCTAssertEqual(error as? LabKeyError, .notAllowed)
        }
        XCTAssertEqual(seen.count, 0)
        XCTAssertTrue(SendRecord.load(fromDirectory: directory).entries.isEmpty)
    }

    func testARetryAfterAFailureIsSafe() async throws {
        Stub.lock.withLock { Stub.answer = (500, "server error") }
        do {
            _ = try await send(.agreed)
            XCTFail("a refusal is not done")
        } catch {
            guard case LabKeyError.refused(let status, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(status, 500)
        }
        XCTAssertTrue(SendRecord.load(fromDirectory: directory).entries.isEmpty, "still due")

        // The first PUT may have landed after all: the lab answers the same name "already there".
        Stub.lock.withLock { Stub.answer = (412, "") }
        let sent = try await send(.agreed)
        XCTAssertEqual(sent?.answer, .alreadyThere)
        XCTAssertEqual(seen.count, 2)
        XCTAssertEqual(seen.map { $0.request.url?.path }, Array(repeating: seen.first?.request.url?.path, count: 2), "the same name both times")
        XCTAssertEqual(SendRecord.load(fromDirectory: directory).entries.first?.answer, .alreadyThere)
        let again = try await send(.agreed)
        XCTAssertNil(again)
    }
}
