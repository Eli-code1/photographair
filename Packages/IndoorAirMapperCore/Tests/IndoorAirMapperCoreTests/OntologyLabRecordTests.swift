import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b102: the term map goes to the lab once per device per ontology version, right after the
/// record of the person's yes, with the same PUT and done bookkeeping, and only with consent.
final class OntologyLabRecordTests: XCTestCase {
    private let yes = ConsentRecord(policyVersion: 2, choice: .agreed, answeredAt: Date(timeIntervalSince1970: 1_794_735_005))

    func testTheNameAndThePlace() {
        XCTAssertEqual(OntologyLabRecord.fileName(version: "4.18.0"), "ontology-terms-v4.18.0.json")
        XCTAssertEqual(OntologyLabRecord.labKeyPath(deviceID: "DEVICE-1", version: "4.18.0"), "devices/DEVICE-1/ontology/ontology-terms-v4.18.0.json")
        XCTAssertEqual(SyncFileKind.ontology.folder, "ontology")
        XCTAssertNil(SyncFileKind.ontology.pictureKind, "no Pictures row")
    }

    func testAVersionWithOddCharactersMakesASafeName() {
        XCTAssertEqual(OntologyLabRecord.fileName(version: "4.19.0 beta/2"), "ontology-terms-v4.19.0-beta-2.json")
    }

    func testItIsDueOnlyWithAYesAndOnlyOncePerVersion() {
        let path = OntologyLabRecord.labKeyPath(deviceID: "D", version: "4.18.0")
        XCTAssertTrue(OntologyLabRecord.isDue(consent: yes, policyVersion: 2, labKeyPath: path, record: SendRecord()))
        XCTAssertFalse(OntologyLabRecord.isDue(consent: nil, policyVersion: 2, labKeyPath: path, record: SendRecord()), "no answer")
        XCTAssertFalse(OntologyLabRecord.isDue(consent: ConsentRecord(policyVersion: 2, choice: .declined, answeredAt: yes.answeredAt), policyVersion: 2, labKeyPath: path, record: SendRecord()), "a no")
        XCTAssertFalse(OntologyLabRecord.isDue(consent: yes, policyVersion: 3, labKeyPath: path, record: SendRecord()), "a yes to an older policy")
        var record = SendRecord()
        record.record(SyncFile(kind: .ontology, localURL: URL(fileURLWithPath: "/o.json"), relativePath: "o.json", sha256: "abc", bytes: 1, labKeyPath: path, picture: nil), answer: .created, at: yes.answeredAt)
        XCTAssertFalse(OntologyLabRecord.isDue(consent: yes, policyVersion: 2, labKeyPath: path, record: record), "done is done")
        XCTAssertTrue(OntologyLabRecord.isDue(consent: yes, policyVersion: 2, labKeyPath: OntologyLabRecord.labKeyPath(deviceID: "D", version: "4.19.0"), record: record), "a new version goes again")
    }

    func testItGoesRightAfterTheRecordOfTheYes() {
        let steps = SyncRunOrder.steps
        XCTAssertEqual(steps, [.deviceRow, .consentRecord, .ontologyTerms, .closedLogs, .projectsAndRooms, .liveLog])
        XCTAssertEqual(steps.firstIndex(of: .ontologyTerms), steps.firstIndex(of: .consentRecord)! + 1)
    }
}

final class OntologyLabRecordSendTests: XCTestCase {
    private typealias Stub = LabKeyClientTests.Stub
    private let now = Date(timeIntervalSince1970: 1_794_735_005)
    private var gate: SyncSendGate!
    private var client: LabKeyClient!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        Stub.reset()
        gate = SyncSendGate(isOpen: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        client = LabKeyClient(apiKey: "test-key-not-real", configuration: configuration, gate: gate)
        directory = try? SyncTestFixtures.temporaryDirectory("ontology")
    }

    private var seen: [Stub.Seen] { Stub.lock.withLock { Stub.seen } }

    private func send(_ choice: ConsentChoice?, data: Data? = nil) async throws -> OntologyLabRecord.Sent? {
        let consent = choice.map { ConsentRecord(policyVersion: 2, choice: $0, answeredAt: now) }
        return try await OntologyLabRecord.sendIfDue(terms: try data ?? OntologyTermsTests.shippedData, consent: consent, policyVersion: 2, deviceID: SyncTestFixtures.deviceID, directory: directory, client: client, now: now)
    }

    func testTheShippedMapGoesAsOnePutOfTheSameBytesAndThenNeverAgain() async throws {
        let version = try OntologyTermsTests.shipped().ontology.version
        let sent = try await send(.agreed)
        XCTAssertEqual(sent?.answer, .created)
        XCTAssertEqual(sent?.labKeyPath, "devices/DEVICE-1/ontology/ontology-terms-v\(version).json")
        XCTAssertEqual(seen.count, 1)
        let request = try XCTUnwrap(seen.first?.request)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/_webdav/dho/projects/evirus/photographair/@files/devices/DEVICE-1/ontology/ontology-terms-v\(version).json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "*")
        XCTAssertEqual(seen.first?.body, try OntologyTermsTests.shippedData, "the file as it ships, byte for byte")
        let record = SendRecord.load(fromDirectory: directory)
        XCTAssertEqual(record.entries.map(\.kind), [.ontology])

        let again = try await send(.agreed)
        XCTAssertNil(again)
        XCTAssertEqual(seen.count, 1, "once per device per version")
    }

    func testANoAndNoAnswerSendNothing() async throws {
        let declined = try await send(.declined)
        let none = try await send(nil)
        XCTAssertNil(declined)
        XCTAssertNil(none)
        XCTAssertEqual(seen.count, 0)
    }

    func testAShutGateLetsNothingOutAndItStaysDue() async throws {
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

    func testARetryAfterARefusalIsAnsweredAlreadyThere() async throws {
        Stub.lock.withLock { Stub.answer = (500, "server error") }
        do {
            _ = try await send(.agreed)
            XCTFail("a refusal is not done")
        } catch {}
        XCTAssertTrue(SendRecord.load(fromDirectory: directory).entries.isEmpty, "still due")
        Stub.lock.withLock { Stub.answer = (412, "") }
        let sent = try await send(.agreed)
        XCTAssertEqual(sent?.answer, .alreadyThere)
    }

    func testAMapThatCannotBeReadSendsNothing() async throws {
        do {
            _ = try await send(.agreed, data: Data("broken".utf8))
            XCTFail("a broken map went out")
        } catch {}
        XCTAssertEqual(seen.count, 0)
    }
}
