import XCTest
@testable import IndoorAirMapperCore

/// Task 81: one file in, one set of rows in, against a stub that answers like the lab's LabKey.
/// Nothing here reaches the network: the stub takes every request.
final class LabKeyClientTests: XCTestCase {
    /// Takes the request, hands back what the test said. The body of a file is read from the stream.
    final class Stub: URLProtocol {
        struct Seen: @unchecked Sendable {
            var request: URLRequest
            var body: Data?
        }
        nonisolated(unsafe) static var answer: (status: Int, body: String) = (201, "")
        nonisolated(unsafe) static var seen: [Seen] = []
        static let lock = NSLock()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            var body: Data? = request.httpBody
            if body == nil, let stream = request.httpBodyStream {
                stream.open()
                var collected = Data()
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 65_536)
                defer { buffer.deallocate() }
                while stream.hasBytesAvailable {
                    let read = stream.read(buffer, maxLength: 65_536)
                    if read <= 0 { break }
                    collected.append(buffer, count: read)
                }
                stream.close()
                body = collected
            }
            let answer = Self.lock.withLock { () -> (status: Int, body: String) in
                Self.seen.append(Seen(request: request, body: body))
                return Self.answer
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private var client: LabKeyClient!

    override func setUp() {
        super.setUp()
        Stub.lock.withLock { Stub.seen = []; Stub.answer = (201, "") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        client = LabKeyClient(apiKey: "test-key-not-real", configuration: configuration)
    }

    private func file(_ text: String) throws -> URL {
        let url = try SyncTestFixtures.temporaryDirectory("client").appendingPathComponent("a.jpg")
        try Data(text.utf8).write(to: url)
        return url
    }

    private var lastSeen: Stub.Seen? { Stub.lock.withLock { Stub.seen.last } }

    func testTheAddressesOfTheFolder() {
        XCTAssertEqual(client.webDAVURL(for: "devices/D/a.jpg").absoluteString, "https://dholk.primate.wisc.edu/_webdav/dho/projects/evirus/photographair/@files/devices/D/a.jpg")
        XCTAssertEqual(client.insertRowsURL.absoluteString, "https://dholk.primate.wisc.edu/query/dho/projects/evirus/photographair/insertRows.api")
        XCTAssertEqual(LabKeyClient.backgroundSessionIdentifier, "edu.wisc.pathology.photographair.sync")
    }

    func testPutANewFileAnswers201AndTheKeyRidesInTheHeader() async throws {
        let answer = try await client.putFile(at: try file("picture bytes"), to: "devices/D/projects/P/rooms/R/photos/abc.jpg")
        XCTAssertEqual(answer, .created)
        let seen = try XCTUnwrap(lastSeen)
        XCTAssertEqual(seen.request.httpMethod, "PUT")
        XCTAssertEqual(seen.request.url?.absoluteString, "https://dholk.primate.wisc.edu/_webdav/dho/projects/evirus/photographair/@files/devices/D/projects/P/rooms/R/photos/abc.jpg")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "apikey"), "test-key-not-real")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "If-None-Match"), "*", "an existing name is refused, never replaced")
        XCTAssertEqual(seen.body, Data("picture bytes".utf8))
    }

    func testPutOfAnExistingNameIsDone() async throws {
        Stub.lock.withLock { Stub.answer = (412, "Precondition Failed") }
        let refused = try await client.putFile(at: try file("x"), to: "a/b.jpg")
        XCTAssertEqual(refused, .alreadyThere)
        Stub.lock.withLock { Stub.answer = (204, "") }
        let replaced = try await client.putFile(at: try file("x"), to: "a/b.jpg")
        XCTAssertEqual(replaced, .created, "the same bytes under the same name")
    }

    func testInsertRowsPostsTheListsBody() async throws {
        Stub.lock.withLock { Stub.answer = (200, "{\"rowsAffected\":1}") }
        let rows = [SyncRows.deviceRow(deviceID: "D", name: "Lab iPad", model: "iPad16,3", appBuild: "68", enrolledOn: SyncTestFixtures.day)]
        let answer = try await client.insertRows(into: .devices, rows: rows)
        XCTAssertEqual(answer, .created)
        let seen = try XCTUnwrap(lastSeen)
        XCTAssertEqual(seen.request.httpMethod, "POST")
        XCTAssertEqual(seen.request.url, client.insertRowsURL)
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "apikey"), "test-key-not-real")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(seen.body)) as? [String: Any])
        XCTAssertEqual(body["queryName"] as? String, "Devices")
        XCTAssertEqual(body["schemaName"] as? String, "lists")
        XCTAssertEqual((body["rows"] as? [[String: Any]])?.count, 1)
    }

    func testInsertOfADuplicateKeyIsDone() async throws {
        Stub.lock.withLock { Stub.answer = (500, "{\"exception\":\"ERROR: duplicate key value violates unique constraint\"}") }
        let answer = try await client.insertRows(into: .pictures, rows: [["sha256": .text("abc")]])
        XCTAssertEqual(answer, .alreadyThere)
    }

    func testARefusalSaysTheStatusAndNeverTheKey() async throws {
        Stub.lock.withLock { Stub.answer = (400, "{\"exception\":\"Column 'kind' is required\"}") }
        do {
            _ = try await client.insertRows(into: .pictures, rows: [["sha256": .text("abc")]])
            XCTFail("a refusal throws")
        } catch let error as LabKeyError {
            XCTAssertEqual(error, .refused(status: 400, message: "{\"exception\":\"Column 'kind' is required\"}"))
            XCTAssertFalse(String(describing: error).contains("test-key-not-real"))
        }
        Stub.lock.withLock { Stub.answer = (401, "<html>the key echoed here would be bad</html>") }
        do {
            _ = try await client.putFile(at: try file("x"), to: "a/b.jpg")
            XCTFail("a refused key throws")
        } catch let error as LabKeyError {
            XCTAssertEqual(error, .keyNotAccepted(status: 401))
        }
    }

    func testTheAnswersAreRulesOfTheirOwn() throws {
        XCTAssertEqual(try LabKeyClient.putAnswer(status: 201, body: Data()), .created)
        XCTAssertEqual(try LabKeyClient.putAnswer(status: 409, body: Data()), .alreadyThere)
        XCTAssertEqual(try LabKeyClient.insertAnswer(status: 200, body: Data()), .created)
        XCTAssertEqual(try LabKeyClient.insertAnswer(status: 400, body: Data("Row already exists".utf8)), .alreadyThere)
        XCTAssertThrowsError(try LabKeyClient.insertAnswer(status: 500, body: Data("boom".utf8)))
        XCTAssertThrowsError(try LabKeyClient.putAnswer(status: 403, body: Data())) { XCTAssertEqual($0 as? LabKeyError, .keyNotAccepted(status: 403)) }
    }
}
