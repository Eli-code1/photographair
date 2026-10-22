import XCTest
@testable import IndoorAirMapperCore

/// Task 81: one file in, one set of rows in, against a stub that answers like the lab's LabKey.
/// Nothing here reaches the network: the stub takes every request.
final class LabKeyClientTests: XCTestCase {
    /// Takes the request, hands back what the test said. The body of a file is read from the stream.
    /// whoami.api answers with the token and the session cookie, like the lab's LabKey (task 87).
    final class Stub: URLProtocol {
        struct Seen: @unchecked Sendable {
            var request: URLRequest
            var body: Data?
        }
        typealias Answer = (status: Int, body: String)
        nonisolated(unsafe) static var answer: Answer = (201, "")
        /// Answers for the POSTs, first one first; `answer` once they are used up.
        nonisolated(unsafe) static var postAnswers: [Answer] = []
        nonisolated(unsafe) static var whoami: Answer = (200, "{\"displayName\":\"guest\",\"CSRF\":\"token-1\"}")
        nonisolated(unsafe) static var whoamiCookie = "JSESSIONID=session-1; Path=/; Secure; HttpOnly"
        nonisolated(unsafe) static var seen: [Seen] = []
        /// Task 88: takes the request and never answers, until the task is cancelled.
        nonisolated(unsafe) static var hangs = false
        static let lock = NSLock()

        static func reset() {
            lock.withLock {
                seen = []
                hangs = false
                answer = (201, "")
                postAnswers = []
                whoami = (200, "{\"displayName\":\"guest\",\"CSRF\":\"token-1\"}")
                whoamiCookie = "JSESSIONID=session-1; Path=/; Secure; HttpOnly"
            }
        }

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
            let isWhoami = request.url?.path.hasSuffix("whoami.api") == true
            if Self.lock.withLock({ Self.hangs }) {
                Self.lock.withLock { Self.seen.append(Seen(request: request, body: body)) }
                return
            }
            let (answer, cookie) = Self.lock.withLock { () -> (Answer, String?) in
                Self.seen.append(Seen(request: request, body: body))
                if isWhoami { return (Self.whoami, Self.whoamiCookie) }
                if request.httpMethod == "POST", !Self.postAnswers.isEmpty { return (Self.postAnswers.removeFirst(), nil) }
                return (Self.answer, nil)
            }
            var headers = ["Content-Type": "application/json"]
            if let cookie { headers["Set-Cookie"] = cookie }
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private var client: LabKeyClient!

    override func setUp() {
        super.setUp()
        Stub.reset()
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
    private var allSeen: [Stub.Seen] { Stub.lock.withLock { Stub.seen } }
    private var whoamiCalls: Int { allSeen.filter { $0.request.url?.path.hasSuffix("whoami.api") == true }.count }
    private var posts: [Stub.Seen] { allSeen.filter { $0.request.httpMethod == "POST" } }

    func testTheAddressesOfTheFolder() {
        XCTAssertEqual(client.webDAVURL(for: "devices/D/a.jpg").absoluteString, "https://dholk.primate.wisc.edu/_webdav/dho/projects/evirus/photographair/@files/devices/D/a.jpg")
        XCTAssertEqual(client.insertRowsURL.absoluteString, "https://dholk.primate.wisc.edu/query/dho/projects/evirus/photographair/insertRows.api")
    }

    /// Task 88: the background session failed on the first request against the real lab, an
    /// ordinary one sent everything. The engine uses this one.
    func testTheSessionIsAnOrdinaryOneThatWaitsForAConnection() {
        let configuration = LabKeyClient.ordinaryConfiguration()
        XCTAssertNil(configuration.identifier, "not a background session")
        XCTAssertTrue(configuration.waitsForConnectivity)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 60)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 600)
    }

    /// Task 88: when the background time runs out the run is cancelled; the request in flight
    /// stops with no answer, so the record never counts that file as sent.
    func testACancelledRequestStopsWithNoAnswer() async throws {
        Stub.lock.withLock { Stub.hangs = true }
        let url = try file("picture bytes")
        let client = self.client!
        let task = Task { try await client.putFile(at: url, to: "devices/D/a.jpg") }
        while Stub.lock.withLock({ Stub.seen.isEmpty }) { await Task.yield() }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled request has no answer")
        } catch LabKeyError.noAnswer {
        }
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

    // MARK: Task 87: the lab wants its token on every POST

    func testTheTokenIsFetchedOnceAndRidesOnEveryPostWithTheCookie() async throws {
        Stub.lock.withLock { Stub.answer = (200, "{\"rowsAffected\":1}") }
        _ = try await client.insertRows(into: .devices, rows: [["deviceID": .text("D")]])
        _ = try await client.insertRows(into: .pictures, rows: [["sha256": .text("abc")]])
        XCTAssertEqual(whoamiCalls, 1, "one token for the run")
        let whoami = try XCTUnwrap(allSeen.first)
        XCTAssertEqual(whoami.request.httpMethod, "GET")
        XCTAssertEqual(whoami.request.url?.absoluteString, "https://dholk.primate.wisc.edu/login/whoami.api")
        XCTAssertEqual(whoami.request.value(forHTTPHeaderField: "apikey"), "test-key-not-real")
        XCTAssertEqual(posts.count, 2)
        for post in posts {
            XCTAssertEqual(post.request.value(forHTTPHeaderField: "X-LABKEY-CSRF"), "token-1")
            XCTAssertTrue(post.request.value(forHTTPHeaderField: "Cookie")?.contains("JSESSIONID=session-1") == true, "the session cookie rides along")
            XCTAssertEqual(post.request.value(forHTTPHeaderField: "apikey"), "test-key-not-real")
        }
    }

    func testAPutNeedsNoToken() async throws {
        _ = try await client.putFile(at: try file("x"), to: "a/b.jpg")
        XCTAssertEqual(whoamiCalls, 0)
    }

    func testASecurityContextRefusalFetchesTheTokenAgainOnce() async throws {
        Stub.lock.withLock {
            Stub.postAnswers = [(401, "{\"exception\":\"This request has an invalid security context\"}")]
            Stub.answer = (200, "{\"rowsAffected\":1}")
        }
        let answer = try await client.insertRows(into: .devices, rows: [["deviceID": .text("D")]])
        XCTAssertEqual(answer, .created)
        XCTAssertEqual(whoamiCalls, 2, "the token again after the refusal")
        XCTAssertEqual(posts.count, 2, "the rows again with the new token")
    }

    func testASecondSecurityContextRefusalIsARefusalNotABadKey() async throws {
        Stub.lock.withLock { Stub.answer = (401, "{\"exception\":\"This request has an invalid security context\"}") }
        do {
            _ = try await client.insertRows(into: .devices, rows: [["deviceID": .text("D")]])
            XCTFail("refused twice throws")
        } catch let error as LabKeyError {
            guard case .refused(let status, let message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(status, 401)
            XCTAssertTrue(message.contains("security context"), message)
        }
        XCTAssertEqual(whoamiCalls, 2, "fetched once more, not again and again")
    }

    func testAWhoamiThatRefusesTheKeyIsAKeyNotAccepted() async throws {
        Stub.lock.withLock { Stub.whoami = (401, "<html>no</html>") }
        do {
            _ = try await client.insertRows(into: .devices, rows: [["deviceID": .text("D")]])
            XCTFail("a refused key throws")
        } catch let error as LabKeyError {
            XCTAssertEqual(error, .keyNotAccepted(status: 401))
        }
        XCTAssertTrue(posts.isEmpty, "no POST without a token")
    }

    func testAPost401WithoutSecurityContextIsAKeyNotAccepted() async throws {
        Stub.lock.withLock { Stub.answer = (401, "<html>Unauthorized</html>") }
        do {
            _ = try await client.insertRows(into: .devices, rows: [["deviceID": .text("D")]])
            XCTFail("a refused key throws")
        } catch let error as LabKeyError {
            XCTAssertEqual(error, .keyNotAccepted(status: 401))
        }
        XCTAssertEqual(whoamiCalls, 1)
    }

    func testTheKeyIsCutOutOfWhatTheServerSaid() async throws {
        Stub.lock.withLock { Stub.answer = (400, "{\"exception\":\"bad key test-key-not-real in the row\"}") }
        do {
            _ = try await client.insertRows(into: .pictures, rows: [["sha256": .text("abc")]])
            XCTFail("a refusal throws")
        } catch let error as LabKeyError {
            XCTAssertFalse(String(describing: error).contains("test-key-not-real"), "\(error)")
        }
    }

    func testTheTokenIsReadFromTheWhoamiAnswer() {
        XCTAssertEqual(LabKeyClient.csrfToken(in: Data("{\"CSRF\":\"abc123\",\"id\":5}".utf8)), "abc123")
        XCTAssertNil(LabKeyClient.csrfToken(in: Data("{\"CSRF\":\"\"}".utf8)))
        XCTAssertNil(LabKeyClient.csrfToken(in: Data("<html>".utf8)))
    }

    func testPutBytesSendsThemAndLeavesNoFileBehind() async throws {
        let answer = try await client.putBytes(Data("log lines".utf8), to: "devices/D/logs/flight-1.0-9.log")
        XCTAssertEqual(answer, .created)
        let seen = try XCTUnwrap(lastSeen)
        XCTAssertEqual(seen.body, Data("log lines".utf8))
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "If-None-Match"), "*")
    }
}
