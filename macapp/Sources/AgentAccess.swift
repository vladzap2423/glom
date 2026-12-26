import Combine
import CryptoKit
import Foundation
import LocalAuthentication
import MCPWire
import PingVela

struct AgentGrant: Codable, Equatable, Identifiable {
  let profile: UUID
  let key: String
  let title: String
  let alias: String
  var group: Bool
  var send: Bool
  var unread: Int? = nil
  var id: String { alias }
}

struct AgentProposal: Identifiable {
  var id = UUID()
  let clientID: UUID
  let clientName: String
  let grant: AgentGrant
  let text: String
  let reply: String?
  let expires = Date().addingTimeInterval(300)
}

struct AgentRoute {
  let api: PingVela
  let service: Service
  let chat: Chat?
  let online: Bool
}

struct AgentClient: Codable, Equatable, Identifiable {
  let id: UUID
  let name: String
  var profiles: [UUID]
  var grants: [AgentGrant]
  let allowSend: Bool
  fileprivate var token: Data?
  // Absent in pre-0.9.24 policies. Never infer unattended access from allowSend.
  fileprivate var directPermission: Bool?
  var directSend: Bool { allowSend && directPermission == true }
  private enum CodingKeys: String, CodingKey {
    case id, name, profiles, grants, allowSend, token
    case directPermission = "directSend"
  }

  func permits(_ grant: AgentGrant) -> Bool {
    guard !grant.send || allowSend else { return false }
    return profiles.contains(grant.profile) || grants.contains(grant)
  }
}

struct AgentPolicy: Codable, Equatable {
  var clients: [AgentClient] = []
  var autoStart = false
  init() {}
  private enum CodingKeys: String, CodingKey { case clients, grants, autoStart }
  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    if fields.contains(.clients) {
      autoStart = try fields.decodeIfPresent(Bool.self, forKey: .autoStart) ?? false
      clients = try fields.decode([AgentClient].self, forKey: .clients)
    } else {
      // Preserve explicit restrictions from the single-client format. Never adopt its key.
      let old = try fields.decode([AgentGrant].self, forKey: .grants)
      if !old.isEmpty {
        clients = [
          AgentClient(
            id: UUID(), name: "Прежнее подключение", profiles: [],
            grants: old, allowSend: old.contains(where: \.send), token: nil)
        ]
      }
    }
  }
  func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(clients, forKey: .clients)
    try fields.encode(autoStart, forKey: .autoStart)
  }
  mutating func removeProfiles(where remove: (UUID) -> Bool) {
    for index in clients.indices {
      clients[index].profiles.removeAll(where: remove)
      clients[index].grants.removeAll { remove($0.profile) }
    }
    clients.removeAll { $0.profiles.isEmpty && $0.grants.isEmpty }
  }

  static func newToken() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

  private static var file: URL { Local.root.appendingPathComponent("mcp.sealed") }
  private static func key() throws -> SymmetricKey {
    let store = try KeychainMasterKey(service: "io.pingvela.macos.mcp.v1")
    return SymmetricKey(
      data: try store.loadOrCreate(UUID(uuidString: "4B77F835-B50F-4F47-A52F-439759758B00")!))
  }
  static func load() throws -> Self {
    guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
    let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
    return try JSONDecoder().decode(Self.self, from: AES.GCM.open(box, using: key()))
  }
  func save() throws {
    let box = try AES.GCM.seal(JSONEncoder().encode(self), using: Self.key())
    guard let bytes = box.combined else { throw AgentFault.unavailable }
    try bytes.write(to: Self.file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
  }
}

enum AgentFault: Error { case unavailable, invalid, revoked }

/// Only the local owner can change a client's permissions or approve queued messages.
@MainActor final class AgentAccess: ObservableObject {
  @Published private(set) var policy = AgentPolicy()
  @Published private(set) var proposals: [AgentProposal] = []
  @Published private(set) var enabled = false
  @Published var problem: String?
  @Published var notice: String?
  @Published private(set) var authorizing = false
  private var listeners: [UUID: (epoch: UUID, listener: MCPListener)] = [:]
  private var revision = UUID()
  private var expiry: Task<Void, Never>?
  private struct Outcome {
    let client: UUID
    let alias: String
    let state: String
    let until: Date
    let fingerprint: SHA256.Digest?
  }
  private var outcomes: [UUID: Outcome] = [:]
  private var catalog: [UUID: [AgentGrant]] = [:]
  var removedThrough: (AgentGrant) -> Int64? = { _ in nil }
  var resolve: (AgentGrant) -> AgentRoute? = { _ in nil }
  var account: (UUID) -> (api: PingVela, service: Service)? = { _ in nil }
  var knownProfiles: () -> Set<UUID> = { [] }
  var didSend: (UUID) -> Void = { _ in }
  private let path: String
  private let persist: (AgentPolicy) throws -> Void
  private let authenticate: (String) async -> Bool

  init(
    path: String = MCPWire.path,
    persist: @escaping (AgentPolicy) throws -> Void = { try $0.save() },
    authenticate: @escaping (String) async -> Bool = { reason in
      let context = LAContext()
      defer { context.invalidate() }
      guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
      return
        (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason))
        == true
    }
  ) {
    self.path = path
    self.persist = persist
    self.authenticate = authenticate
  }
  func restore(_ hub: Hub) {
    knownProfiles = { [weak hub] in Set(hub?.saved.map(\.id) ?? []) }
    account = { [weak hub] id in
      guard let hub, hub.saved.contains(where: { $0.id == id }),
        let session = hub.session(for: id), session.ready, !session.needsLink,
        !session.fresh, let api = session.api
      else { return nil }
      return (api, session.profile.service)
    }
    removedThrough = { [weak hub] grant in
      hub?.chatPreferences.cutoff(UnifiedChatID(profile: grant.profile, key: grant.key))
    }
    resolve = { [weak self, weak hub] grant in
      guard let route = self?.account(grant.profile), let session = hub?.session(for: grant.profile)
      else { return nil }
      let chat = session.chats.first { $0.key == grant.key }
      if let cutoff = session.removedThrough(grant.key) {
        guard let chat, LocalHistory.visible(chat, after: cutoff) else { return nil }
      }
      return AgentRoute(api: route.api, service: route.service, chat: chat, online: !session.offline)
    }
    didSend = { [weak hub] id in Task { await hub?.session(for: id)?.reload() } }
    do {
      let loaded = try AgentPolicy.load()
      let available = knownProfiles()
      restorePolicy(loaded, available: available)
    } catch { problem = "Не удалось восстановить доступ MCP. Подключите агента заново." }
  }

  // This independent, deny-only marker contains no credentials. Keep it until a
  // complete policy is on disk, including when both encrypted writes fail.
  private var pendingPolicyKey: String {
    "mcp.uncommitted." + Data(SHA256.hash(data: Data(path.utf8))).base64EncodedString()
  }

  private func writePolicy(_ next: AgentPolicy) throws {
    let defaults = UserDefaults.standard
    defaults.set(true, forKey: pendingPolicyKey)
    _ = defaults.synchronize()
    try persist(next)
    defaults.removeObject(forKey: pendingPolicyKey)
  }

  func restorePolicy(_ saved: AgentPolicy, available: Set<UUID>? = nil) {
    stop()
    if UserDefaults.standard.bool(forKey: pendingPolicyKey) {
      policy = AgentPolicy()
      problem = "Прошлые изменения доступа MCP не сохранились. Для защиты чатов подключите клиентов заново."
      return
    }
    var next = saved
    if let available { next.removeProfiles { !available.contains($0) } }
    if next.clients.isEmpty || next.clients.contains(where: { $0.token?.count != 32 }) {
      next.autoStart = false
    }
    policy = next
    if next != saved {
      do { try writePolicy(next) } catch {
        policy.autoStart = false
        problem = "Не удалось сохранить настройки MCP. Автозапуск приостановлен."
        return
      }
    }
    guard next.autoStart else { return }
    do {
      try listen(next)
      enabled = true
    } catch {
      stop()
      problem = "Не удалось запустить локальный MCP. Проверьте, закрыты ли другие копии PingVela."
    }
  }

  func setAutoStart(_ value: Bool) async {
    guard policy.autoStart != value else { return }
    if value {
      guard enabled, !policy.clients.isEmpty,
        policy.clients.allSatisfy({ active($0) && $0.token?.count == 32 }),
        await confirm("Разрешите автоматический запуск MCP при открытии PingVela со всеми текущими правами клиентов.")
      else { return }
    }
    var next = policy
    next.autoStart = value
    apply(next, active: enabled)
  }

  private func confirm(_ reason: String) async -> Bool {
    guard !authorizing else { return false }
    authorizing = true
    defer { authorizing = false }
    problem = nil
    let before = revision
    let accepted = await authenticate(reason)
    guard before == revision, !Task.isCancelled else { return false }
    if !accepted { problem = "macOS не подтвердила действие. Доступ не изменён." }
    return accepted
  }

  private func close(_ id: UUID) {
    listeners.removeValue(forKey: id)?.listener.stop()
    proposals.removeAll { $0.clientID == id }
    outcomes = outcomes.filter { $0.value.client != id }
  }
  func stop() {
    revision = UUID()
    for id in Array(listeners.keys) { close(id) }
    catalog.removeAll()
    enabled = false
    proposals.removeAll()
    outcomes.removeAll()
    expiry?.cancel()
  }

  private func listen(_ next: AgentPolicy) throws {
    for client in next.clients where listeners[client.id] == nil {
      guard let token = client.token else { throw AgentFault.invalid }
      let epoch = UUID()
      let id = client.id
      let endpoint = MCPWire.endpoint(token: token, base: path)
      let listener = try MCPListener(path: endpoint, token: token) { [weak self] data in
        await self?.respond(data, clientID: id, epoch: epoch) ?? Data()
      }
      listeners[id] = (epoch, listener)
    }
  }

  @discardableResult private func apply(_ next: AgentPolicy, active: Bool) -> Bool {
    revision = UUID()
    for client in policy.clients where !active || !next.clients.contains(client) {
      close(client.id)
    }
    do {
      try writePolicy(next)
      policy = next
      if active { try listen(next) }
      enabled = active
      problem = nil
      return true
    } catch {
      stop()
      // Do not re-enable a revoked credential on the next unlock if storage was unavailable.
      var locked = next
      locked.autoStart = false
      for i in locked.clients.indices { locked.clients[i].token = nil }
      policy = locked
      try? writePolicy(locked)
      problem =
        "MCP остановлен. Не удалось применить настройки. Проверьте доступ к Связке ключей и повторите настройку."
      return false
    }
  }

  func setEnabled(_ active: Bool) async {
    guard active != enabled || (!active && (authorizing || policy.autoStart)) else { return }
    if active {
      let directCount = policy.clients.filter(\.directSend).count
      let reminder =
        directCount == 0 ? "" : " Клиентов с отправкой без подтверждения — \(directCount)."
      guard await confirm("Включите доступ MCP для настроенных клиентов на этом Mac." + reminder)
      else {
        return
      }
    } else {
      stop()
    }
    var next = policy
    if !active { next.autoStart = false }
    for i in next.clients.indices {
      next.clients[i].token = active ? (next.clients[i].token ?? AgentPolicy.newToken()) : nil
    }
    apply(next, active: active)
  }

  // A single previously paired client can resume and change mode in one owner action.
  // Never unlock other clients as a side effect or revive an explicitly revoked key.
  func canResumeWithDirectSend(_ client: AgentClient) -> Bool {
    !enabled && policy.clients == [client] && client.allowSend && !client.directSend
      && client.token?.count == 32
  }

  func setDirectSend(id: UUID, enabled direct: Bool) async {
    guard let client = policy.clients.first(where: { $0.id == id }),
      client.allowSend, client.directSend != direct
    else { return }
    if direct {
      let resume = canResumeWithDirectSend(client)
      guard active(client) || resume else { return }
      let action = resume ? "Включите MCP и разрешите" : "Разрешите"
      guard
        await confirm(
          "\(action) клиенту «\(client.name)» отправлять сообщения без подтверждения во всех разрешённых ему чатах."
        ), active(client) || canResumeWithDirectSend(client)
      else { return }
    }
    guard let index = policy.clients.firstIndex(of: client) else { return }
    var next = policy
    next.clients[index].directPermission = direct ? true : nil
    // apply invalidates the client's previous listener and drops its pending proposals.
    apply(next, active: enabled || direct)
  }

  func addClient(name: String, profiles: [UUID], grants: [AgentGrant], allowSend: Bool) async
    -> UUID?
  {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard enabled, !title.isEmpty, title.count <= 64,
      !title.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
      !policy.clients.contains(where: {
        $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame
      })
    else {
      problem = "Введите уникальное имя клиента до 64 символов."
      return nil
    }
    guard policy.clients.count < 32 else {
      problem = "Можно добавить до 32 клиентов."
      return nil
    }
    guard profiles.isEmpty != grants.isEmpty, Set(profiles).count == profiles.count,
      Set(grants.map(\.alias)).count == grants.count, grants.count <= 500,
      grants.allSatisfy({ Self.validAlias($0.alias) && !$0.key.isEmpty })
    else {
      problem = "Выберите чаты с разными короткими именами или всё приложение."
      return nil
    }
    let ids = Set(profiles + grants.map(\.profile))
    guard ids.isSubset(of: knownProfiles()) else {
      problem = "Список аккаунтов изменился."
      return nil
    }
    let scope =
      profiles.isEmpty
      ? "выбранным чатам (\(grants.count))" : "всем чатам выбранных аккаунтов, включая будущие чаты"
    let mode = allowSend ? "Чтение и заявки на отправку." : "Только чтение."
    guard await confirm("Разрешите клиенту «\(title)» доступ к \(scope). \(mode)"),
      enabled, ids.isSubset(of: knownProfiles())
    else { return nil }
    let client = AgentClient(
      id: UUID(), name: title, profiles: profiles,
      grants: grants.map {
        var grant = $0
        grant.send = allowSend
        return grant
      }, allowSend: allowSend, token: AgentPolicy.newToken())
    var next = policy
    next.clients.append(client)
    return apply(next, active: true) ? client.id : nil
  }

  func export(id: UUID) async -> Data? {
    guard enabled, let client = policy.clients.first(where: { $0.id == id }),
      await confirm("Скопируйте секретный ключ клиента «\(client.name)» на этом Mac."),
      active(client)
    else { return nil }
    return client.token
  }

  func rotate(id: UUID) async {
    guard enabled, let client = policy.clients.first(where: { $0.id == id }),
      await confirm("Замените ключ клиента «\(client.name)». Старый ключ перестанет работать."),
      active(client), let i = policy.clients.firstIndex(of: client)
    else { return }
    var next = policy
    next.clients[i].token = AgentPolicy.newToken()
    apply(next, active: true)
  }

  func revokeClient(_ id: UUID) {
    guard policy.clients.contains(where: { $0.id == id }) else { return }
    var next = policy
    next.clients.removeAll { $0.id == id }
    if next.clients.isEmpty { next.autoStart = false }
    apply(next, active: enabled)
  }

  static func validAlias(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 64
      && name.utf8.allSatisfy {
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
          || $0 == 95
      }
  }
  func discardChat(_ id: UnifiedChatID) {
    revision = UUID()
    catalog[id.profile] = nil
    proposals.removeAll { $0.grant.profile == id.profile && $0.grant.key == id.key }
  }

  func disconnect(profile: UUID) {
    revision = UUID()
    catalog[profile] = nil
  }
  func revoke(profile: UUID) {
    disconnect(profile: profile)
    var next = policy
    next.removeProfiles { $0 == profile }
    if next.clients.isEmpty { next.autoStart = false }
    if next != policy { apply(next, active: enabled) }
  }
  func active(_ client: AgentClient) -> Bool {
    enabled && listeners[client.id] != nil && policy.clients.contains(client)
  }

  // Cache only the local routing table, never client permissions or message contents.
  func routes(for client: AgentClient, refresh: Bool) async throws -> [AgentGrant] {
    guard active(client) else { throw AgentFault.revoked }
    if client.profiles.isEmpty { return client.grants }
    var list: [AgentGrant] = []
    for id in client.profiles {
      guard let source = account(id) else { continue }
      if refresh || catalog[id] == nil {
        let rows = try await AgentCatalog().refresh(
          profile: id, api: source.api, service: source.service, send: false
        ) {
          self.active(client) && self.account(id) != nil && !Task.isCancelled
        }
        guard active(client), account(id) != nil else { throw AgentFault.revoked }
        catalog[id] = rows
      }
      list += (catalog[id] ?? []).map {
        var grant = $0
        grant.send = client.allowSend
        return grant
      }
    }
    return list
  }

  func proposed(_ grant: AgentGrant, client: AgentClient, text: String, reply: String?) throws
    -> AgentProposal
  {
    prune()
    guard active(client), client.allowSend, !client.directSend, grant.send, client.permits(grant),
      proposals.count < 30,
      resolve(grant)?.online == true
    else { throw AgentFault.unavailable }
    if let existing = proposals.first(where: {
      $0.clientID == client.id && $0.grant.alias == grant.alias && $0.text == text
        && $0.reply == reply
    }) {
      return existing
    }
    let item = AgentProposal(
      clientID: client.id, clientName: client.name, grant: grant, text: text, reply: reply)
    proposals.append(item)
    expiry?.cancel()
    expiry = Task { [weak self] in
      while let self, !self.proposals.isEmpty {
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
        self.prune()
      }
    }
    return item
  }
  private func prune() {
    let now = Date()
    proposals.removeAll { $0.expires <= now }
    outcomes = outcomes.filter { $0.value.until > now }
  }
  func outcome(_ id: UUID, for grant: AgentGrant, client: AgentClient) throws -> String {
    prune()
    if proposals.contains(where: {
      $0.id == id && $0.clientID == client.id && $0.grant.alias == grant.alias
    }) {
      return "awaiting_owner"
    }
    guard let entry = outcomes[id], entry.client == client.id, entry.alias == grant.alias else {
      throw AgentFault.unavailable
    }
    return entry.state
  }
  func decide(_ id: UUID, approve: Bool) async {
    guard let item = proposals.first(where: { $0.id == id }),
      let client = policy.clients.first(where: { $0.id == item.clientID }), !client.directSend
    else { return }
    if approve {
      guard
        await confirm(
          "Подтвердите отправку сообщения от «\(client.name)» в «\(item.grant.title.prefix(60))».")
      else { return }
    }
    guard let index = proposals.firstIndex(where: { $0.id == id }) else { return }
    proposals.remove(at: index)
    let grant = item.grant
    guard active(client), grant.send, item.expires > Date(), client.permits(grant),
      let route = resolve(grant)
    else { return }
    guard approve else {
      record(item, state: "declined")
      return
    }
    guard route.online else {
      record(item, state: "offline")
      problem = "Нет связи с мессенджером. Заявка снята без отправки."
      return
    }
    notice = "Отправляем сообщение…"
    guard let state = try? await deliver(item, client: client, route: route) else { return }
    switch state {
    case "accepted": notice = "Мессенджер принял сообщение."
    case "submitted": notice = "Сообщение передано. Проверьте статус в чате."
    default: notice = "Подтверждения нет. Проверьте чат перед повторной отправкой."
    }
  }

  func sendDirect(
    _ grant: AgentGrant, client: AgentClient, text: String, reply: String?, requestID: UUID?
  ) async throws -> (id: UUID, state: String) {
    prune()
    guard active(client), client.directSend, grant.send, client.permits(grant)
    else { throw AgentFault.unavailable }
    let id = requestID ?? UUID()
    // A caller can supply a UUID before sending, then query it even if the bridge timed out.
    // Never let a duplicate UUID redirect a send or reuse another client's result.
    let fingerprint = try requestID.map { _ in
      SHA256.hash(
        data: try JSONEncoder().encode([grant.profile.uuidString, grant.key, text, reply]))
    }
    if let existing = outcomes[id] {
      guard existing.client == client.id, existing.alias == grant.alias,
        let fingerprint, existing.fingerprint == fingerprint
      else { throw AgentFault.invalid }
      return (id, existing.state)
    }
    guard !proposals.contains(where: { $0.id == id }),
      let route = resolve(grant), route.online
    else { throw AgentFault.unavailable }
    let item = AgentProposal(
      id: id, clientID: client.id, clientName: client.name, grant: grant, text: text, reply: reply)
    let state = try await deliver(item, client: client, route: route, fingerprint: fingerprint)
    return (id, state)
  }

  private func record(_ item: AgentProposal, state: String, fingerprint: SHA256.Digest? = nil) {
    outcomes[item.id] = Outcome(
      client: item.clientID, alias: item.grant.alias, state: state,
      until: state == "sending" ? .distantFuture : Date().addingTimeInterval(300),
      fingerprint: fingerprint)
  }

  private func deliver(
    _ item: AgentProposal, client: AgentClient, route: AgentRoute, fingerprint: SHA256.Digest? = nil
  ) async throws -> String {
    guard active(client), let epoch = listeners[client.id]?.epoch, route.online,
      item.grant.send, client.permits(item.grant), !Task.isCancelled
    else { throw AgentFault.revoked }
    record(item, state: "sending", fingerprint: fingerprint)
    let state: String
    do {
      let note = try await route.api.send(key: item.grant.key, text: item.text, reply: item.reply)
      state = note.receipt == .accepted ? "accepted" : "submitted"
    } catch {
      state = "uncertain"
    }
    guard active(client), listeners[client.id]?.epoch == epoch else { throw AgentFault.revoked }
    record(item, state: state, fingerprint: fingerprint)
    if state != "uncertain" { didSend(item.grant.profile) }
    return state
  }

  private func respond(_ request: Data, clientID: UUID, epoch: UUID) async -> Data {
    guard enabled, listeners[clientID]?.epoch == epoch,
      let client = policy.clients.first(where: { $0.id == clientID })
    else { return Data() }
    let reply = await rpc(request, client: client)
    guard active(client), listeners[clientID]?.epoch == epoch else { return Data() }
    return reply
  }
}
