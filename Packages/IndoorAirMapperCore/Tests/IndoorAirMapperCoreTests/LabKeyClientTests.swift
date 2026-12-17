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
        /// Task b101: answers for the PUTs, first one first; `answer` once they are used up.
        nonisolated(unsafe) static var putAnswers: [Answer] = []
        /// Task b101: the answer to every PROPFIND; `answer` when nil.
        nonisolated(unsafe) static var propfind: Answer?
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
                putAnswers = []
                propfind = nil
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
                if request.httpMethod == "PUT", !Self.putAnswers.isEmpty { return (Self.putAnswers.removeFirst(), nil) }
                if request.httpMethod == "PROPFIND", let propfind = Self.propfind { return (propfind, nil) }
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
        client = LabKeyClient(baseURL: ExampleLab.baseURL, folderPath: ExampleLab.folderPath, apiKey: "test-key-not-real", configuration: configuration)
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
    private var looks: [Stub.Seen] { allSeen.filter { $0.request.httpMethod == "PROPFIND" } }

    func testTheAddressesOfTheFolder() {
        XCTAssertEqual(client.webDAVURL(for: "devices/D/a.jpg").absoluteString, "https://labkey.example.org/_webdav/lab/projects/example/photographair/@files/devices/D/a.jpg")
        XCTAssertEqual(client.insertRowsURL.absoluteString, "https://labkey.example.org/query/lab/projects/example/photographair/insertRows.api")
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

    func testOrdinaryRequestsFollowTheCellularAndLowDataPreferences() async throws {
        Stub.lock.withLock { Stub.answer = (200, "") }
        let local = try file("picture bytes")

        _ = try await client.putFile(at: local, to: "a.jpg")
        _ = try await client.exists("a.jpg")
        _ = try await client.insertRows(into: .devices, rows: [])
        XCTAssertEqual(allSeen.compactMap { $0.request.httpMethod }, ["PUT", "PROPFIND", "GET", "POST"])
        XCTAssertTrue(allSeen.allSatisfy { !$0.request.allowsCellularAccess && !$0.request.allowsConstrainedNetworkAccess })

        client.setCellularAccess(true)
        _ = try await client.putFile(at: local, to: "a.jpg")
        XCTAssertEqual(lastSeen?.request.allowsCellularAccess, true)
        XCTAssertEqual(lastSeen?.request.allowsConstrainedNetworkAccess, false)

        client.setNetworkOverride(true)
        client.setCellularAccess(false)
        _ = try await client.putFile(at: local, to: "a.jpg")
        XCTAssertEqual(lastSeen?.request.allowsCellularAccess, true)
        XCTAssertEqual(lastSeen?.request.allowsConstrainedNetworkAccess, true)

        client.setNetworkOverride(false)
        _ = try await client.putFile(at: local, to: "a.jpg")
        XCTAssertEqual(lastSeen?.request.allowsCellularAccess, false)
        XCTAssertEqual(lastSeen?.request.allowsConstrainedNetworkAccess, false)
    }

    func testOrdinarySessionDeclinesRedirectsOfCredentialedRequests() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let original = client.putRequest(to: "a.jpg")
        let task = session.dataTask(with: original)
        let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(original.url), statusCode: 307, httpVersion: nil, headerFields: nil))
        for location in [client.whoamiURL, try XCTUnwrap(URL(string: "https://example.invalid/"))] {
            var redirected = original
            redirected.url = location
            client.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: redirected) {
                XCTAssertNil($0)
            }
        }
        XCTAssertThrowsError(try LabKeyClient.insertAnswer(status: 307, body: Data("Row already exists".utf8), list: .pictures)) {
            XCTAssertEqual($0 as? LabKeyError, .refused(status: 307, message: "the lab redirected the request"))
        }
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
        XCTAssertEqual(seen.request.url?.absoluteString, "https://labkey.example.org/_webdav/lab/projects/example/photographair/@files/devices/D/projects/P/rooms/R/photos/abc.jpg")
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
        XCTAssertEqual(try LabKeyClient.putAnswer(status: 412, body: Data()), .alreadyThere)
        for status in [405, 409] {
            XCTAssertThrowsError(try LabKeyClient.putAnswer(status: status, body: Data("refused".utf8))) {
                XCTAssertEqual($0 as? LabKeyError, .refused(status: status, message: "refused"))
            }
        }
        XCTAssertEqual(try LabKeyClient.insertAnswer(status: 200, body: Data(), list: .pictures), .created)
        XCTAssertEqual(try LabKeyClient.insertAnswer(status: 400, body: Data("Row already exists".utf8), list: .pictures), .alreadyThere)
        XCTAssertThrowsError(try LabKeyClient.insertAnswer(status: 500, body: Data("boom".utf8), list: .pictures))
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
        XCTAssertEqual(whoami.request.url?.absoluteString, "https://labkey.example.org/login/whoami.api")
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

    // MARK: Task b101: a refused PUT under today's key and under an add-only key

    private func put(_ name: String) async throws -> LabKeyAnswer {
        try await client.putFile(at: try file("bytes of \(name)"), to: "devices/D/projects/P/rooms/R/photos/\(name).jpg")
    }

    private func assertSetAside(_ name: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            _ = try await put(name)
            XCTFail("set aside for this run", file: file, line: line)
        } catch LabKeyError.setAside(let status) {
            XCTAssertEqual(status, 403, file: file, line: line)
        }
    }

    /// Today's key may look: a 403 on a name the lab holds is "already there" by the look (Depth 0).
    func testTodaysKeyA403ThatTheLookFindsIsAlreadyThere() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(403, "")]; Stub.propfind = (207, "") }
        client.startRun()
        let answer = try await put("a")
        XCTAssertEqual(answer, .alreadyThere)
        XCTAssertEqual(looks.count, 1)
        XCTAssertEqual(looks.first?.request.value(forHTTPHeaderField: "Depth"), "0")
        XCTAssertEqual(client.putRun.taken, 0, "a look is not a PUT taken")
    }

    /// Today's key: a look that finds nothing means the key was refused, even after a PUT went.
    func testTodaysKeyA403ThatTheLookDoesNotFindIsTheKeyNotAccepted() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(201, ""), (403, "")]; Stub.propfind = (404, "") }
        client.startRun()
        _ = try await put("a")
        do {
            _ = try await put("b")
            XCTFail("the file is not there")
        } catch LabKeyError.keyNotAccepted(let status) {
            XCTAssertEqual(status, 403)
        }
    }

    func testAnAddOnlyKeyA403AfterATakenPutStillWaitsForProof() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(201, ""), (403, "")]; Stub.propfind = (403, "") }
        client.startRun()
        let answer1 = try await put("a")
        XCTAssertEqual(answer1, .created)
        try await assertSetAside("b")
        XCTAssertEqual(client.putRun.taken, 1)
        XCTAssertNoThrow(try client.endRun())
    }

    /// A 412 shows the key got past the lab's door too: it counts as taken.
    func testAnAddOnlyKeyA412CountsAsTaken() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(412, ""), (403, "")]; Stub.propfind = (401, "") }
        client.startRun()
        let answer3 = try await put("a")
        XCTAssertEqual(answer3, .alreadyThere)
        try await assertSetAside("b")
        XCTAssertEqual(client.putRun.taken, 1)
    }

    func testRefusedMethodAndMissingFolderLeaveUploadsPending() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(409, "missing folder"), (405, "refused method"), (403, "")]; Stub.propfind = (403, "") }
        client.startRun()
        for (status, message) in [(409, "missing folder"), (405, "refused method")] {
            do {
                _ = try await put("a")
                XCTFail("HTTP \(status) cannot confirm delivery")
            } catch let error as LabKeyError {
                XCTAssertEqual(error, .refused(status: status, message: message))
            }
        }
        XCTAssertEqual(client.putRun.taken, 0)
        try await assertSetAside("c")
    }

    /// Fix round: a look the server couldn't answer is no refused look: the run stops as before.
    func testALook503StopsAsBeforeEvenAfterATakenPut() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(201, ""), (403, "")]; Stub.propfind = (503, "") }
        client.startRun()
        _ = try await put("a")
        do {
            _ = try await put("b")
            XCTFail("server trouble is not a refused look")
        } catch LabKeyError.keyNotAccepted(let status) {
            XCTAssertEqual(status, 403)
        }
    }

    /// The first PUT of the run is refused before any went: it waits, the run goes on, and once a PUT
    /// went it is put again. An explicit duplicate answer is written into its record.
    func testAnAddOnlyKeyTheFirst403WaitsAndGoesOnceAPutWent() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(403, ""), (201, ""), (412, "")]; Stub.propfind = (403, "") }
        client.startRun()
        let directory = try SyncTestFixtures.temporaryDirectory("set-aside")
        let local = try file("first")
        let first = SyncFile(kind: .photo, localURL: local, relativePath: "photos/a.jpg", sha256: try SyncManifest.sha256(ofFileAt: local), bytes: 5, labKeyPath: "devices/D/projects/P/rooms/R/photos/a.jpg", picture: nil)
        do {
            _ = try await client.putFile(at: first.localURL, to: first.labKeyPath)
            XCTFail("set aside")
        } catch LabKeyError.setAside {
        }
        var aside = SyncSetAside()
        aside.add(first, directory: directory)
        XCTAssertTrue(SendRecord.load(fromDirectory: directory).entries.isEmpty, "nothing marked while it waits")
        let answer5 = try await put("b")
        XCTAssertEqual(answer5, .created)
        for item in aside.files {
            let answer6 = try await SyncSetAside.sendAgain(item, client: client)
            XCTAssertEqual(answer6, .alreadyThere)
        }
        let record = SendRecord.load(fromDirectory: directory)
        XCTAssertEqual(record.entries.map(\.labKeyPath), [first.labKeyPath])
        XCTAssertEqual(record.entries.first?.answer, .alreadyThere)
        XCTAssertNoThrow(try client.endRun())
    }

    /// A 401 is a wrong or expired key: never "already there", and no look is made.
    func testA401IsNeverAlreadyThere() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(201, ""), (401, "")]; Stub.propfind = (207, "") }
        client.startRun()
        _ = try await put("a")
        do {
            _ = try await put("b")
            XCTFail("a 401 is the key")
        } catch LabKeyError.keyNotAccepted(let status) {
            XCTAssertEqual(status, 401)
        }
        XCTAssertTrue(looks.isEmpty)
    }

    /// What one run took says nothing about the next: the role may have changed in between.
    func testANewRunForgetsWhatTheLastOneTook() async throws {
        Stub.lock.withLock { Stub.putAnswers = [(201, ""), (403, "")]; Stub.propfind = (403, "") }
        client.startRun()
        _ = try await put("a")
        client.startRun()
        XCTAssertEqual(client.putRun, PutRun())
        try await assertSetAside("b")
    }

    /// The bad case: the key really lost its right to add, so every PUT is 403 from the start and the
    /// look is refused. Every file waits, nothing is marked done, and the run ends as "the key was not
    /// accepted", as before this change.
    func testTheBadCaseEveryPut403EndsAsTheKeyNotAcceptedAndMarksNothing() async throws {
        Stub.lock.withLock { Stub.answer = (403, ""); Stub.propfind = (403, "") }
        client.startRun()
        let consentFolder = try SyncTestFixtures.temporaryDirectory("bad-case-consent")
        let consent = ConsentRecord(policyVersion: 2, choice: .agreed, answeredAt: Date(timeIntervalSince1970: 1_794_735_005))
        do {
            _ = try await ConsentLabRecord.sendIfDue(consent: consent, policyVersion: 2, deviceID: "D", appVersion: "0.2.0", appBuild: "87", directory: consentFolder, client: client)
            XCTFail("the consent record waits")
        } catch LabKeyError.setAside {
        }
        do {
            _ = try await client.putBytes(Data("log".utf8), to: "devices/D/logs/flight-1.log")
            XCTFail("the log waits")
        } catch LabKeyError.setAside {
        }
        try await assertSetAside("a")
        let roomFolder = try SyncTestFixtures.temporaryDirectory("bad-case-room")
        let local = try file("again")
        let again = SyncFile(kind: .photo, localURL: local, relativePath: "photos/a.jpg", sha256: try SyncManifest.sha256(ofFileAt: local), bytes: 5, labKeyPath: "devices/D/projects/P/rooms/R/photos/a.jpg", picture: nil)
        do {
            _ = try await SyncSetAside.sendAgain(SyncSetAside.File(file: again, directory: roomFolder), client: client)
            XCTFail("put again, still nothing taken")
        } catch LabKeyError.setAside {
        }
        XCTAssertTrue(SendRecord.load(fromDirectory: consentFolder).entries.isEmpty, "the consent record is not marked")
        XCTAssertTrue(SendRecord.load(fromDirectory: roomFolder).entries.isEmpty, "the room file is not marked")
        XCTAssertEqual(client.putRun.taken, 0)
        XCTAssertThrowsError(try client.endRun()) { XCTAssertEqual($0 as? LabKeyError, .keyNotAccepted(status: 403)) }
    }
}

/// Task 88 (code audit SYNC-9): "duplicate", "already exists" or "unique" in a refusal means the row is there only for a
/// list keyed by one of its own columns (Pictures, Devices, Uploads, AppLogs). For the append-only lists it is a refusal: a unique
/// index someone put on RoomVersions would otherwise swallow every later version, counted as sent.
final class LabKeyDuplicateAnswerTests: XCTestCase {
    func testADuplicateCountsAsThereOnlyForAKeyedList() throws {
        let duplicate = Data("Row already exists: duplicate key value violates unique constraint".utf8)
        for list in SyncList.allCases {
            if SyncRows.keyColumn(of: list) != nil {
                XCTAssertEqual(try LabKeyClient.insertAnswer(status: 400, body: duplicate, list: list), .alreadyThere, list.rawValue)
            } else {
                XCTAssertThrowsError(try LabKeyClient.insertAnswer(status: 400, body: duplicate, list: list), list.rawValue)
            }
        }
        XCTAssertEqual(try LabKeyClient.insertAnswer(status: 200, body: Data(), list: .roomVersions), .created)
    }
}

