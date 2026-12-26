import XCTest
@testable import PingVela
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        let status: Int
        let body: String
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer secret" {
            status = 401; body = #"{"error":"UNAUTHORIZED"}"#
        } else if path == "/v1/status" {
            status = 200; body = #"{"data":[{"source":"test","label":"ready","time":null}]}"#
        } else if path == "/v1/chats" {
            status = 200; body = #"{"data":{}}"#
        } else {
            status = 403; body = #"{"error":"READ_ONLY"}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class PingVelaTests: XCTestCase {
    func testHTTP() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = PingVela(transport: try HTTPTransport(baseURL: URL(string: "https://example.test")!,
                                                           token: "secret", configuration: config))
        let status = try await client.status()
        XCTAssertEqual(status.first?.label, "ready")
        do {
            _ = try await client.chats()
            XCTFail("Expected invalid response")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_RESPONSE")) }
        do {
            _ = try await client.send(key: "k", text: "hello")
            XCTFail("Expected HTTP error")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("READ_ONLY", status: 403)) }
    }

    func testExtendedOperations() async throws {
        let transport = LocalTransport { path, body in
            let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            switch path {
            case "v1/accounts/devices":
                return Data(#"[{"id":"d","name":"Phone","account":"a","writable":true,"expires":123}]"#.utf8)
            case "v1/accounts/issueDevice":
                guard obj?["writable"] as? Bool == true else { throw PingVelaError("BAD_TEST_INPUT") }
                return Data(#"{"id":"d","name":"Phone","account":"a","writable":true,"expires":123,"token":"secret"}"#.utf8)
            case "v1/accounts/revokeDevice":
                guard obj?["id"] as? String == "d" else { throw PingVelaError("BAD_TEST_INPUT") }
                return Data(#"{"ok":true}"#.utf8)
            case "v1/messages":
                guard obj?["fileKind"] as? String == "sticker" else { throw PingVelaError("BAD_TEST_INPUT") }
                return Data("[]".utf8)
            case "v1/send":
                return Data(#"{"note":"ok","id":"m","receipt":"submitted"}"#.utf8)
            case "v1/accounts/people":
                return Data(#"[{"id":"p","name":"N","channels":[{"account":"a","key":"k"}]}]"#.utf8)
            case "v1/enqueue":
                guard obj?["requestId"] as? String == "r", obj?["reply"] == nil else { throw PingVelaError("BAD_TEST_INPUT") }
                return Data(#"{"requestId":"r","key":"k","text":"hi","state":"queued","createdAt":1,"updatedAt":2}"#.utf8)
            case "v1/command":
                guard (obj?["request"] as? [String: Any])?["op"] as? String == "typing" else { throw PingVelaError("BAD_TEST_INPUT") }
                return Data(#"{"note":"ok"}"#.utf8)
            default: throw PingVelaError("BAD_TEST_INPUT")
            }
        }
        let api = PingVela(transport: transport)
        let devices = try await api.devices()
        XCTAssertEqual(devices.first?.id, "d")
        let issued = try await api.issueDevice(.init(name: "Phone", account: "a", writable: true, expires: 123))
        XCTAssertEqual(issued.token, "secret")
        let revoked = try await api.revokeDevice("d")
        XCTAssertTrue(revoked.ok)
        let filtered = try await api.messages(key: "k", fileKind: .sticker)
        XCTAssertTrue(filtered.isEmpty)
        let receipt = try await api.send(key: "k", text: "hi")
        XCTAssertEqual(receipt.receipt, .submitted)
        let people = try await api.people()
        XCTAssertEqual(people.first?.channels.first?.key, "k")
        let queued = try await api.enqueue(requestId: "r", key: "k", text: "hi")
        XCTAssertEqual(queued.state, .queued)
        let note = try await api.command(key: "k", request: .typing)
        XCTAssertEqual(note.note, "ok")
    }

    func testConfiguration() throws {
        for url in ["http://example.com", "https://user@example.com", "https://example.com/?x=1",
                    "https://example.com/#fragment"] {
            XCTAssertThrowsError(try HTTPTransport(baseURL: URL(string: url)!, token: "secret"))
        }
        XCTAssertNoThrow(try HTTPTransport(baseURL: URL(string: "http://127.0.0.1:8080")!, token: "secret"))
        XCTAssertThrowsError(try HTTPTransport(baseURL: URL(string: "https://example.com")!, token: "  "))
    }

    func testLocalScopedAndNullableInput() async throws {
        let id = UUID(uuidString: "12345678-1234-1234-1234-123456789abc")!
        let transport = LocalTransport { path, body in
            guard path == "v1/accounts/12345678-1234-1234-1234-123456789abc/markRead",
                  let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  obj["key"] as? String == "chat", obj["lastId"] is NSNull,
                  obj["remote"] as? Bool == true else { throw PingVelaError("BAD_TEST_INPUT") }
            return Data(#"{"ok":true}"#.utf8)
        }
        let result = try await PingVela(transport: transport).scoped(to: id)
            .markRead(key: "chat", lastId: nil, remote: true)
        XCTAssertTrue(result.ok)
    }

    func testAccountAuth() async throws {
        let transport = LocalTransport { path, body in
            guard path.hasSuffix("/auth"),
                  let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  obj["op"] as? String == "answer",
                  (obj["fields"] as? [String: String])?["code"] == "123" else {
                throw PingVelaError("BAD_TEST_INPUT")
            }
            return Data(#"{"wait":true,"step":"code"}"#.utf8)
        }
        let state = try await PingVela(transport: transport)
            .auth(account: UUID(), op: .answer, fields: ["code": "123"])
        XCTAssertEqual(state.wait, true)
        XCTAssertNil(state.codeLength)
        XCTAssertNil(state.retryAfterMs)
        XCTAssertNil(state.requestCountLeft)
        XCTAssertNil(state.resent)
    }

    func testMaxResendUsesCurrentChallenge() async throws {
        let transport = LocalTransport { path, body in
            guard path.hasSuffix("/auth"),
                  let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  obj["op"] as? String == "answer",
                  obj["fields"] as? [String: String] == ["resend": "true"] else {
                throw PingVelaError("BAD_TEST_INPUT")
            }
            return Data(#"{"step":"max-code","codeLength":6,"requestCountLeft":1,"retryAfterMs":90000,"resent":true}"#.utf8)
        }
        let state = try await PingVela(transport: transport)
            .auth(account: UUID(), op: .answer, fields: ["resend": "true"])
        XCTAssertEqual(state.step, "max-code")
        XCTAssertEqual(state.codeLength, 6)
        XCTAssertEqual(state.requestCountLeft, 1)
        XCTAssertEqual(state.retryAfterMs, 90_000)
        XCTAssertEqual(state.resent, true)
    }
}

extension PingVelaTests {
    func testGatewayInterop() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["PV_TEST_URL"], let token = env["PV_TEST_TOKEN"] else {
            throw XCTSkip("Run scripts/interop.mjs apple to start an ephemeral gateway")
        }
        let api = PingVela(transport: try HTTPTransport(baseURL: XCTUnwrap(URL(string: address)), token: token))
        let accounts = try await api.accounts()
        let id = try XCTUnwrap(UUID(uuidString: XCTUnwrap(accounts.first?.id)))
        let state = try await api.auth(account: id, op: .poll)
        XCTAssertEqual(state.step, "keys")
        let client = api.scoped(to: id)
        let chats = try await client.chats()
        let messages = try await client.messages(key: XCTUnwrap(chats.first?.key))
        XCTAssertEqual(messages.first?.body, "Привет 🌿")
        XCTAssertEqual(messages.first?.time, 1700000000000)
        print("PINGVELA_INTEROP_OK")
    }
}

extension PingVelaTests {
    func testChangesAndMediaOptions() async throws {
        let local = LocalTransport { path, body in
            let input = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            if path == "v1/changes" {
                guard input?["since"] as? String == "abc", input?["waitMs"] as? Int == 20000 else {
                    throw PingVelaError("BAD_TEST_INPUT")
                }
                return Data(#"{"cursor":"def","changed":true}"#.utf8)
            }
            guard path == "v1/upload", input?["kind"] as? String == "audio",
                  input?["duration"] as? Int == 12 else { throw PingVelaError("BAD_TEST_INPUT") }
            return Data(#"{"note":"sent"}"#.utf8)
        }
        let api = PingVela(transport: local)
        let changes = try await api.changes(since: "abc", waitMs: 20000)
        XCTAssertEqual(changes.cursor, "def")
        XCTAssertTrue(changes.changed)
        do {
            _ = try await api.changes(waitMs: 20001)
            XCTFail("Expected invalid wait")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_INPUT")) }
        let note = try await api.upload(key: "k", name: "audio.mp3", data: Data([1]), kind: .audio, duration: 12)
        XCTAssertEqual(note.note, "sent")
    }
}
