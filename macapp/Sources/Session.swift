import OSLog
import Combine
import GlomTelegram
import Glom
import GlomDirect
import SwiftUI

enum Service: String, Codable, CaseIterable {
  case max = "MAX"
  case wa = "WhatsApp"
  case tg = "Telegram"
  var provider: MobileProvider? { MobileProvider(rawValue: rawValue) }
}
struct Profile: Identifiable, Codable, Equatable {
  let id: UUID
  let service: Service
  var name: String
  var tintID: String? = nil
  var userNamed: Bool? = nil
}
enum Local {
  static let root: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let legacy = base.appendingPathComponent("io.pingvela.mac", isDirectory: true)
    if FileManager.default.fileExists(atPath: legacy.appendingPathComponent("profiles.json").path) {
      return legacy
    }
    return base.appendingPathComponent("io.glom.mac", isDirectory: true)
  }()
  static let index = root.appendingPathComponent("profiles.json")
  static func keys() throws -> KeychainMasterKey {
    try KeychainMasterKey(service: "io.pingvela.mac.profiles.v1")
  }
  static func prepare() throws {
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }
  static func open(_ profile: Profile, new: Bool) throws -> GoBridgeTransport {
    try prepare()
    let store = try keys()
    guard let key = try (new ? store.loadOrCreate(profile.id) : store.load(profile.id)) else {
      throw GlomError("KEY_MISSING")
    }
    guard let provider = profile.service.provider else { throw GlomError("INVALID_PROVIDER") }
    return try .openMobile(
      provider: provider, directory: root, slot: profile.id, key: key)
  }
  static func openTelegram(_ profile: Profile, new: Bool) throws -> TelegramDesktop.Connection {
    try prepare()
    let store = try keys()
    guard let key = try (new ? store.loadOrCreate(profile.id) : store.load(profile.id)) else {
      throw GlomError("KEY_MISSING")
    }
    return try TelegramDesktop.open(profileID: profile.id, root: root, key: key)
  }
  static func erase(_ id: UUID) throws {
    let path = root.appendingPathComponent(id.uuidString.lowercased())
    if FileManager.default.fileExists(atPath: path.path) {
      try FileManager.default.removeItem(at: path)
    }
    try keys().delete(id)
  }
}
@MainActor final class Hub: ObservableObject {
  let agent = AgentAccess()
  let alerts = MessageAlerts()
  private var notificationRoute: Task<Void, Never>?
  @Published var saved: [Profile] = []
  @Published var current: Session?
  @Published var problem: String?
  @Published var chatPreferences = ChatPreferences()

  @Published var beacon = BeaconStore()
  @Published var showingBeacon = false
  @Published var folders = FolderStore()
  @Published var folderID: UUID?
  @Published var editingFolder: ChatFolder?
  var openFolder: ChatFolder? {
    guard !unified, let folderID else { return nil }
    return folders.entries.first { $0.id == folderID && $0.profile == current?.profile.id }
  }
  func selectFolder(_ folder: ChatFolder) {
    guard current?.profile.id == folder.profile, !unified else { return }
    folderID = folder.id
    if let key = current?.selected, !folder.contains(.init(profile: folder.profile, key: key)) {
      current?.selected = nil
    }
  }

  @Published var pendingChatRemoval: UnifiedChatID?

  func removeChatLocally(_ id: UnifiedChatID, now: Date = Date()) {
    guard let session = session(for: id.profile),
      let chat = session.chats.first(where: { $0.key == id.key }) else { return }
    beacon.clear(id)
    folders.forget(id)
    chatPreferences.removeLocally(id, head: chat.lastTime, now: now)
    if unifiedSelection == id { unifiedSelection = nil }
    if session.selected == id.key { session.selected = nil }
    session.chats.removeAll { $0.key == id.key }
    session.revision += 1
    agent.discardChat(id)
    alerts.clearRemovedChat(id)
  }

  func setHidden(_ id: UnifiedChatID, _ hidden: Bool) {
    chatPreferences.setHidden(id, hidden)
    guard hidden else { return }
    if unifiedSelection == id { unifiedSelection = nil }
    if let session = session(for: id.profile), session.selected == id.key {
      session.selected = nil
    }
  }

  @Published var settings = false
  @Published var preferencesSection = PreferencesSection.general
  func openSettings(_ section: PreferencesSection = .general) {
    preferencesSection = section
    settings = true
  }
  @Published var unified = true
  @Published var unifiedSelection: UnifiedChatID?
  @Published var unifiedFilter = ""
  @Published var unifiedUnread = false
  private var observations = [UUID: AnyCancellable]()
  private var sessions = [UUID: Session]() {
    didSet {
      observations = sessions.mapValues { session in
        session.removedThrough = { [weak self, profile = session.profile.id] key in
          self?.chatPreferences.cutoff(UnifiedChatID(profile: profile, key: key))
        }
        session.disconnected = { [weak self] id in
          self?.agent.disconnect(profile: id)
          self?.alerts.remove(id)
        }
        session.reauthorize = { [weak self] id in
          self?.agent.revoke(profile: id)
          self?.alerts.remove(id, forget: true)
          self?.beacon.forget(id)
          self?.chatPreferences.forget(id)
          self?.folders.forget(id)
        }
        session.snapshot = { [weak self, weak session] chats, complete, live, api in
          guard let self, let session, self.sessions[session.profile.id] === session,
            self.saved.contains(where: { $0.id == session.profile.id }) else { return }
          self.alerts.update(profile: session.profile, chats: chats, complete: complete, live: live, api: api)
        }
        return session.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
      }
    }
  }
  private var loaded = false
  private var valid = true
  func start() {
    guard !loaded else { return }
    loaded = true
    do {
      try Local.prepare()
      if FileManager.default.fileExists(atPath: Local.index.path) {
        saved = Profile.assigningColors(try JSONDecoder().decode([Profile].self, from: Data(contentsOf: Local.index)))
      }
      let last = UserDefaults.standard.string(forKey: "last")
      if let profile = saved.first(where: { $0.id.uuidString == last }) ?? saved.first {
        select(profile)
        unified = true
      }
      connectSaved()
      agent.restore(self)
    } catch {
      valid = false
      problem = "Не удалось открыть список аккаунтов. Проверьте доступ к папке приложения."
    }
  }
  // Restore without changing the visible profile or the user's last selection.
  func connectSaved(makeSession: @MainActor (Profile) -> Session = { Session($0, fresh: false) }) {
    for profile in saved where profile.id != current?.profile.id && sessions[profile.id] == nil {
      let session = makeSession(profile)
      sessions[profile.id] = session
      session.begin(profile.service == .wa ? "restore" : "phone")
    }
  }
  func session(for id: UUID) -> Session? { sessions[id] }
  #if DEBUG
  func previewSessions(_ fixtures: [Session]) {
    saved = fixtures.map(\.profile)
    sessions = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.profile.id, $0) })
  }
  #endif
  var unifiedRows: [UnifiedChat] {
    UnifiedChat.sorted(saved.compactMap { sessions[$0.id] })
  }
  func showUnified() {
    folderID = nil
    unified = true
    unifiedSelection = nil
  }
  func openUnified(_ id: UnifiedChatID) {
    guard let profile = saved.first(where: { $0.id == id.profile }),
      let session = sessions[id.profile],
      session.chats.contains(where: { $0.key == id.key }) else { return }
    select(profile)
    unified = true
    unifiedSelection = id
    session.selected = id.key
  }

  @Published var notificationSequence = 0
  func openNotification(_ identifier: String) {
    notificationRoute?.cancel()
    guard let profile = saved.first(where: { identifier.hasPrefix(UnifiedChatID.notificationPrefix($0.id)) }),
      let session = sessions[profile.id] else { return }
    // The delegate may be invoked before the local cache has finished reopening.
    notificationRoute = Task { [weak self, weak session] in
      var expandedAt = 0
      for _ in 0..<100 {
        guard let self, let session, !Task.isCancelled,
          self.sessions[profile.id] === session, !session.needsLink else { return }
        if let chat = session.chats.first(where: {
          UnifiedChatID(profile: profile.id, key: $0.key).notificationID == identifier
        }) {
          self.settings = false
          self.notificationSequence += 1
          self.unifiedFilter = ""
          self.unifiedUnread = false
          self.openUnified(UnifiedChatID(profile: profile.id, key: chat.key))
          return
        }
        if session.more && session.limit > expandedAt {
          expandedAt = session.limit
          session.limit += 100
          await session.reload()
        }
        try? await Task.sleep(for: .milliseconds(150))
      }
      if !Task.isCancelled { self?.problem = "Чат из уведомления недоступен. Обновите список чатов." }
    }
  }

  func save(_ profiles: [Profile]) {
    guard valid else {
      problem = "Список профилей недоступен. Перезапустите приложение."
      return
    }
    do {
      try JSONEncoder().encode(profiles).write(to: Local.index, options: .atomic)
      saved = profiles
    } catch { problem = "Не удалось сохранить список аккаунтов." }
  }
  func add(_ service: Service) {
    guard valid else { return }
    unified = false
    unifiedSelection = nil
    folderID = nil
    if current?.fresh == true { discard() }
    let profile = Profile(id: UUID(), service: service, name: service.rawValue,
      tintID: AccountTint.next(service, among: saved).rawValue)
    let s = Session(profile, fresh: true)
    sessions[profile.id] = s
    current = s
    s.accepted = { [weak self, weak s] in
      guard let self, let s, self.sessions[profile.id] != nil else { return }
      if !self.saved.contains(where: { $0.id == profile.id }) { self.save(self.saved + [profile]) }
      Task { await self.alerts.requestIfNeeded() }
      if self.current === s { UserDefaults.standard.set(profile.id.uuidString, forKey: "last") }
    }
  }
  func shutdown() async {
    notificationRoute?.cancel()
    agent.stop()
    let tasks = sessions.values.map { $0.stop(erase: $0.fresh) }
    for task in tasks { await task.value }
  }
  func discard() {
    guard let s = current, s.fresh else { return }
    sessions[s.profile.id] = nil
    s.stop(erase: true)
    current = nil
  }
  func select(_ p: Profile) {
    folderID = nil
    unified = false
    unifiedSelection = nil
    guard current?.profile.id != p.id else { return }
    discard()
    let s = sessions[p.id] ?? Session(p, fresh: false)
    sessions[p.id] = s
    current = s
    UserDefaults.standard.set(p.id.uuidString, forKey: "last")
    if s.api == nil && !s.busy { s.begin(p.service == .wa ? "restore" : "phone") }
  }
  func remove(_ p: Profile) {
    if unifiedSelection?.profile == p.id { unifiedSelection = nil }
    save(saved.filter { $0.id != p.id })
    guard !saved.contains(where: { $0.id == p.id }) else { return }
    agent.revoke(profile: p.id)
    alerts.remove(p.id, forget: true)
    beacon.forget(p.id)
    chatPreferences.forget(p.id)
    folders.forget(p.id)
    let s = sessions.removeValue(forKey: p.id) ?? Session(p, fresh: false)
    if current === s { current = nil }
    s.stop(erase: true) { [weak self] in self?.problem = "Не все локальные файлы удалось удалить." }
    if current == nil, let first = saved.first { select(first) }
  }
  func setTint(_ tint: AccountTint, for id: UUID) {
    guard let index = saved.firstIndex(where: { $0.id == id }), saved[index].tint != tint else { return }
    var list = saved
    list[index].tintID = tint.rawValue
    save(list)
    if saved == list { sessions[id]?.profile = list[index] }
  }

  func rename(_ id: UUID, _ name: String) {
    let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
    guard !title.isEmpty, let i = saved.firstIndex(where: { $0.id == id }) else { return }
    var list = saved
    list[i].name = title
    list[i].userNamed = true
    save(list)
    if saved == list { sessions[id]?.profile = list[i] }
  }
}

@MainActor final class Session: ObservableObject, Identifiable {
  let voiceInbox: VoiceInbox
  @Published var profile: Profile
  @Published var auth: AuthState?
  @Published var busy = false
  @Published var waiting = false
  @Published var error: String?
  var removedThrough: (String) -> Int64? = { _ in nil }
  func visibleChats(_ rows: [Chat]) -> [Chat] {
    rows.filter { LocalHistory.visible($0, after: removedThrough($0.key)) }
  }
  @Published var chats = [Chat]()
  @Published var status = "Синхронизация…"
  @Published private(set) var accountPhone: String?
  @Published private var confirmedOnline = false
  private var phoneLookup: Task<Void, Never>?

  var connectionState: AccountConnection {
    if needsLink || challenged || auth?.error != nil || (!fresh && auth?.step == "phone") { return .requiresLogin }
    if offline || error != nil { return .offline }
    return confirmedOnline && ready ? .connected : .checking
  }

  // Read only the identity of this SDK slot. Neither form input nor contact
  // numbers are trusted as account metadata. Never write it into profiles.json.
  private func loadAccountPhone(_ api: Glom) {
    guard !fresh, !closed, !needsLink else { return }
    phoneLookup?.cancel()
    let stamp = generation
    phoneLookup = Task { [weak self] in
      do {
        let value = try await api.accountPhone()
        guard let self, !Task.isCancelled, !closed, generation == stamp, !needsLink else { return }
        if accountPhone != value { accountPhone = value }
      } catch {
        // Keep the last confirmed value during a temporary service failure.
      }
    }
  }
  @Published var selected: String?
  @Published var revision = 0
  @Published var more = false
  @Published var limit = 100
  var accepted: (() -> Void)?
  var disconnected: ((UUID) -> Void)?
  var reauthorize: ((UUID) -> Void)?
  var snapshot: (([Chat], Bool, Bool, Glom) -> Void)?
  var fresh: Bool
  let transfers = TransferShelf()
  var transport: GoBridgeTransport?
  var telegram: TelegramTransport?
  #if DEBUG
  var previewAPI: Glom?
  func preparePreview(api: Glom, number: String) throws {
    previewAPI = api
    voiceInbox.stop()
    auth = try JSONDecoder().decode(AuthState.self, from: Data(#"{"step":"ready"}"#.utf8))
    accountPhone = number
    confirmedOnline = true
  }
  #endif
  var api: Glom? {
    #if DEBUG
    if let previewAPI { return previewAPI }
    #endif
    if let telegram { return Glom(transport: telegram).scoped(to: profile.id) }
    return transport.map { Glom(transport: $0).scoped(to: profile.id) }
  }
  @Published private var restoring = false
  @Published private var cachedMAX = false
  @Published var offline = false
  @Published var needsLink = false
  private var lastConnection = ""
  var ready: Bool {
    restoring || cachedMAX || auth?.step == "ready" ||
      (!fresh && profile.service == .wa && (auth?.step == "offline" || (needsLink && !chats.isEmpty)))
  }
  private func keepLocalWhatsAppHistory() {
    needsLink = true
    offline = true
    confirmedOnline = false
    accountPhone = nil
    watch?.cancel()
    disconnected?(profile.id)
    status = "WhatsApp требует повторной привязки. Локальная история сохранена."
  }
  private func connection(_ label: String, connected: Bool?, disconnect: String?, heartbeat: Bool?) {
    let online = profile.service == .wa ? (label == "Connected" || label == "History sync failed") : connected == true
    if confirmedOnline != online {
      confirmedOnline = online
      if online, let api { loadAccountPhone(api) }
    }
    guard profile.service == .wa else {
      guard let connected else { return }
      offline = !connected
      status = label
      if profile.service == .tg { return }
      let code = disconnect.flatMap { value in
        value.range(of: #"^(OP[0-9]{1,5}_)?[A-Z_]{1,32}$"#, options: .regularExpression) == nil ? nil : value
      }
      let state = (connected ? (heartbeat == true ? "ONLINE_CONFIRMED" : "ONLINE") : "OFFLINE") + (code.map { " last=" + $0 } ?? "")
      if lastConnection != state {
        lastConnection = state
        Logger(subsystem: "io.glom.mac", category: "Connection").notice(
          "MAX state: \(state, privacy: .public)")
      }
      return
    }
    let states = [
      "Connected": "Подключено",
      "History sync failed": "Не удалось обновить историю",
      "Disconnected": "Нет связи · повторяем подключение",
      "WA_CONNECT": "Не удалось подключиться",
      "WA_OUTDATED": "Требуется обновить клиент",
      "WA_REPLACED": "Сеанс открыт на другом устройстве",
      "WA_LIMIT": "WhatsApp временно ограничил доступ",
      "WA_REJECTED": "Сервер отклонил соединение",
      "LOGGED_OUT": "Привязка отключена на телефоне",
    ]
    offline = !online
    if label == "LOGGED_OUT" { keepLocalWhatsAppHistory() }
    else { status = states[label] ?? "Нет связи" }
    if lastConnection != label {
      lastConnection = label
      let code = states[label] == nil ? "UNKNOWN" : label
      Logger(subsystem: "io.glom.mac", category: "Connection").notice(
        "WhatsApp status: \(code,privacy:.public)")
    }
  }
  func refresh() async {
    if offline, let api, !fresh, profile.service == .wa, lastConnection == "WA_CONNECT" {
      _ = try? await api.auth(account: profile.id, op: .begin, fields: ["method": "restore"])
    }
    await reload()
  }
  private var job: Task<Void, Never>?
  private var watch: Task<Void, Never>?
  private var generation = 0
  private var challenged = false
  private var closed = false
  private var reloadID = 0
  private var activeReload: Int?
  init(_ p: Profile, fresh: Bool) {
    profile = p
    voiceInbox = VoiceInbox(p.id)
    self.fresh = fresh
  }
  // Only reset UI navigation. Changing login method must not log out a saved
  // account, discard its local history or request another code by itself.
  func chooseTelegramLogin() {
    guard !closed, profile.service == .tg, !ready else { return }
    generation += 1
    job?.cancel()
    busy = false
    waiting = false
    auth = nil
    error = nil
  }
  func reloadTelegramCredentials() {
    guard !busy, profile.service == .tg else { return }
    busy = true
    transfers.invalidate()
    let previous = telegram
    let bridge = transport
    telegram = nil
    transport = nil
    let before = job
    before?.cancel()
    generation += 1
    let stamp = generation
    job = Task {
      await before?.value
      await previous?.close()
      do {
        try await Task.detached { try bridge?.close() }.value
      } catch {
        guard stamp == generation else { return }
        busy = false
        self.error = "Не удалось закрыть профиль Telegram. Перезапустите приложение."
        return
      }
      guard stamp == generation else { return }
      busy = false
      job = nil
      begin()
    }
  }
  func begin(_ method: String = "phone", phone: String = "") {
    submit(.begin, ["method": method, "phone": phone])
  }
  func submit(_ op: AuthOperation, _ fields: [String: String]) {
    guard !closed, !busy || fields["method"] == "cancel" else { return }
    // Pairing clears the SDK slot. Only restore an existing WhatsApp profile.
    if !fresh && profile.service == .wa && (op != .begin || fields["method"] != "restore") { return }
    let before = job
    before?.cancel()
    generation += 1
    let stamp = generation
    let previous = auth
    if op == .begin {
      auth = nil
      confirmedOnline = false
    }
    busy = true
    waiting = false
    error = nil
    job = Task {
      await before?.value
      defer {
        if stamp == generation {
          restoring = false
          busy = false
          waiting = false
          job = nil
        }
      }
      do {
        try Task.checkCancellation()
        if api == nil {
          let p = profile
          let new = fresh
          if p.service == .tg {
            let connection = try await Task.detached { try Local.openTelegram(p, new: new) }.value
            switch connection {
            case .legacy(let client): telegram = client
            case .direct(let client): transport = client
            }
          } else {
            transport = try await Task.detached { try Local.open(p, new: new) }.value
          }
        }
        try Task.checkCancellation()
        guard let api else { return }
        if !fresh && profile.service != .tg && op == .begin && fields["phone"] == "" {
          offline = true
          status = "Восстанавливаем соединение…"
          await reload(checkStatus: false)
          try Task.checkCancellation()
          restoring = !chats.isEmpty
          loadAccountPhone(api)
        }
        var state = try await api.auth(account: profile.id, op: op, fields: fields)
        for _ in 0..<240 {
          try Task.checkCancellation()
          auth = state
          if !fresh, profile.service == .wa, state.step == "phone", fields["method"] == "restore" {
            keepLocalWhatsAppHistory()
            self.error = status + " (WA_UNLINKED)"
            return
          }
          if !fresh && !challenged && (state.qr != nil || state.pairingCode != nil ||
            ["phone", "max-verify", "max-code", "max-password", "code", "password", "email", "emailCode"].contains(state.step ?? "")) {
            challenged = true
            confirmedOnline = false
            phoneLookup?.cancel()
            accountPhone = nil
            watch?.cancel()
            transfers.invalidate()
            reauthorize?(profile.id)
          }
          if state.error != nil {
            if profile.service == .tg {
              self.error = TelegramDesktop.loginError(state.error)
              return
            }
            self.error =
              (state.note ?? "Не удалось подключиться. Попробуйте снова.") + " ("
              + (state.error ?? "") + ")"
            return
          }
          if state.step == "offline", !fresh, profile.service == .wa, fields["method"] == "restore"
          {
            offline = true
            status = "Подключаемся к WhatsApp…"
            sync(api)
            return
          }
          if restoring && profile.service == .max && state.wait == true && state.step == nil {
            // The SDK owns reconnection. Keep the cache usable even during long outages.
            restoring = false
            cachedMAX = true
            sync(api)
            return
          }
          if state.step == "ready" {
            challenged = false
            offline = false
            needsLink = false
            fresh = false
            accepted?()
            accepted = nil
            sync(api)
            return
          }
          if ["phone", "max-verify", "max-code", "max-password", "password", "email", "emailCode", "code"].contains(state.step ?? "") {
            return
          }
          busy = false
          waiting = true
          try await Task.sleep(for: .milliseconds(950))
          state = try await api.auth(account: profile.id, op: .poll)
        }
        auth = nil
        self.error = "Время входа истекло. Начните заново."
      } catch {
        guard !Task.isCancelled else { return }
        if op == .answer { auth = previous }
        let reason = (error as? GlomError)?.code
        if profile.service == .tg {
          self.error = TelegramDesktop.loginError(reason)
          return
        }
        if reason == "INVALID_RESPONSE" {
          self.error = "Не удалось прочитать ответ \(profile.service.rawValue). (AUTH_RESPONSE)"
          return
        }
        self.error =
          transport == nil
          ? "Профиль недоступен. Проверьте доступ к Связке ключей."
          : (op == .answer
            ? "Не удалось подтвердить вход. Проверьте данные или смените способ входа."
            : "Не удалось соединиться с сервисом. Проверьте сеть и повторите попытку.")
      }
    }
  }
  @discardableResult func stop(erase: Bool, failed: @escaping () -> Void = {}) -> Task<Void, Never>
  {
    closed = true
    transfers.invalidate()
    let avatarWrites = AvatarCache.shared.remove(profile: profile.id)
    phoneLookup?.cancel()
    voiceInbox.stop()
    generation += 1
    job?.cancel()
    watch?.cancel()
    let prev = job
    let id = profile.id
    return Task {
      await prev?.value
      await avatarWrites.value
      let t = transport
      transport = nil
      await telegram?.close()
      telegram = nil
      do {
        try await Task.detached {
          try t?.close()
          if erase { try Local.erase(id) }
        }.value
      } catch { failed() }
    }
  }
  func reload(checkStatus: Bool = true) async {
    _ = await loadSnapshot(checkStatus: checkStatus)
  }
  private func loadSnapshot(checkStatus: Bool) async -> Bool {
    guard let api, !closed else { return false }
    reloadID += 1
    let ticket = reloadID
    activeReload = ticket
    defer { if activeReload == ticket { activeReload = nil } }
    do {
      var list = [Chat]()
      let count = limit
      // An unread row may have come from beyond this page. Keep an open
      // conversation mounted when it becomes read and leaves the unread index.
      let retain = profile.service != .tg && chats.count > count ? selected : nil
      var seenPage = Set<String>()
      var hasMore = false
      repeat {
        let part = try await api.chats(.init(take: 100, offset: list.count))
        guard !closed, !Task.isCancelled, limit == count, reloadID == ticket else { return false }
        let previous = seenPage.count
        list += part
        seenPage.formUnion(part.map(\.key))
        hasMore = part.count == 100
        if !hasMore || seenPage.count == previous { break }
      } while list.count < count || (retain.map { !seenPage.contains($0) } ?? false)
      guard !closed, !Task.isCancelled, limit == count, reloadID == ticket else { return false }
      var keys = Set<String>()
      let pageChats = visibleChats(list.filter { keys.insert($0.key).inserted })
      if list.count > count { limit = ((list.count + 99) / 100) * 100 }
      more = hasMore
      let previousUnread = hasMore && profile.service != .tg
        ? chats.filter { ($0.unread ?? 0) > 0 && !keys.contains($0.key) } : []
      chats = pageChats + previousUnread
      revision += 1
      guard !needsLink else { return true }
      guard checkStatus else {
        snapshot?(chats, !more, false, api)
        return true
      }
      let serviceStatus = try? await api.status().first
      guard !closed, reloadID == ticket, !Task.isCancelled else { return false }
      connection(serviceStatus?.label ?? "Unknown", connected: serviceStatus?.connected, disconnect: serviceStatus?.disconnect, heartbeat: serviceStatus?.heartbeat)
      if !offline && ready { voiceInbox.changed(chats, api: api, telegram: profile.service == .tg, removedThrough: removedThrough) }
      guard !fresh, !needsLink, let snapshot else { return true }
      snapshot(chats, !more, ready && !offline, api)
      // Only fetch unread rows outside the visible page. Never download chat history for a badge.
      if more && profile.service != .tg {
        var unread = [Chat]()
        var seen = Set<String>()
        while true {
          let page = try await api.chats(.init(unread: true, take: 100, offset: unread.count))
          guard !closed, reloadID == ticket, !Task.isCancelled else { return false }
          let previous = unread.count
          unread += page.filter { seen.insert($0.key).inserted }
          if page.count < 100 {
            // The unread index can contain older threads beyond the first loaded page.
            // Publish them as rows too, so every badge has a corresponding conversation.
            let visible = visibleChats(unread)
            let extra = visible.filter { keys.insert($0.key).inserted }
            if extra != previousUnread {
              chats = visibleChats(pageChats + extra)
              if !offline && ready { voiceInbox.changed(chats, api: api, telegram: false, removedThrough: removedThrough) }
            }
            snapshot(visible, true, ready && !offline, api)
            break
          }
          if unread.count == previous { return false }
        }
      }
      return true
    } catch {
      guard !closed, !Task.isCancelled, ticket == reloadID else { return false }
      confirmedOnline = false
      status = "Не удалось обновить чаты"
      return false
    }
  }
  // Patch only known rows. New chats, page boundaries and gaps require a new snapshot.
  // Never reuse a response if an explicit refresh or local removal overtook the read.
  func applyUpdates(_ batch: ChangeBatch, api: Glom) async -> Bool {
    guard !closed, !fresh, ready, !offline, !needsLink, profile.service != .tg,
          activeReload == nil, !Task.isCancelled,
          let keys = batch.affectedChatKeys, !keys.isEmpty else { return false }
    let requested = Set(keys)
    let known = Set(chats.lazy.map(\.key))
    guard requested.isSubset(of: known) else { return false }
    let ticket = reloadID
    guard let rows = try? await api.chatsByKeys(keys), !closed, !Task.isCancelled,
          ticket == reloadID, visibleChats(rows).count == keys.count,
          Set(chats.lazy.map(\.key)) == known else { return false }
    // chatsByKeys rejects duplicates and foreign keys before we touch the model.
    let patch = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
    let merged = chats.map { patch[$0.key] ?? $0 }
    if chats != merged {
      chats = merged
      voiceInbox.changed(chats, api: api, telegram: false, removedThrough: removedThrough)
      snapshot?(chats, !more, true, api)
    }
    // Edits can change message bodies without changing the last-message preview.
    if let selected, requested.contains(selected) { revision += 1 }
    return true
  }

  func sync(_ api: Glom) {
    watch?.cancel()
    watch = Task { [weak self] in
      var cursor: String?
      var last = Date.distantPast
      var retry = Date().addingTimeInterval(5)
      var delay = 5.0

      while !Task.isCancelled {
        guard let self, !self.closed else { return }
        do {
          let event = try await api.changeBatch(since: cursor, waitMs: cursor == nil ? 0 : 2200)
          guard !self.closed, !Task.isCancelled else { return }
          let reconcile = cursor == nil || (self.offline && self.profile.service == .max)
            || Date().timeIntervalSince(last) > 15
          if reconcile || event.changed || event.reset == true {
            var patched = false
            if !reconcile { patched = await self.applyUpdates(event, api: api) }
            guard !self.closed, !Task.isCancelled else { return }
            if !patched {
              guard await self.loadSnapshot(checkStatus: true) else {
                // A failed refresh must not acknowledge the cursor. Retry with backoff.
                try await Task.sleep(for: .seconds(2))
                continue
              }
              if !self.offline, !Task.isCancelled, let direct = self.transport {
                await self.transfers.open(direct)
              }
              last = Date()
            }
          }
          cursor = event.cursor
          if self.profile.service == .wa && self.lastConnection == "WA_CONNECT" && Date() >= retry {
            await self.refresh()
            delay = min(120, delay * 2)
            retry = Date().addingTimeInterval(delay)
          } else if !self.offline { delay = 5 }
          try await Task.sleep(for: .milliseconds(180))
        } catch {
          if Task.isCancelled { return }
          self.confirmedOnline = false
          self.status = "Переподключение…"
          try? await Task.sleep(for: .seconds(3))
        }
      }
    }
  }
}
