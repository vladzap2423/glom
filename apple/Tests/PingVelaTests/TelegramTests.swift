import XCTest
import PingVela
import PingVelaTelegram

private actor ScriptedTDClient: TDJSONClient {
    var queue: [Data] = []
    var methods: [String] = []
    var state = "authorizationStateWaitPhoneNumber"
    var stopped = false
    var failure: (String, Int64)?
    var failSend = false
    var mePhone = "+15551234567"
    func simulateError(_ value: String, status: Int64) { failure = (value, status) }
    func simulateFailure() { failSend = true }
    func setAuthState(_ value: String) { state = value }
    func setMePhone(_ value: String) { mePhone = value }
    func setNetworkState(_ value: String) throws {
        queue.append(try JSONEncoder().encode(TDValue.object([
            "@type": .string("updateConnectionState"), "state": .object(["@type": .string(value)])])))
    }
    var mediaPath: String = ""
    var uploads: [TDValue] = []
    var requests: [TDValue] = []
    func recordedRequests() -> [TDValue] { requests }
    init(mediaPath: String = "") { self.mediaPath = mediaPath }
    func recordedUploads() -> [TDValue] { uploads }
    func send(_ json: Data) async throws {
        let request = try JSONDecoder().decode(TDValue.self, from: json)
        let method = request["@type"].stringValue
        methods.append(method)
        requests.append(request)
        var response: [String: TDValue] = [:]
        if let (error, status) = failure {
            failure = nil
            queue.append(try JSONEncoder().encode(TDValue.object([
                "@type": .string("error"), "message": .string(error),
                "code": .integer(status), "@extra": request["@extra"]])))
            return
        }
        switch method {
        case "getAuthorizationState":
            response["@type"] = .string(state)
            if state == "authorizationStateWaitOtherDeviceConfirmation" {
                response["link"] = .string("tg://login?token=fixture")
            }
        case "requestQrCodeAuthentication": state = "authorizationStateWaitOtherDeviceConfirmation"
        case "setAuthenticationEmailAddress": state = "authorizationStateWaitEmailCode"
        case "checkAuthenticationEmailCode": state = "authorizationStateReady"
        case "setAuthenticationPhoneNumber": state = "authorizationStateWaitCode"
        case "checkAuthenticationCode": state = "authorizationStateWaitPassword"
        case "checkAuthenticationPassword": state = "authorizationStateReady"
        case "getChats": response["chat_ids"] = .array([.integer(42)])
        case "getUser":
            response["first_name"] = .string("Alice")
            response["last_name"] = .string("Example")
        case "getMe": response["phone_number"] = .string(mePhone)
        case "getMessage":
            response["content"] = .object(["@type": .string("messageVoiceNote"), "voice_note": .object([
                "voice": .object(["id": .integer(12), "size": .integer(8)])])])
        case "downloadFile":
            response["local"] = .object(["is_downloading_completed": .bool(true), "path": .string(mediaPath)])
        case "sendMessage":
            uploads.append(request["input_message_content"])
            response["id"] = .integer(99)
            response["chat_id"] = request["chat_id"]
            response["sending_state"] = .object(["@type": .string("messageSendingStatePending")])
        case "editMessageText":
            response["id"] = request["message_id"]
            response["chat_id"] = request["chat_id"]
        case "forwardMessages":
            response["messages"] = .array(request["message_ids"] == .array([.integer(8)]) ? [.null] : [
                .object(["id": .integer(100), "chat_id": request["chat_id"]])
            ])
        case "getChat":
            response["id"] = .integer(42)
            response["title"] = .string("Test chat")
            response["unread_count"] = .integer(1)
            response["photo"] = .object(["small": .object(["id": .integer(12), "size": .integer(8)])])
        case "getChatHistory":
            response["messages"] = .array([.object([
                "id": .integer(7), "chat_id": request["chat_id"], "date": .integer(100), "sender_id": .object(["user_id": .integer(9)]),
                "content": .object(["@type": .string("messageText"), "text": .object(["text": .string("Hello")])])
            ])])
        default: break
        }
        response["@extra"] = request["@extra"]
        queue.append(try JSONEncoder().encode(TDValue.object(response)))
        if method == "sendMessage" {
            queue.append(try JSONEncoder().encode(TDValue.object([
                "@type": .string(failSend ? "updateMessageSendFailed" : "updateMessageSendSucceeded"), "old_message_id": .integer(99)])))
        }
    }
    func receive() async throws -> Data? {
        while queue.isEmpty && !stopped && !Task.isCancelled {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        return queue.isEmpty ? nil : queue.removeFirst()
    }
    func close() async { stopped = true }
}

final class TelegramTests: XCTestCase {
    func testLocalHistoryAndSearchUseOnlyCachedPages() async throws {
        let td = ScriptedTDClient()
        let id = UUID()
        let transport = try fixture(td, id)
        let client = PingVela(transport: transport).scoped(to: id)
        let key = #"["Telegram","\#(id.uuidString.lowercased())","42"]"#
        let history = try await client.messages(key: key, localOnly: true)
        XCTAssertEqual(history.map(\.body), ["Hello"])
        let matches = try await client.messages(key: key, query: "ELL", localOnly: true)
        XCTAssertEqual(matches.map(\.id), ["7"])
        let older = try await client.messages(key: key, before: XCTUnwrap(history.first?.cursor), localOnly: true)
        XCTAssertTrue(older.isEmpty)
        let requests = await td.recordedRequests()
        XCTAssertEqual(requests.map { $0["from_message_id"] }, [.integer(0), .integer(0), .integer(7), .integer(7)])
        XCTAssertTrue(requests.allSatisfy {
            $0["@type"] == .string("getChatHistory") && $0["only_local"] == .bool(true)
        })
        await transport.close()
    }

    func testAccountPhoneOnlyForAuthorizedAccount() async throws {
        let id = UUID()
        let td = ScriptedTDClient()
        let transport = try fixture(td, id)
        let path = "/v1/accounts/\(id.uuidString.lowercased())/accountPhone"

        let unauthorized = try await transport.request(path: path, body: Data("{}".utf8))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: unauthorized) as? [String: String], [:])
        let unauthorizedRequests = await td.recordedRequests()
        XCTAssertFalse(unauthorizedRequests.contains { $0["@type"] == .string("getMe") })

        await td.setAuthState("authorizationStateReady")
        let authorized = try await transport.request(path: path, body: Data("{}".utf8))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: authorized) as? [String: String],
                       ["phone": "+15551234567"])
        let client = PingVela(transport: transport).scoped(to: id)
        await td.setMePhone("15551234567")
        let normalized = try await client.accountPhone()
        XCTAssertEqual(normalized, "+15551234567")
        await td.setMePhone("")
        let absent = try await client.accountPhone()
        XCTAssertNil(absent)
        await transport.close()
    }

    func testLocalAuthAndHistory() async throws {
        let td = ScriptedTDClient()
        let id = UUID()
        let local = TelegramTransport(client: td, configuration: try .init(account: id, apiID: 1,
            apiHash: "test", databaseEncryptionKey: Data(repeating: 1, count: 32), databaseDirectory: "/tmp/db", filesDirectory: "/tmp/files"))
        let client = PingVela(transport: local).scoped(to: id)
        let begin = try await client.auth(account: id, op: .begin)
        XCTAssertEqual(begin.step, "phone")
        let code = try await client.auth(account: id, op: .answer, fields: ["phone": "+123"])
        XCTAssertEqual(code.step, "code")
        let password = try await client.auth(account: id, op: .answer, fields: ["code": "123"])
        XCTAssertEqual(password.step, "password")
        let ready = try await client.auth(account: id, op: .answer, fields: ["password": "secret"])
        XCTAssertEqual(ready.step, "ready")
        let chats = try await client.chats()
        XCTAssertEqual(chats.first?.title, "Test chat")
        let messages = try await client.messages(key: XCTUnwrap(chats.first?.key))
        XCTAssertEqual(messages.first?.body, "Hello")
        XCTAssertEqual(messages.first?.time, 100000)
        XCTAssertEqual(messages.first?.author, "Alice Example")
        await local.close()
    }
}

extension TelegramTests {
    func testNativeTDLibWhenAvailable() async throws {
        guard let path = ProcessInfo.processInfo.environment["PINGVELA_TDLIB_PATH"] else {
            throw XCTSkip("Set PINGVELA_TDLIB_PATH to an installed TDLib library")
        }
        let native = try NativeTDJSONClient(libraryPath: path)
        let connection = TDConnection(client: native)
        let state = try await connection.call("getAuthorizationState")
        XCTAssertTrue(state["@type"].stringValue.hasPrefix("authorizationState"))
        await connection.close()
    }
}

extension TelegramTests {
    func testMediaRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("media.ogg")
        var bytes = Data("OggS".utf8)
        bytes.append(contentsOf: [0, 2])
        bytes.append(Data(repeating: 0, count: 20))
        bytes.append(contentsOf: [1, 19])
        bytes.append(Data("OpusHead".utf8))
        bytes.append(contentsOf: [1, 1])
        bytes.append(Data(repeating: 0, count: 9))
        try bytes.write(to: file)
        let td = ScriptedTDClient(mediaPath: file.path)
        let id = UUID()
        let local = TelegramTransport(client: td, configuration: try .init(account: id, apiID: 1,
            apiHash: "test", databaseEncryptionKey: Data(repeating: 1, count: 32),
            databaseDirectory: directory.path, filesDirectory: directory.path))
        let api = PingVela(transport: local).scoped(to: id)
        let chats = try await api.chats()
        let key = try XCTUnwrap(chats.first?.key)
        let avatar = try await api.avatar(key: key)
        let download = try await api.download(key: key, id: "7", index: 0)
        XCTAssertEqual(avatar.data, bytes)
        XCTAssertEqual(download.data, bytes)
        let original = try await api.changes()
        let unchanged = try await api.changes(since: original.cursor, waitMs: 10)
        XCTAssertFalse(unchanged.changed)
        async let changed = api.changes(since: original.cursor, waitMs: 1000)
        _ = try await api.upload(key: key, name: "voice.ogg", data: bytes, kind: .voice, duration: 3)
        let notified = try await changed
        XCTAssertTrue(notified.changed)
        let uploads = await td.recordedUploads()
        let content = try XCTUnwrap(uploads.first)
        XCTAssertEqual(content["@type"].stringValue, "inputMessageVoiceNote")
        XCTAssertEqual(content["voice_note"]["@type"].stringValue, "inputVoiceNote")
        XCTAssertEqual(content["voice_note"]["duration"], .integer(3))
        let path = content["voice_note"]["voice_note"]["path"].stringValue
        XCTAssertFalse(path.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        do {
            _ = try await api.upload(key: key, name: "../escape", data: bytes)
            XCTFail("Expected invalid filename")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_INPUT")) }
        await local.close()
    }
}

extension TelegramTests {
    func testLocalCommandsAndScopedDrafts() async throws {
        let td = ScriptedTDClient()
        let id = UUID()
        let local = TelegramTransport(client: td, configuration: try .init(account: id, apiID: 1,
            apiHash: "test", databaseEncryptionKey: Data(repeating: 1, count: 32),
            databaseDirectory: "/tmp/db", filesDirectory: "/tmp/files"))
        let api = PingVela(transport: local).scoped(to: id)
        let account = id.uuidString.lowercased()
        let key = "[\"Telegram\",\"\(account)\",\"42\"]"
        let target = "[\"Telegram\",\"\(account)\",\"-43\"]"
        let otherAccount = "[\"Telegram\",\"\(UUID().uuidString.lowercased())\",\"42\"]"

        let capabilities = try await api.capabilities(key: key)
        XCTAssertEqual(Set(capabilities), Set(["edit", "deleteMessage", "pin", "forward", "typing", "sendLocation", "sendContact"]))
        let previousDraft = try await api.draft(key: key)
        let savedDraft = try await api.saveDraft(key: key, text: "  Частный черновик  ")
        let loadedDraft = try await api.draft(key: key)
        let targetDraft = try await api.draft(key: target)
        let clearedDraft = try await api.saveDraft(key: key, text: "")
        XCTAssertEqual(previousDraft, "")
        XCTAssertEqual(savedDraft, "  Частный черновик  ")
        XCTAssertEqual(loadedDraft, savedDraft)
        XCTAssertEqual(targetDraft, "")
        XCTAssertEqual(clearedDraft, "")
        let beforeCommands = await td.recordedRequests()
        XCTAssertTrue(beforeCommands.isEmpty)

        for command: Command in [
            .edit(id: "7", text: "Updated"), .deleteMessage(id: "7"), .pin(id: "7"), .typing,
            .forward(id: "7", to: target), .sendLocation(latitude: 55.5, longitude: 0),
            .sendContact(name: "Анна", phone: "+123456789")
        ] {
            _ = try await api.command(key: key, request: command)
        }

        let messages = await td.recordedRequests()
        XCTAssertEqual(messages.map { $0["@type"].stringValue }, [
            "editMessageText", "deleteMessages", "pinChatMessage", "sendChatAction",
            "forwardMessages", "sendMessage", "sendMessage"
        ])
        XCTAssertEqual(messages[0]["input_message_content"]["text"]["text"], .string("Updated"))
        XCTAssertEqual(messages[1]["message_ids"], .array([.integer(7)]))
        XCTAssertEqual(messages[1]["revoke"], .bool(true))
        XCTAssertEqual(messages[2]["disable_notification"], .bool(true))
        XCTAssertEqual(messages[3]["action"]["@type"], .string("chatActionTyping"))
        XCTAssertEqual(messages[4]["from_chat_id"], .integer(42))
        XCTAssertEqual(messages[4]["chat_id"], .integer(-43))
        XCTAssertEqual(messages[5]["input_message_content"]["location"]["latitude"], .number(55.5))
        XCTAssertEqual(messages[6]["input_message_content"]["contact"]["first_name"], .string("Анна"))

        for (chat, command): (String, Command) in [
            (otherAccount, .typing),
            (key, .forward(id: "7", to: otherAccount)),
            (key, .pin(id: "9007199254740992")),
            (key, .sendLocation(latitude: 91, longitude: 0)),
            (key, .sendContact(name: "Анна", phone: "++123"))
        ] {
            do {
                _ = try await api.command(key: chat, request: command)
                XCTFail("Expected invalid input")
            } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_INPUT")) }
        }
        do {
            _ = try await api.draft(key: otherAccount)
            XCTFail("Expected account-scoped draft")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_INPUT")) }
        do {
            _ = try await api.upload(key: key, name: "sticker.webp", data: Data([1]), kind: .sticker)
            XCTFail("Expected unsupported upload kind")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_INPUT")) }

        let afterValidation = await td.recordedRequests()
        XCTAssertEqual(afterValidation, messages)

        do {
            _ = try await api.command(key: key, request: .forward(id: "8", to: target))
            XCTFail("Expected TDLib forwarding failure")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("SEND_FAILED")) }
        await local.close()
    }
}

extension TelegramTests {
    private func fixture(_ td: ScriptedTDClient, _ id: UUID) throws -> TelegramTransport {
        TelegramTransport(client: td, configuration: try .init(account: id, apiID: 1, apiHash: "test",
            databaseEncryptionKey: Data(repeating: 1, count: 32), databaseDirectory: "/tmp/db",
            filesDirectory: "/tmp/files"))
    }

    func testQRAndEmailChallenges() async throws {
        let id = UUID()
        let td = ScriptedTDClient()
        let transport = try fixture(td, id)
        let client = PingVela(transport: transport).scoped(to: id)
        let qr = try await client.auth(account: id, op: .begin, fields: ["method": "qr"])
        XCTAssertEqual(qr.step, "qr")
        XCTAssertEqual(qr.qr, "tg://login?token=fixture")
        XCTAssertEqual(qr.wait, true)
        await td.setAuthState("authorizationStateWaitEmailAddress")
        let email = try await client.auth(account: id, op: .poll)
        XCTAssertEqual(email.step, "email")
        let code = try await client.auth(account: id, op: .answer, fields: ["email": "test@example.invalid"])
        XCTAssertEqual(code.step, "emailCode")
        let ready = try await client.auth(account: id, op: .answer, fields: ["code": "123"])
        XCTAssertEqual(ready.step, "ready")
        let history = await td.recordedRequests()
        XCTAssertEqual(history.first { $0["@type"] == .string("checkAuthenticationEmailCode") }?["code"]["code"], .string("123"))
        await transport.close()
    }

    func testProviderErrorsAreSanitized() async throws {
        let id = UUID()
        let td = ScriptedTDClient()
        let transport = try fixture(td, id)
        let client = PingVela(transport: transport).scoped(to: id)
        for (raw, code, expected) in [
            ("API_ID_INVALID", 400, "TELEGRAM_API_INVALID"),
            ("PHONE_NUMBER_INVALID", 400, "TELEGRAM_PHONE_INVALID"),
            ("PHONE_CODE_INVALID", 400, "TELEGRAM_CODE_INVALID"),
            ("PASSWORD_HASH_INVALID", 400, "TELEGRAM_PASSWORD_INVALID"),
            ("rate limited", 429, "TELEGRAM_LIMIT"),
            ("opaque private provider data", 400, "TD_ERROR")
        ] {
            await td.simulateError(raw, status: Int64(code))
            do {
                _ = try await client.auth(account: id, op: .poll)
                XCTFail("Expected a sanitized error")
            } catch let error as PingVelaError {
                XCTAssertEqual(error, PingVelaError(expected, status: code))
            }
        }
        await td.setAuthState("authorizationStateWaitRegistration")
        do {
            _ = try await client.auth(account: id, op: .poll)
            XCTFail("Unexpected registration support")
        } catch let error as PingVelaError { XCTAssertEqual(error.code, "TELEGRAM_AUTH_UNSUPPORTED") }
        await transport.close()
    }

    func testConnectivityAndAcknowledgedSend() async throws {
        let id = UUID()
        let td = ScriptedTDClient()
        let transport = try fixture(td, id)
        let client = PingVela(transport: transport).scoped(to: id)
        let old = try await client.changes()
        try await td.setNetworkState("connectionStateReady")
        let update = try await client.changes(since: old.cursor, waitMs: 1000)
        XCTAssertTrue(update.changed)
        let status = try await client.status()
        XCTAssertEqual(status.first?.connected, true)
        let chats = try await client.chats()
        let key = try XCTUnwrap(chats.first?.key)
        let sent = try await client.send(key: key, text: "sample")
        XCTAssertEqual(sent.receipt, .accepted)
        await td.simulateFailure()
        do {
            _ = try await client.send(key: key, text: "sample")
            XCTFail("Failed submission must not be accepted")
        } catch let error as PingVelaError { XCTAssertEqual(error.code, "SEND_FAILED") }
        await transport.close()
    }
}
