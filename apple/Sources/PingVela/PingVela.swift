import Foundation

private struct Empty: Codable, Sendable {}
private struct MessagesInput: Encodable {
    let key: String
    let before: Cursor?
    let query: String?
    let take: Int?
    let fileKind: FileKind?
    let localOnly: Bool?
}
private struct SearchInput: Encodable { let query: String; let take: Int? }
private struct SendInput: Encodable { let key: String; let text: String; let reply: String? }
private struct SourceInput: Encodable { let source: String }
private struct AuthInput: Encodable { let op: AuthOperation; let fields: [String: String] }
private struct AvatarInput: Encodable { let key: String }
private struct DownloadInput: Encodable { let key: String; let id: String; let index: Int? }
private struct UploadInput: Encodable {
    let key: String; let name: String; let base64: String; let caption: String?; let reply: String?
    let kind: UploadKind?; let duration: Int?
}
private struct ChangesInput: Encodable { let since: String?; let waitMs: Int? }
private struct BatchInput: Encodable { let since: String?; let waitMs: Int?; let details: Bool }
private struct ChatKeysInput: Encodable { let keys: [String]; let take: Int }
private struct ReactInput: Encodable { let key: String; let id: String; let emoji: String }
private struct ReadInput: Encodable {
    let key: String
    let lastId: String?
    let remote: Bool?
    enum CodingKeys: String, CodingKey { case key, lastId, remote }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(lastId, forKey: .lastId)
        try c.encodeIfPresent(remote, forKey: .remote)
    }
}

private struct IdInput: Encodable { let id: String }
private struct DecideInput: Encodable { let id: String; let approve: Bool }
private struct AccountPhoneResult: Decodable { let phone: String? }
private struct DraftResult: Decodable { let text: String }
private struct DraftInput: Encodable { let key: String; let text: String }
private struct QueueInput: Encodable { let requestId: String; let key: String; let text: String; let reply: String? }
private struct ResolveInput: Encodable { let requestId: String; let delivered: Bool }
private struct CancelInput: Encodable { let requestId: String }
private struct TimelineInput: Encodable { let id: String; let take: Int?; let before: TimelineCursor? }
private struct CommandInput: Encodable { let key: String; let request: Command }

public struct PingVela: Sendable {
    private let transport: any PingVelaTransport
    private let accountID: UUID?

    public init(transport: any PingVelaTransport) {
        self.transport = transport
        self.accountID = nil
    }
    private init(transport: any PingVelaTransport, accountID: UUID) {
        self.transport = transport
        self.accountID = accountID
    }
    /// Route chat operations through a specific account.
    public func scoped(to accountID: UUID) -> PingVela {
        PingVela(transport: transport, accountID: accountID)
    }

    private func call<Input: Encodable, Output: Decodable>(
        _ path: String, _ input: Input, as: Output.Type = Output.self
    ) async throws -> Output {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let body = try encoder.encode(input)
        let data = try await transport.request(path: path, body: body)
        do { return try JSONDecoder().decode(Output.self, from: data) }
        catch { throw PingVelaError("INVALID_RESPONSE") }
    }
    private func operation(_ name: String) -> String {
        if let id = accountID { return "v1/accounts/\(id.uuidString.lowercased())/\(name)" }
        if ["devices", "issueDevice", "revokeDevice", "proposals", "decide", "people", "savePerson", "removePerson", "timeline"].contains(name) {
            return "v1/accounts/\(name)"
        }
        return "v1/\(name)"
    }
    public func devices() async throws -> [Device] { try await call(operation("devices"), Empty()) }
    public func issueDevice(_ device: DeviceInput) async throws -> IssuedDevice {
        try await call(operation("issueDevice"), device)
    }
    public func revokeDevice(_ id: String) async throws -> Acknowledgement {
        try await call(operation("revokeDevice"), IdInput(id: id))
    }
    public func enqueue(requestId: String, key: String, text: String, reply: String? = nil) async throws -> QueuedMessage {
        try await call(operation("enqueue"), QueueInput(requestId: requestId, key: key, text: text, reply: reply))
    }
    public func outbox() async throws -> [QueuedMessage] { try await call(operation("outbox"), Empty()) }
    public func cancelQueued(_ requestId: String) async throws -> QueuedMessage {
        try await call(operation("cancelQueued"), CancelInput(requestId: requestId))
    }
    public func resolveQueued(_ requestId: String, delivered: Bool) async throws -> QueuedMessage {
        try await call(operation("resolveQueued"), ResolveInput(requestId: requestId, delivered: delivered))
    }
    public func proposals() async throws -> [Proposal] { try await call(operation("proposals"), Empty()) }
    public func decide(_ id: String, approve: Bool) async throws -> Note {
        try await call(operation("decide"), DecideInput(id: id, approve: approve))
    }
    public func people() async throws -> [Person] { try await call(operation("people"), Empty()) }
    public func savePerson(_ person: PersonInput) async throws -> Person { try await call(operation("savePerson"), person) }
    public func removePerson(_ id: String) async throws -> Acknowledgement {
        try await call(operation("removePerson"), IdInput(id: id))
    }
    public func timeline(_ id: String, take: Int? = nil, before: TimelineCursor? = nil) async throws -> [TimelineEntry] {
        try await call(operation("timeline"), TimelineInput(id: id, take: take, before: before))
    }
    public func capabilities(key: String) async throws -> [String] {
        try await call(operation("capabilities"), AvatarInput(key: key))
    }
    public func command(key: String, request: Command) async throws -> Note {
        try await call(operation("command"), CommandInput(key: key, request: request))
    }
    /// Direct only. Checks a single phone number without adding a contact.
    public func lookupContact(phone: String) async throws -> ContactMatch {
        let result: ContactResponse = try await call(operation("lookupContact"), ["phone": phone])
        return try result.validatedMatch()
    }

    /// Call after confirmation. MAX adds a service contact, WhatsApp opens a local chat.
    /// An optional display name applies only to the current local profile.
    public func addContact(phone: String, contactId: String, name: String? = nil) async throws -> ContactChat {
        var input = ["phone": phone, "contactId": contactId]
        input["name"] = name
        let result: ContactResponse = try await call(operation("addContact"), input)
        let match = try result.validatedMatch()
        guard match.contactId == contactId, let key = result.key, !key.isEmpty else {
            throw PingVelaError("INVALID_RESPONSE")
        }
        return ContactChat(key: key, title: match.title)
    }

    /// Local Direct provider only. Empty names restore the service title.
    public func setLocalName(key: String, name: String) async throws -> Acknowledgement {
        try await call(operation("setLocalName"), ["key":key, "name":name])
    }
    public func draft(key: String) async throws -> String {
        let result: DraftResult = try await call(operation("draft"), AvatarInput(key: key))
        return result.text
    }
    public func saveDraft(key: String, text: String) async throws -> String {
        let result: DraftResult = try await call(operation("saveDraft"), DraftInput(key: key, text: text))
        return result.text
    }
    public func chats(_ options: ChatOptions = .init()) async throws -> [Chat] {
        try await call(operation("chats"), options)
    }
    /// Requests the preceding page from the linked WhatsApp phone.
    /// Success only acknowledges the request. Observe changes for the page.
    public func requestHistory(key: String, lastId: String) async throws {
        struct Response: Decodable { let ok: Bool; let error: String? }
        let result: Response = try await call(operation("requestHistory"), ["key": key, "lastId": lastId])
        guard result.ok else { throw PingVelaError(result.error ?? "request_failed") }
    }
    public func messages(key: String, before: Cursor? = nil, query: String? = nil,
                         take: Int? = nil, fileKind: FileKind? = nil, localOnly: Bool? = nil) async throws -> [Message] {
        try await call(operation("messages"), MessagesInput(key: key, before: before, query: query, take: take, fileKind: fileKind, localOnly: localOnly))
    }
    /// Local Direct MAX and WhatsApp only. Oldest unseen messages first, without receipts.
    public func messagesAfter(key: String, after: Cursor, take: Int = 50) async throws -> [Message] {
        struct Input: Encodable { let key: String; let after: Cursor; let take: Int; let localOnly = true }
        guard after.t >= 0, after.row >= 0, (1...250).contains(take) else { throw PingVelaError("INVALID_INPUT") }
        let rows: [Message] = try await call(operation("messages"), Input(key: key, after: after, take: take))
        var previous = after
        for row in rows {
            guard row.key == key, (row.cursor.t, row.cursor.row) > (previous.t, previous.row) else {
                throw PingVelaError("INVALID_RESPONSE")
            }
            previous = row.cursor
        }
        return rows
    }
    public func search(_ query: String, take: Int? = nil) async throws -> [Match] {
        try await call(operation("search"), SearchInput(query: query, take: take))
    }
    /// The signed-in user's own international phone number, when provided by the local service.
    /// This separate operation keeps personal data out of connection diagnostics.
    public func accountPhone() async throws -> String? {
        let result: AccountPhoneResult = try await call(operation("accountPhone"), Empty())
        guard let value = result.phone else { return nil }
        let digits = value.hasPrefix("+") ? value.dropFirst() : value[...]
        guard (7...15).contains(digits.utf8.count), digits.first != "0",
              digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return "+" + digits
    }
    public func status() async throws -> [SourceStatus] {
        try await call(operation("status"), Empty())
    }
    public func send(key: String, text: String, reply: String? = nil) async throws -> Note {
        try await call(operation("send"), SendInput(key: key, text: text, reply: reply))
    }
    public func markRead(key: String, lastId: String?, remote: Bool? = nil) async throws -> Acknowledgement {
        try await call(operation("markRead"), ReadInput(key: key, lastId: lastId, remote: remote))
    }
    public func react(key: String, id: String, emoji: String) async throws -> Note {
        try await call(operation("react"), ReactInput(key: key, id: id, emoji: emoji))
    }
    public func avatar(key: String) async throws -> BinaryPayload {
        try await call(operation("avatar"), AvatarInput(key: key))
    }
    public func download(key: String, id: String, index: Int? = nil) async throws -> BinaryPayload {
        try await call(operation("download"), DownloadInput(key: key, id: id, index: index))
    }
    public func upload(key: String, name: String, data: Data, caption: String? = nil,
                       reply: String? = nil, kind: UploadKind? = nil, duration: Int? = nil) async throws -> Note {
        guard data.count <= 24 * 1024 * 1024 else { throw PingVelaError("TOO_LARGE") }
        guard !data.isEmpty, duration == nil || duration! >= 0 else { throw PingVelaError("INVALID_INPUT") }
        return try await call(operation("upload"), UploadInput(key: key, name: name,
            base64: data.base64EncodedString(), caption: caption, reply: reply, kind: kind, duration: duration))
    }
    /// Optional Direct capability. Keep the previous cursor until the rows are applied.
    public func changeBatch(since: String? = nil, waitMs: Int? = nil) async throws -> ChangeBatch {
        if let waitMs, !(0...20000).contains(waitMs) { throw PingVelaError("INVALID_INPUT") }
        return try await call(operation("changes"), BatchInput(since: since, waitMs: waitMs, details: true))
    }

    /// Scoped Direct read. A peer that ignores the filter may never supply unrelated chats.
    public func chatsByKeys(_ keys: [String]) async throws -> [Chat] {
        guard (1...64).contains(keys.count), keys.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2048 }),
              Set(keys).count == keys.count else { throw PingVelaError("INVALID_INPUT") }
        let rows: [Chat] = try await call(operation("chats"), ChatKeysInput(keys: keys, take: keys.count))
        var allowed = Set(keys)
        guard rows.allSatisfy({ allowed.remove($0.key) != nil }) else { throw PingVelaError("BAD_RESPONSE") }
        return rows
    }

    public func changes(since: String? = nil, waitMs: Int? = nil) async throws -> Changes {
        guard waitMs == nil || (0...20000).contains(waitMs!) else { throw PingVelaError("INVALID_INPUT") }
        return try await call(operation("changes"), ChangesInput(since: since, waitMs: waitMs))
    }
    public func accounts() async throws -> [Account] {
        try await call("v1/accounts/list", Empty())
    }
    public func createAccount(source: String) async throws -> Account {
        try await call("v1/accounts/create", SourceInput(source: source))
    }
    public func auth(account: UUID, op: AuthOperation, fields: [String: String] = [:]) async throws -> AuthState {
        try await call("v1/accounts/\(account.uuidString.lowercased())/auth", AuthInput(op: op, fields: fields))
    }
    public func removeAccount(_ account: UUID) async throws -> Acknowledgement {
        try await call("v1/accounts/\(account.uuidString.lowercased())/remove", Empty())
    }
}
