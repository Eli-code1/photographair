import XCTest
@testable import IndoorAirMapperCore

/// Task b101, fix round: one run's PUTs end to end (`SyncRunPuts.run`), the way the engine drives
/// them: the record of the yes, a log, the room files, then the end of the run, which the run always
/// does when its body got to its end. Against the stub of `LabKeyClientTests`; nothing reaches the network.
@MainActor
final class SyncRunPutsTests: XCTestCase {
    private typealias Stub = LabKeyClientTests.Stub

    private var client: LabKeyClient!
    private var lines: [String] = []
    private var consentAgain = 0
    private var ontologyAgain = 0
    private var logsAgain = 0
    private var answered: [(SyncFileKind, Result<LabKeyAnswer, Error>)] = []
    private var refused: SyncSetAside?
    private var looks: [String: SyncRunPuts.FileStep] = [:]

    override func setUp() async throws {
        try await super.setUp()
        Stub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        client = LabKeyClient(apiKey: "test-key-not-real", configuration: configuration)
        lines = []
        consentAgain = 0
        ontologyAgain = 0
        logsAgain = 0
        answered = []
        refused = nil
        looks = [:]
    }

    private var puts: Int { Stub.lock.withLock { Stub.seen.filter { $0.request.httpMethod == "PUT" }.count } }

    private func roomFile(_ name: String) throws -> SyncFile {
        let local = try SyncTestFixtures.temporaryDirectory("run-puts").appendingPathComponent("\(name).jpg")
        try Data("bytes of \(name)".utf8).write(to: local)
        return SyncFile(kind: .photo, localURL: local, relativePath: "photos/\(name).jpg", sha256: name, bytes: 10, labKeyPath: "devices/D/projects/P/rooms/R/photos/\(name).jpg", picture: nil)
    }

    private func end() -> SyncRunPuts.EndOfRun {
        SyncRunPuts.EndOfRun(
            consent: { self.consentAgain += 1 },
            ontology: { self.ontologyAgain += 1 },
            logs: { self.logsAgain += 1 },
            look: { self.looks[$0.labKeyPath] ?? .send },
            answered: { self.answered.append(($0.kind, $1)) },
            refused: { self.refused = $0 }
        )
    }

    private func run(_ body: @MainActor (SyncRunPuts) async throws -> Bool) async throws -> SyncRunPuts.Ending {
        try await SyncRunPuts.run(client: client, note: { self.lines.append($0) }, end: end(), body)
    }

    /// The engine's walk, the way it is in `SyncEngine`: the record of the yes, one log, two room files.
    private func walk(_ puts: SyncRunPuts, consentFolder: URL, roomFolder: URL, files: [SyncFile]) async throws {
        let consent = ConsentRecord(policyVersion: 2, choice: .agreed, answeredAt: Date(timeIntervalSince1970: 1_794_735_005))
        do {
            _ = try await ConsentLabRecord.sendIfDue(consent: consent, policyVersion: 2, deviceID: "D", appVersion: "0.2.0", appBuild: "87", directory: consentFolder, client: client)
        } catch LabKeyError.setAside {
            puts.waits(.consent)
        }
        do {
            _ = try await client.putBytes(Data("log".utf8), to: "devices/D/logs/flight-1.log")
        } catch LabKeyError.setAside {
            puts.waits(.log)
        }
        var record = SendRecord.load(fromDirectory: roomFolder)
        for file in files {
            guard let answer = try await puts.put(file, directory: roomFolder) else { continue }
            record.record(file, answer: answer, at: Date())
            try record.save(toDirectory: roomFolder)
        }
    }

    /// The worst case, end to end: the key lost its right to add, so every PUT is 403 from the start and
    /// the look is refused. Nothing is marked done, nothing is put again, and the run ends as "the key
    /// was not accepted". Without the end of the run, it would end as done.
    func testTheWorstCaseEveryPut403MarksNothingAndEndsAsTheKeyNotAccepted() async throws {
        Stub.lock.withLock { Stub.answer = (403, ""); Stub.propfind = (403, "") }
        let consentFolder = try SyncTestFixtures.temporaryDirectory("worst-consent")
        let roomFolder = try SyncTestFixtures.temporaryDirectory("worst-room")
        let files = [try roomFile("a"), try roomFile("b")]
        do {
            _ = try await run { puts in
                try await walk(puts, consentFolder: consentFolder, roomFolder: roomFolder, files: files)
                return true
            }
            XCTFail("the run must end as the key was not accepted")
        } catch LabKeyError.keyNotAccepted(let status) {
            XCTAssertEqual(status, 403)
        }
        XCTAssertTrue(SendRecord.load(fromDirectory: consentFolder).entries.isEmpty, "the record of the yes is not marked")
        XCTAssertTrue(SendRecord.load(fromDirectory: roomFolder).entries.isEmpty, "no room file is marked")
        XCTAssertEqual(puts, 4, "nothing was put again")
        XCTAssertEqual(consentAgain, 0)
        XCTAssertEqual(logsAgain, 0)
        XCTAssertTrue(answered.isEmpty)
        let waited = try XCTUnwrap(refused, "the engine hears what waited, for its report")
        XCTAssertTrue(waited.consent)
        XCTAssertTrue(waited.logs)
        XCTAssertEqual(waited.files.map(\.file.labKeyPath), files.map(\.labKeyPath))
        XCTAssertEqual(lines.filter { $0.hasPrefix("a refused file waits") }.count, 4)
        XCTAssertEqual(lines.last, PutRun.keyNotAcceptedLine)
    }

    /// The add-only key: the first PUTs are refused before any went and wait; once one went, the end of
    /// the run puts them again, and the 403 counts as there and goes into the record.
    func testWhatWaitedGoesAgainOnceAPutOfTheRunWent() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(403, ""), (403, ""), (403, ""), (201, ""), (403, "")]; Stub.propfind = (403, "") }
        let consentFolder = try SyncTestFixtures.temporaryDirectory("again-consent")
        let roomFolder = try SyncTestFixtures.temporaryDirectory("again-room")
        let files = [try roomFile("a"), try roomFile("b")]
        let ending = try await run { puts in
            try await walk(puts, consentFolder: consentFolder, roomFolder: roomFolder, files: files)
            return true
        }
        XCTAssertEqual(ending, .done(sentAgain: 1))
        XCTAssertEqual(consentAgain, 1, "the record of the yes is asked again")
        XCTAssertEqual(logsAgain, 1, "the logs are planned again")
        let record = SendRecord.load(fromDirectory: roomFolder)
        XCTAssertEqual(Set(record.entries.map(\.labKeyPath)), Set(files.map(\.labKeyPath)))
        XCTAssertEqual(record.entries.first { $0.labKeyPath == files[0].labKeyPath }?.answer, .alreadyThere)
        XCTAssertEqual(answered.count, 1)
        XCTAssertNil(refused)
        XCTAssertTrue(lines.contains(PutRun.countedLine(kind: .photo)))
    }

    /// Task b102: the term map waits like the record of the yes, and is asked again at the end of the run
    /// once a PUT of the run went; when none went, the engine hears that it waited.
    private func sendTerms(_ puts: SyncRunPuts, folder: URL) async throws {
        let yes = ConsentRecord(policyVersion: 2, choice: .agreed, answeredAt: Date(timeIntervalSince1970: 1_794_735_005))
        do {
            _ = try await OntologyLabRecord.sendIfDue(terms: try OntologyTermsTests.shippedData, consent: yes, policyVersion: 2, deviceID: "D", directory: folder, client: client)
        } catch LabKeyError.setAside {
            puts.waits(.ontology)
        }
    }

    func testTheTermMapWaitsAndIsAskedAgainOnceAPutOfTheRunWent() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(403, ""), (201, "")]; Stub.propfind = (403, "") }
        let folder = try SyncTestFixtures.temporaryDirectory("again-ontology")
        let roomFolder = try SyncTestFixtures.temporaryDirectory("again-ontology-room")
        let file = try roomFile("a")
        let ending = try await run { puts in
            try await sendTerms(puts, folder: folder)
            XCTAssertTrue(puts.waiting.ontology)
            let answer = try await puts.put(file, directory: roomFolder)
            XCTAssertEqual(answer, .created)
            return true
        }
        XCTAssertEqual(ending, .done(sentAgain: 0))
        XCTAssertEqual(ontologyAgain, 1, "the term map is asked again")
        XCTAssertEqual(consentAgain, 0)
        XCTAssertTrue(SendRecord.load(fromDirectory: folder).entries.isEmpty, "not marked by the refusal")
        XCTAssertTrue(lines.contains(PutRun.setAsideLine(kind: .ontology)))
    }

    func testATermMapThatWaitedInARunWhereNothingWentIsReported() async throws {
        Stub.lock.withLock { Stub.answer = (403, ""); Stub.propfind = (403, "") }
        let folder = try SyncTestFixtures.temporaryDirectory("worst-ontology")
        do {
            _ = try await run { puts in
                try await sendTerms(puts, folder: folder)
                return true
            }
            XCTFail("the run must end as the key was not accepted")
        } catch LabKeyError.keyNotAccepted {}
        XCTAssertEqual(ontologyAgain, 0)
        XCTAssertEqual(refused?.ontology, true)
        XCTAssertTrue(SendRecord.load(fromDirectory: folder).entries.isEmpty)
    }

    /// A run that stopped or was held doesn't reach its end: what waited waits for the next run, and
    /// it doesn't end as "the key was not accepted" here.
    func testARunThatDidNotGetToItsEndLeavesWhatWaited() async throws {
        Stub.lock.withLock { Stub.answer = (403, ""); Stub.propfind = (403, "") }
        let roomFolder = try SyncTestFixtures.temporaryDirectory("held-room")
        let file = try roomFile("a")
        let ending = try await run { puts in
            _ = try await puts.put(file, directory: roomFolder)
            return false
        }
        XCTAssertEqual(ending, .notReached)
        XCTAssertEqual(puts, 1)
        XCTAssertNil(refused)
    }

    /// Fix round, S3: a file handed to the background upload session meanwhile is skipped, and a hold
    /// stops the end of the run.
    func testTheEndOfTheRunSkipsAndHoldsAsTheEngineSays() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(403, ""), (403, ""), (403, ""), (201, ""), (403, "")]; Stub.propfind = (403, "") }
        let roomFolder = try SyncTestFixtures.temporaryDirectory("skip-room")
        let files = [try roomFile("a"), try roomFile("b"), try roomFile("c"), try roomFile("d")]
        looks[files[0].labKeyPath] = .skip
        looks[files[2].labKeyPath] = .hold
        let ending = try await run { puts in
            for file in files { _ = try await puts.put(file, directory: roomFolder) }
            return true
        }
        XCTAssertEqual(ending, .held(sentAgain: 1))
        let paths = Stub.lock.withLock { Stub.seen.filter { $0.request.httpMethod == "PUT" }.compactMap(\.request.url?.lastPathComponent) }
        XCTAssertEqual(paths, ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "b.jpg"], "a is skipped, b goes again, c holds the rest")
        XCTAssertEqual(SendRecord.load(fromDirectory: roomFolder).entries.map(\.labKeyPath), [files[1].labKeyPath], "only b went into the record here")
    }

    /// Each run starts afresh: what an earlier run took counts for nothing.
    func testEachRunStartsAfresh() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(201, ""), (403, "")]; Stub.propfind = (403, "") }
        let roomFolder = try SyncTestFixtures.temporaryDirectory("afresh-room")
        _ = try await run { puts in
            _ = try await puts.put(try roomFile("a"), directory: roomFolder)
            return true
        }
        do {
            _ = try await run { puts in
                _ = try await puts.put(try roomFile("b"), directory: roomFolder)
                return true
            }
            XCTFail("the second run took nothing")
        } catch LabKeyError.keyNotAccepted {
        }
    }
}
