import Foundation
import PingVela

public struct TelegramConfiguration: Sendable {
    public let account: UUID
    public let apiID: Int
    public let apiHash: String
    public let databaseEncryptionKey: Data
    public let databaseDirectory: String
    public let filesDirectory: String
    public init(account: UUID, apiID: Int, apiHash: String, databaseEncryptionKey: Data, databaseDirectory: String, filesDirectory: String) throws {
        guard apiID > 0, !apiHash.isEmpty, databaseEncryptionKey.count == 32,
              !databaseDirectory.isEmpty, !filesDirectory.isEmpty else { throw PingVelaError("INVALID_CONFIG") }
        self.databaseEncryptionKey = databaseEncryptionKey
        self.account = account; self.apiID = apiID; self.apiHash = apiHash
        self.databaseDirectory = databaseDirectory; self.filesDirectory = filesDirectory
    }
}

/// A single independent Telegram account backed by TDLib on the device.
public actor TelegramTransport: PingVelaTransport {
    private let connection: TDConnection
    private let config: TelegramConfiguration
    private var titles: [Int64: String] = [:]
    private var names: [String: String] = [:]
    private var read: [String: String] = [:]
    private var drafts: [Int64: String] = [:]
    private static let commandNames = ["edit", "deleteMessage", "pin", "forward", "typing", "sendLocation", "sendContact"]
    private static let maxTDIdentifier: Int64 = 9_007_199_254_740_991
    public init(client: any TDJSONClient, configuration: TelegramConfiguration) {
        connection = TDConnection(client: client)
        config = configuration
    }
    private var account: String { config.account.uuidString.lowercased() }
    private func key(_ id: Int64) -> String {
        let values = ["Telegram", account, String(id)]
        let data = try! JSONSerialization.data(withJSONObject: values, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
    private func chatID(_ key: String) throws -> Int64 {
        guard let values = try? JSONDecoder().decode([String].self, from: Data(key.utf8)),
              values.count == 3, values[0] == "Telegram", values[1] == account,
              let id = Int64(values[2]), id != 0,
              (-Self.maxTDIdentifier...Self.maxTDIdentifier).contains(id), self.key(id) == key else { throw PingVelaError("INVALID_INPUT") }
        return id
    }
    private func call(_ method: String, _ fields: [String: TDValue] = [:]) async throws -> TDValue {
        try await connection.call(method, fields)
    }
    private func s(_ x: String) -> TDValue { .string(x) }
    private func n(_ x: Int64) -> TDValue { .integer(x) }
    private func text(_ content: TDValue) -> String {
        let txt = content["text"]["text"].stringValue
        if !txt.isEmpty { return txt }
        for kind in ["caption", "title"] {
            let v = content[kind]
            if !v["text"].stringValue.isEmpty { return v["text"].stringValue }
            if !v.stringValue.isEmpty { return v.stringValue }
        }
        return ""
    }
    private func senderKey(_ m: TDValue) -> String {
        let sender = m["sender_id"]
        if sender["user_id"].int != 0 { return "u:" + String(sender["user_id"].int) }
        if sender["chat_id"].int != 0 { return "c:" + String(sender["chat_id"].int) }
        return ""
    }
    private func author(_ m: TDValue) -> String {
        if m["is_outgoing"] == .bool(true) { return "Вы" }
        let key = senderKey(m)
        return names[key] ?? (key.isEmpty ? "Telegram" : "Участник · " + String(key.suffix(4)))
    }
    private func resolveAuthors(_ messages: [TDValue]) async {
        let keys = Array(Set(messages.map(senderKey).filter { !$0.isEmpty && names[$0] == nil }))
        let connection = self.connection
        for start in stride(from: 0, to: keys.count, by: 32) {
            let batch = keys[start..<min(start + 32, keys.count)]
            let results = await withTaskGroup(of: (String, String).self, returning: [(String, String)].self) { group in
                for key in batch {
                    group.addTask {
                        guard let id = Int64(key.dropFirst(2)) else { return (key, "") }
                        do {
                            let user = key.hasPrefix("u:")
                            let result = try await connection.call(user ? "getUser" : "getChat",
                                [user ? "user_id" : "chat_id": .integer(id)])
                            let name = user
                                ? [result["first_name"].stringValue, result["last_name"].stringValue]
                                    .filter { !$0.isEmpty }.joined(separator: " ")
                                : result["title"].stringValue
                            return (key, name)
                        } catch { return (key, "") }
                    }
                }
                var results: [(String, String)] = []
                for await result in group { results.append(result) }
                return results
            }
            if names.count + results.count > 2048 { names.removeAll() }
            for (key, name) in results where !name.isEmpty { names[key] = name }
        }
    }
    private func message(_ m: TDValue, chat: Int64) -> [String: Any] {
        let id = m["id"].int
        let date = m["date"].int * 1000
        let reply = m["reply_to"]["message_id"].int
        let content = m["content"]
        let type = content["@type"].stringValue
        let kinds = ["messagePhoto": "photo", "messageDocument": "document", "messageAudio": "audio",
                     "messageVoiceNote": "voice", "messageVideo": "video", "messageSticker": "sticker", "messageAnimation": "video"]
        var files: [[String: Any]] = []
        if let kind = kinds[type] {
            let item = content[type == "messageAnimation" ? "animation" : kind == "voice" ? "voice_note" : kind]
            let sizes = item["sizes"].array
            let file = type == "messageAnimation" ? item["animation"] : kind == "photo" ? (sizes.last?["photo"] ?? .null) :
                item[["voice": "voice", "video": "video", "audio": "audio", "document": "document",
                      "sticker": "sticker"][kind] ?? ""]
            let size = file["size"].int
            var attachment: [String: Any] = ["index": 0, "kind": kind, "name": item["file_name"].stringValue,
                          "size": size > 0 ? size as Any : NSNull(), "duration": item["duration"].int]
            let mime = item["mime_type"].stringValue
            if !mime.isEmpty { attachment["mimeType"] = mime }
            files.append(attachment)
        }
        let reactions: [[String: Any]] = m["interaction_info"]["reactions"]["reactions"].array.compactMap { r in
            let emoji = r["type"]["emoji"].stringValue
            return emoji.isEmpty ? nil : ["emoji": emoji, "count": r["total_count"].int]
        }
        return ["key": key(chat), "id": String(id), "time": date, "author": author(m),
                "body": text(content), "cursor": ["t": date, "row": id],
                "files": files, "reply": reply == 0 ? NSNull() as Any : String(reply),
                "reactions": reactions, "forwarded": !m["forward_info"]["@type"].stringValue.isEmpty]
    }
    // TDLib's search and author lookups can contact Telegram. Scan only cached
    // history, with a fixed budget even for a query that never matches.
    private func localMessages(chat: Int64, before: Int64, limit: Int64, query: String) async throws -> [[String: Any]] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var cursor = before
        var rows: [[String: Any]] = []
        for _ in 0..<(term.isEmpty ? 1 : 20) {
            try Task.checkCancellation()
            let count = term.isEmpty ? min(100, limit + (cursor == 0 ? 0 : 1)) : 100
            let page = try await call("getChatHistory", ["chat_id": n(chat), "from_message_id": n(cursor),
                "offset": n(0), "limit": n(count), "only_local": .bool(true)])
            let previous = cursor
            for item in page["messages"].array {
                let id = item["id"].int
                // The from_message_id boundary is inclusive. Require strict progress.
                guard item["chat_id"].int == chat, id > 0, cursor == 0 || id < cursor else { continue }
                cursor = id
                if term.isEmpty || text(item["content"]).localizedCaseInsensitiveContains(term) {
                    rows.append(message(item, chat: chat))
                    if rows.count == Int(limit) { return rows }
                }
            }
            if cursor == previous { break }
        }
        return rows
    }

    private let maxBytes = 24 * 1024 * 1024

    private func mediaFile(_ content: TDValue) -> TDValue {
        switch content["@type"].stringValue {
        case "messagePhoto": return content["photo"]["sizes"].array.last?["photo"] ?? .null
        case "messageDocument": return content["document"]["document"]
        case "messageAudio": return content["audio"]["audio"]
        case "messageVoiceNote": return content["voice_note"]["voice"]
        case "messageVideo": return content["video"]["video"]
        case "messageAnimation": return content["animation"]["animation"]
        case "messageSticker": return content["sticker"]["sticker"]
        default: return .null
        }
    }
    private func downloadFile(_ file: TDValue) async throws -> String {
        let id = file["id"].int
        guard id > 0 else { throw PingVelaError("NOT_FOUND") }
        let size = max(file["size"].int, file["expected_size"].int)
        guard size <= maxBytes else { throw PingVelaError("TOO_LARGE") }
        let result = try await call("downloadFile", ["file_id": n(id), "priority": n(32),
            "offset": n(0), "limit": n(Int64(maxBytes + 1)), "synchronous": .bool(true)])
        let local = result["local"]
        guard local["is_downloading_completed"] == .bool(true), !local["path"].stringValue.isEmpty
            else { throw PingVelaError("DOWNLOAD_FAILED") }
        let root = URL(fileURLWithPath: config.filesDirectory).standardizedFileURL.resolvingSymlinksInPath()
        let url = URL(fileURLWithPath: local["path"].stringValue).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path + "/") else { throw PingVelaError("INVALID_PATH") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while bytes.count <= maxBytes {
            let chunk = try handle.read(upToCount: min(64 * 1024, maxBytes + 1 - bytes.count)) ?? Data()
            if chunk.isEmpty { break }
            bytes.append(chunk)
        }
        guard bytes.count <= maxBytes else { throw PingVelaError("TOO_LARGE") }
        return bytes.base64EncodedString()
    }

    private func upload(_ input: TDValue) async throws -> [String: String] {
        let id = try chatID(input["key"].stringValue)
        let name = input["name"].stringValue
        guard input["base64"].stringValue.utf8.count <= ((maxBytes + 2) / 3) * 4 else {
            throw PingVelaError("TOO_LARGE")
        }
        let forbidden = CharacterSet(charactersIn: "/\\:<>\"|?*").union(.controlCharacters)
        guard !name.isEmpty, name.utf8.count <= 240, name.utf16.count <= 160,
              name.rangeOfCharacter(from: forbidden) == nil,
              !name.hasPrefix("."), !name.hasPrefix(" "), !name.hasSuffix("."), !name.hasSuffix(" "),
              name.range(of: #"^(?i:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)"#,
                         options: .regularExpression) == nil,
              let bytes = Data(base64Encoded: input["base64"].stringValue), !bytes.isEmpty,
              bytes.count <= maxBytes else { throw PingVelaError("INVALID_INPUT") }
        let kind = input["kind"].stringValue.isEmpty ? "document" : input["kind"].stringValue
        guard ["photo", "audio", "voice", "document", "video"].contains(kind),
              input["duration"].int >= 0, input["duration"].int <= 86400,
              input["caption"].stringValue.utf16.count <= 1024 else { throw PingVelaError("INVALID_INPUT") }
        if kind == "voice" {
            guard input["duration"].int > 0, bytes.count >= 47, bytes.starts(with: Data("OggS".utf8)),
                  bytes[4] == 0, bytes[5] & 2 != 0, bytes[26] > 0, bytes[27] >= 19
                else { throw PingVelaError("INVALID_INPUT") }
            let start = 27 + Int(bytes[26])
            guard bytes.count >= start + 19, bytes.dropFirst(start).starts(with: Data("OpusHead".utf8)),
                  bytes[start + 9] == 1 else { throw PingVelaError("INVALID_INPUT") }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pingvela-" + UUID().uuidString,
                                                                                        isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                 attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(name)
        var safeToRemove = true
        defer { if safeToRemove { try? FileManager.default.removeItem(at: directory) } }
        try bytes.write(to: file, options: [.withoutOverwriting])
        let local: TDValue = .object(["@type": s("inputFileLocal"), "path": s(file.path)])
        let caption: TDValue = .object(["@type": s("formattedText"), "text": input["caption"].stringValue.isEmpty
            ? s("") : input["caption"], "entities": .array([])])
        let type = ["photo": "inputMessagePhoto", "audio": "inputMessageAudio", "voice": "inputMessageVoiceNote",
                    "document": "inputMessageDocument", "video": "inputMessageVideo"][kind]!
        let innerType = ["photo": "inputPhoto", "audio": "inputAudio", "voice": "inputVoiceNote",
                         "document": "inputDocument", "video": "inputVideo"][kind]!
        let fileKey = kind == "voice" ? "voice_note" : kind
        var media: [String: TDValue] = ["@type": s(innerType), fileKey: local]
        if ["audio", "voice", "video"].contains(kind) { media["duration"] = n(input["duration"].int) }
        if kind == "voice" { media["waveform"] = s("") }
        if kind == "video" { media["supports_streaming"] = .bool(true) }
        if kind == "document" { media["disable_content_type_detection"] = .bool(true) }
        let content: [String: TDValue] = ["@type": s(type), fileKey: .object(media), "caption": caption]
        var fields: [String: TDValue] = ["chat_id": n(id), "input_message_content": .object(content)]
        if input["reply"] != .null {
            guard let reply = Int64(input["reply"].stringValue), reply > 0 else { throw PingVelaError("INVALID_INPUT") }
            fields["reply_to"] = .object(["@type": s("inputMessageReplyToMessage"), "message_id": n(reply)])
        }
        // Once submitted, TDLib may still be reading the file even if the request times out.
        safeToRemove = false
        let sent = try await call("sendMessage", fields)
        let state = sent["sending_state"]["@type"].stringValue
        if state == "messageSendingStateFailed" { safeToRemove = true; throw PingVelaError("SEND_FAILED") }
        if state == "messageSendingStatePending" {
            guard let success = await connection.waitForSend(sent["id"].int) else {
                throw PingVelaError("SEND_UNCONFIRMED")
            }
            if !success { safeToRemove = true; throw PingVelaError("SEND_FAILED") }
        }
        safeToRemove = true
        return ["note": "Sent", "receipt": "accepted"]
    }
    private func auth(_ input: TDValue) async throws -> [String: Any] {
        let op = input["op"].stringValue
        let fields = input["fields"]
        var state = try await call("getAuthorizationState")
        if state["@type"].stringValue == "authorizationStateWaitTdlibParameters" {
            _ = try await call("setTdlibParameters", [
                "database_directory": s(config.databaseDirectory), "files_directory": s(config.filesDirectory),
                "database_encryption_key": s(config.databaseEncryptionKey.base64EncodedString()),
                "use_file_database": .bool(true), "use_chat_info_database": .bool(true),
                "use_message_database": .bool(true), "use_secret_chats": .bool(false),
                "api_id": n(Int64(config.apiID)), "api_hash": s(config.apiHash),
                "system_language_code": s("en"), "device_model": s("Apple"),
                "system_version": s(ProcessInfo.processInfo.operatingSystemVersionString),
                "application_version": s("1.0")
            ])
            state = try await call("getAuthorizationState")
        }
        if op == "forget" {
            _ = try await call("logOut")
            drafts.removeAll()
            return ["wait": true]
        }
        if op == "answer" || op == "begin" {
            let type = state["@type"].stringValue
            if !fields["phone"].stringValue.isEmpty && type == "authorizationStateWaitPhoneNumber" {
                _ = try await call("setAuthenticationPhoneNumber", ["phone_number": fields["phone"], "settings": .null])
            } else if (fields["qr"].stringValue == "true" || fields["method"].stringValue == "qr") && type == "authorizationStateWaitPhoneNumber" {
                _ = try await call("requestQrCodeAuthentication", ["other_user_ids": .array([])])
            } else if !fields["code"].stringValue.isEmpty && type == "authorizationStateWaitCode" {
                _ = try await call("checkAuthenticationCode", ["code": fields["code"]])
            } else if !fields["email"].stringValue.isEmpty && type == "authorizationStateWaitEmailAddress" {
                _ = try await call("setAuthenticationEmailAddress", ["email_address": fields["email"]])
            } else if !fields["code"].stringValue.isEmpty && type == "authorizationStateWaitEmailCode" {
                _ = try await call("checkAuthenticationEmailCode", ["code": .object([
                    "@type": s("emailAddressAuthenticationCode"), "code": fields["code"]])])
            } else if !fields["password"].stringValue.isEmpty && type == "authorizationStateWaitPassword" {
                _ = try await call("checkAuthenticationPassword", ["password": fields["password"]])
            }
            state = try await call("getAuthorizationState")
        }
        switch state["@type"].stringValue {
        case "authorizationStateReady": return ["step": "ready", "wait": false]
        case "authorizationStateWaitPhoneNumber":
            return ["step": "phone", "canQr": true, "fields": [["id": "phone", "label": "Phone number"]]]
        case "authorizationStateWaitCode":
            return ["step": "code", "fields": [["id": "code", "label": "Code"]]]
        case "authorizationStateWaitEmailAddress":
            return ["step": "email", "fields": [["id": "email", "label": "Email address"]]]
        case "authorizationStateWaitEmailCode":
            return ["step": "emailCode", "fields": [["id": "code", "label": "Email code"]]]
        case "authorizationStateWaitPassword":
            return ["step": "password", "fields": [["id": "password", "label": "Password"]]]
        case "authorizationStateWaitOtherDeviceConfirmation":
            return ["step": "qr", "wait": true, "qr": state["link"].stringValue]
        case "authorizationStateLoggingOut", "authorizationStateClosing", "authorizationStateClosed":
            throw PingVelaError("CLOSED")
        default: throw PingVelaError("TELEGRAM_AUTH_UNSUPPORTED")
        }
    }
    private func loadChats(limit: Int, skip: Int = 0) async throws -> [[String: Any]] {
        let list: TDValue = .object(["@type": s("chatListMain")])
        var result = try await call("getChats", ["chat_list": list, "limit": n(Int64(limit))])
        while result["chat_ids"].array.count < limit {
            do {
                _ = try await call("loadChats", ["chat_list": list, "limit": n(250)])
            } catch let error as PingVelaError where error.status == 404 { break }
            let updated = try await call("getChats", ["chat_list": list, "limit": n(Int64(limit))])
            if updated["chat_ids"].array.count <= result["chat_ids"].array.count { break }
            result = updated
        }
        let ids = Array(result["chat_ids"].array.dropFirst(skip))
        let connection = self.connection
        var fetched: [TDValue] = []
        for start in stride(from: 0, to: ids.count, by: 32) {
            let batch = Array(ids[start..<min(start + 32, ids.count)])
            let values = try await withThrowingTaskGroup(of: (Int, TDValue).self, returning: [TDValue].self) { group in
                for (index, id) in batch.enumerated() {
                    group.addTask { (index, try await connection.call("getChat", ["chat_id": id])) }
                }
                var ordered = [(Int, TDValue)]()
                for try await value in group { ordered.append(value) }
                return ordered.sorted { $0.0 < $1.0 }.map { $0.1 }
            }
            fetched.append(contentsOf: values)
        }
        var chats: [[String: Any]] = []
        for chat in fetched {
            let cid = chat["id"].int
            let title = chat["title"].stringValue
            titles[cid] = title
            let last = chat["last_message"]
            let lastID = last["id"].int
            let k = key(cid)
            chats.append(["key": k, "source": "Telegram", "account": account, "id": String(cid),
                          "title": title, "nickname": NSNull(), "unread": read[k] == String(lastID) ? 0 : chat["unread_count"].int,
                          "hasGap": false, "lastId": lastID == 0 ? NSNull() as Any : String(lastID),
                          "lastTime": lastID == 0 ? NSNull() as Any : last["date"].int * 1000,
                          "preview": lastID == 0 ? NSNull() as Any : text(last["content"])])
        }
        return chats
    }
    private func commandMessageID(_ input: TDValue) throws -> TDValue {
        let value = input["id"].stringValue
        guard let id = Int64(value), (1...Self.maxTDIdentifier).contains(id), value == String(id)
            else { throw PingVelaError("INVALID_INPUT") }
        return n(id)
    }
    private func coordinate(_ value: TDValue, limit: Double) throws -> TDValue {
        let number: Double
        switch value {
        case .integer(let value): number = Double(value)
        case .number(let value): number = value
        default: throw PingVelaError("INVALID_INPUT")
        }
        guard (-limit...limit).contains(number) else { throw PingVelaError("INVALID_INPUT") }
        return .number(number)
    }
    private func confirmCommandSend(_ message: TDValue, chat: Int64) async throws {
        let id = message["id"].int
        guard id > 0, message["chat_id"].int == chat else { throw PingVelaError("SEND_FAILED") }
        switch message["sending_state"]["@type"].stringValue {
        case "messageSendingStatePending":
            guard let sent = await connection.waitForSend(id) else { throw PingVelaError("SEND_UNCONFIRMED") }
            guard sent else { throw PingVelaError("SEND_FAILED") }
        case "messageSendingStateFailed": throw PingVelaError("SEND_FAILED")
        default: break
        }
    }
    private func command(_ input: TDValue) async throws -> [String: String] {
        let chat = try chatID(input["key"].stringValue)
        let request = input["request"]
        let fields = ["chat_id": n(chat)]
        let method: String
        var commandFields = fields
        switch request["op"].stringValue {
        case "edit":
            let id = try commandMessageID(request)
            let body = request["text"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, body.utf16.count <= 4000 else { throw PingVelaError("INVALID_INPUT") }
            let edited = try await call("editMessageText", ["chat_id": n(chat), "message_id": id,
                "input_message_content": .object(["@type": s("inputMessageText"), "text": .object([
                    "@type": s("formattedText"), "text": s(body), "entities": .array([])])])])
            guard edited["id"] == id, edited["chat_id"].int == chat else { throw PingVelaError("EDIT_FAILED") }
            return ["note": "Edited"]
        case "deleteMessage":
            method = "deleteMessages"
            commandFields["message_ids"] = .array([try commandMessageID(request)])
            commandFields["revoke"] = .bool(true)
        case "pin":
            method = "pinChatMessage"
            commandFields["message_id"] = try commandMessageID(request)
            commandFields["disable_notification"] = .bool(true)
            commandFields["only_for_self"] = .bool(false)
        case "typing":
            method = "sendChatAction"
            commandFields["action"] = .object(["@type": s("chatActionTyping")])
        case "forward":
            let destination = try chatID(request["to"].stringValue)
            let result = try await call("forwardMessages", ["chat_id": n(destination), "from_chat_id": n(chat),
                "message_ids": .array([try commandMessageID(request)])])
            let messages = result["messages"].array
            guard messages.count == 1, let message = messages.first else { throw PingVelaError("SEND_FAILED") }
            try await confirmCommandSend(message, chat: destination)
            return ["note": "Forwarded"]
        case "sendLocation", "sendContact":
            let content: TDValue
            if request["op"].stringValue == "sendLocation" {
                let latitude = try coordinate(request["latitude"], limit: 90)
                let longitude = try coordinate(request["longitude"], limit: 180)
                content = .object(["@type": s("inputMessageLocation"), "location": .object([
                    "@type": s("location"), "latitude": latitude, "longitude": longitude])])
            } else {
                let name = request["name"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let phone = request["phone"].stringValue
                guard !name.isEmpty, name.utf16.count <= 128,
                      phone.range(of: #"\A\+?[0-9]{3,15}\z"#, options: .regularExpression) != nil
                    else { throw PingVelaError("INVALID_INPUT") }
                content = .object(["@type": s("inputMessageContact"), "contact": .object([
                    "@type": s("contact"), "first_name": s(name), "phone_number": s(phone)])])
            }
            let sent = try await call("sendMessage", ["chat_id": n(chat), "input_message_content": content])
            try await confirmCommandSend(sent, chat: chat)
            return ["note": "Sent"]
        default:
            throw PingVelaError("UNSUPPORTED")
        }
        _ = try await call(method, commandFields)
        return ["note": "Done"]
    }

    public func request(path: String, body: Data) async throws -> Data {
        let input = try JSONDecoder().decode(TDValue.self, from: body)
        let parts = path.split(separator: "/").map(String.init)
        guard parts.first == "v1" else { throw PingVelaError("NOT_FOUND") }
        let op: String
        if parts.count == 2 { op = parts[1] }
        else if parts.count == 3 && parts[1] == "accounts" {
            if parts[2] == "list" { return try encode([["id": account, "source": "Telegram"]]) }
            throw PingVelaError("UNSUPPORTED")
        } else if parts.count == 4 && parts[1] == "accounts" && parts[2].lowercased() == account {
            op = parts[3]
        } else { throw PingVelaError("NOT_FOUND") }
        switch op {
        case "auth": return try encode(await auth(input))
        case "accountPhone":
            let state = try await call("getAuthorizationState")
            guard state["@type"].stringValue == "authorizationStateReady" else {
                return try encode([String: String]())
            }
            let me = try await call("getMe")
            let phone = me["phone_number"].stringValue
            return try encode(phone.isEmpty ? [String: String]() : ["phone": phone])
        case "status":
            let state = await connection.networkState
            let label: String
            switch state {
            case "connectionStateReady": label = "Подключено"
            case "connectionStateWaitingForNetwork": label = "Нет связи · ждём сеть"
            case "connectionStateUpdating": label = "Обновляем чаты…"
            default: label = "Подключаемся к Telegram…"
            }
            return try encode([["source": "Telegram", "label": label, "time": NSNull(),
                                "connected": state == "connectionStateReady" || state == "connectionStateUpdating"] as [String: Any]])
        case "chats":
            if input["keys"] != .null { throw PingVelaError("UNSUPPORTED_OPTION") }
            let offset = max(0, Int(input["offset"].int))
            let take = input["take"].int == 0 ? 100 : max(1, min(250, Int(input["take"].int)))
            guard offset <= Int(Int32.max) - take else { throw PingVelaError("INVALID_INPUT") }
            let requested = offset + take
            let hasFilter = input["unread"] == .bool(true) || !input["query"].stringValue.isEmpty
            var chats = try await loadChats(limit: requested, skip: hasFilter ? 0 : offset)
            if !input["source"].stringValue.isEmpty && input["source"].stringValue != "Telegram" { chats = [] }
            if input["unread"] == .bool(true) { chats = chats.filter { ($0["unread"] as? Int64 ?? 0) > 0 } }
            let query = input["query"].stringValue
            if !query.isEmpty { chats = chats.filter { ($0["title"] as? String ?? "").localizedCaseInsensitiveContains(query) } }
            return try encode(Array(chats.dropFirst(hasFilter ? offset : 0).prefix(take)))
        case "messages":
            if input["fileKind"] != .null { throw PingVelaError("UNSUPPORTED_OPTION") }
            let id = try chatID(input["key"].stringValue)
            let before = input["before"]["row"].int
            let limit = input["take"].int == 0 ? 60 : max(1, min(100, input["take"].int))
            let query = input["query"].stringValue
            if input["localOnly"] == .bool(true) {
                guard input["after"] == .null else { throw PingVelaError("UNSUPPORTED_OPTION") }
                return try encode(await localMessages(chat: id, before: before, limit: limit, query: query))
            }
            let count = before == 0 ? limit : min(100, limit + 1)
            let result: TDValue
            if !query.isEmpty {
                result = try await call("searchChatMessages", ["chat_id": n(id), "query": s(query),
                    "from_message_id": n(before), "offset": n(0), "limit": n(count)])
            } else {
                result = try await call("getChatHistory", ["chat_id": n(id), "from_message_id": n(before),
                    "offset": n(0), "limit": n(count), "only_local": .bool(false)])
            }
            var messages = result["messages"].array
            if before != 0 { messages = messages.filter { $0["id"].int != before } }
            messages = Array(messages.prefix(Int(limit)))
            await resolveAuthors(messages)
            return try encode(messages.map { message($0, chat: id) })
        case "avatar":
            let id = try chatID(input["key"].stringValue)
            let chat = try await call("getChat", ["chat_id": n(id)])
            return try encode(["base64": await downloadFile(chat["photo"]["small"])])
        case "download":
            let id = try chatID(input["key"].stringValue)
            guard let mid = Int64(input["id"].stringValue), mid > 0,
                  input["index"] == .null || input["index"].int == 0 else { throw PingVelaError("INVALID_INPUT") }
            let msg = try await call("getMessage", ["chat_id": n(id), "message_id": n(mid)])
            return try encode(["base64": await downloadFile(mediaFile(msg["content"]))])
        case "capabilities":
            _ = try chatID(input["key"].stringValue)
            return try encode(Self.commandNames)
        case "command":
            return try encode(await command(input))
        case "draft", "saveDraft":
            let id = try chatID(input["key"].stringValue)
            if op == "saveDraft" {
                guard case .string(let value) = input["text"], value.utf16.count <= 4000
                    else { throw PingVelaError("INVALID_INPUT") }
                let previous = drafts[id] ?? ""
                drafts[id] = value.isEmpty ? nil : value
                if previous != value { await connection.notifyChange() }
                return try encode(["text": value])
            }
            return try encode(["text": drafts[id] ?? ""])
        case "upload":
            return try encode(await upload(input))
        case "changes":
            let since = input["since"].stringValue
            let cursor = try await connection.changes(since: since, wait: input["waitMs"].int)
            return try encode(["cursor": cursor, "changed": cursor != since] as [String: Any])
        case "send":
            let id = try chatID(input["key"].stringValue)
            let body = input["text"].stringValue
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  body.utf16.count <= 4000 else { throw PingVelaError("INVALID_INPUT") }
            var fields: [String: TDValue] = ["chat_id": n(id), "input_message_content": .object([
                "@type": s("inputMessageText"), "text": .object(["@type": s("formattedText"),
                    "text": input["text"], "entities": .array([])])])]
            if input["reply"] != .null {
                guard let reply = Int64(input["reply"].stringValue), reply > 0 else { throw PingVelaError("INVALID_INPUT") }
                fields["reply_to"] = .object(["@type": s("inputMessageReplyToMessage"), "message_id": n(reply)])
            }
            let sent = try await call("sendMessage", fields)
            try await confirmCommandSend(sent, chat: id)
            return try encode(["note": "Sent", "receipt": "accepted"])
        case "react":
            let id = try chatID(input["key"].stringValue)
            guard let mid = Int64(input["id"].stringValue) else { throw PingVelaError("INVALID_INPUT") }
            _ = try await call("addMessageReaction", ["chat_id": n(id), "message_id": n(mid),
                "reaction_type": .object(["@type": s("reactionTypeEmoji"), "emoji": input["emoji"]]),
                "is_big": .bool(false), "update_recent_reactions": .bool(true)])
            return try encode(["note": "Reaction added"])
        case "markRead":
            let id = try chatID(input["key"].stringValue)
            let last = try await call("getChat", ["chat_id": n(id)])["last_message"]["id"].int
            guard (last == 0 && input["lastId"] == .null) || String(last) == input["lastId"].stringValue
                else { throw PingVelaError("CHANGED_CHAT") }
            if input["remote"] == .bool(true), let mid = Int64(input["lastId"].stringValue) {
                _ = try await call("viewMessages", ["chat_id": n(id), "message_ids": .array([n(mid)]),
                    "source": .object(["@type": s("messageSourceChatHistory")]), "force_read": .bool(true)])
            }
            read[input["key"].stringValue] = input["lastId"].stringValue
            await connection.notifyChange()
            return try encode(["ok": true])
        case "search":
            let result = try await call("searchMessages", ["chat_list": .null, "query": input["query"],
                "offset": s(""), "limit": n(input["take"].int == 0 ? 60 : min(100, max(1, input["take"].int))),
                "filter": .null, "min_date": n(0), "max_date": n(0)])
            await resolveAuthors(result["messages"].array)
            var matches: [[String: Any]] = []
            for m in result["messages"].array {
                let id = m["chat_id"].int
                if titles[id] == nil { titles[id] = try await call("getChat", ["chat_id": n(id)])["title"].stringValue }
                matches.append(["key": key(id), "id": String(m["id"].int), "time": m["date"].int * 1000,
                                "author": author(m), "body": text(m["content"]), "source": "Telegram",
                                "account": account, "title": titles[id] ?? ""])
            }
            return try encode(matches)
        default: throw PingVelaError("NOT_FOUND")
        }
    }
    private func encode(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
    public func close() async {
        drafts.removeAll()
        await connection.close()
    }
}
