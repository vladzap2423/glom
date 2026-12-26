import PingVela
import SwiftUI

func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
private func displayName(_ name: String) -> String? {
  let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty, trimmed.range(of: "@lid", options: .caseInsensitive) == nil else {
    return nil
  }
  return trimmed
}

extension Chat {
  fileprivate var visibleName: String? { displayName(title) ?? nickname.flatMap(displayName) }
  var visibleTitle: String { visibleName ?? "Без имени" }
}

struct MessageStamp: View {
  let m: Message
  var body: some View {
    HStack(spacing: 4) {
      Text(date(m.time), format: .dateTime.hour().minute()).monospacedDigit()
      if m.author == "Вы", let delivery = m.delivery, let label = HistoryPaging.delivery[delivery] {
        let read = delivery.hasPrefix("read")
        Image(systemName: delivery == "accepted" ? "checkmark" : (read ? "checkmark.circle.fill" : "checkmark.circle"))
          .foregroundStyle(read ? Color(red: 0.1, green: 0.69, blue: 0.62) : .secondary)
          .help(label).accessibilityLabel(label)
      }
    }.font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize()
  }
}

struct Portrait: View {
  let chat: Chat
  let api: PingVela
  let profile: Profile
  var showMark = false
  var opensAvatar = false
  @State private var downloaded: (id: UnifiedChatID, image: NSImage)?
  private var id: UnifiedChatID { UnifiedChatID(profile: profile.id, key: chat.key) }

  private var initials: String {
    (chat.visibleName ?? "")
      .split(whereSeparator: { $0.isWhitespace })
      .compactMap { $0.first(where: { $0.isLetter }) }
      .prefix(2)
      .map { String($0) }
      .joined()
      .uppercased()
  }

  private var sourceLabel: String { profile.tooltip(phone: nil) }

  private var image: NSImage? {
    (downloaded?.id == id ? downloaded?.image : nil)
      ?? AvatarCache.shared.cached(profile: profile.id, key: chat.key)
  }

  var body: some View {
    let hue = Double(chat.key.utf8.reduce(0) { ($0 * 31 + Int($1) * 137) % 360 }) / 360
    ZStack {
      Circle().fill(Color(hue: hue, saturation: 0.53, brightness: 0.68).gradient)
      if let image {
        Image(nsImage: image).resizable().scaledToFill()
      } else if initials.isEmpty {
        Image(systemName: "person.fill").font(.system(size: 16, weight: .medium))
          .foregroundStyle(.white.opacity(0.94))
      } else {
        Text(initials).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
      }
    }
    .frame(width: 42, height: 42)
    .clipShape(Circle())
    .overlay(alignment: .bottomTrailing) {
      if showMark {
        Mark(profile: profile, size: 17)
        .padding(2)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 7))
        .offset(x: 2, y: 1)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(sourceLabel)
    .help(opensAvatar && image != nil ? "Открыть фотографию · " + sourceLabel : sourceLabel)
    .overlay {
      if opensAvatar, let image {
        Button { MediaViewer.showAvatar(image, key: chat.key, api: api) } label: {
          Color.clear.contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel("Открыть фотографию")
      }
    }
    .task(id: id) { [id] in
      let cache = AvatarCache.shared
      let initial = await cache.local(profile: id.profile, key: id.key)
      guard !Task.isCancelled else { return }
      downloaded = initial.map { (id, $0) }
      while !Task.isCancelled {
        let current = await cache.refresh(profile: id.profile, key: id.key, api: api)
        guard !Task.isCancelled else { return }
        downloaded = current.map { (id, $0) }
        do { try await Task.sleep(for: .seconds(cache.delay(profile: id.profile, key: id.key))) }
        catch { return }
      }
    }
  }
}
struct SearchBox: View {
  @Binding var text: String
  var title: String
  var body: some View {
    HStack {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(title, text: $text).textFieldStyle(.plain)
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
        }.buttonStyle(.plain)
      }
    }.padding(9).background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
  }
}

struct Workspace: View {
  @ObservedObject var s: Session
  let api: PingVela
  @EnvironmentObject var hub: Hub
  @Environment(\.accessibilityReduceMotion) private var reduced
  @AppStorage("chatWidth") private var width = ChatWidth.min
  @AppStorage("theme") private var theme = 0
  @State private var preview: ChatWidth?
  @State private var editedChat: Chat?
  @State private var localName = ""
  @State private var editingLocalName = false
  @State private var savingLocalName = false
  @State private var nameSaveFailed = false
  private var mode: ChatWidth { preview ?? width }
  var body: some View {
    GeometryReader { geometry in
      HStack(spacing: 0) {
        AccountRail()
        ChatBrowser(s: s, api: api, width: $width, icons: mode == .icons, editName: editLocalName)
          .frame(width: mode.points(window: geometry.size.width) - 5)
          .clipped()
        ListDivider(mode: $width, preview: $preview)
          .frame(width: 10).frame(maxHeight: .infinity)
          .background(theme == 3 ? Color.black : Harbor.sidebar)
        detail
      }
      .background { Soundings() }
      .animation(reduced ? nil : .easeInOut(duration: 0.26), value: mode)
    }
    .sheet(isPresented: $hub.showingBeacon) {
      BeaconPanel().environmentObject(hub)
    }
    .sheet(item: $hub.editingFolder) { folder in
      if let session = hub.session(for: folder.profile) {
        FolderEditor(folder: folder, session: session).environmentObject(hub)
      }
    }
    .alert(
      "Удалить чат с этого Mac?",
      isPresented: Binding(get: { hub.pendingChatRemoval != nil },
        set: { if !$0 { hub.pendingChatRemoval = nil } }),
      presenting: hub.pendingChatRemoval
    ) { id in
      Button("Отмена", role: .cancel) {}
      Button("Удалить с этого Mac", role: .destructive) { hub.removeChatLocally(id) }
    } message: { id in
      let session = hub.session(for: id.profile)
      let title = session?.chats.first { $0.key == id.key }?.visibleTitle ?? "Чат"
      let account = session?.profile.attribution(phone: session?.accountPhone, multiple: true) ?? ""
      Text("PingVela скроет чат «\(title)» (\(account)) и его историю на этом Mac. Когда появится новое сообщение, чат вернётся в список. Поиск и агенты увидят только новые сообщения. Оригиналы останутся в мессенджере и локальном хранилище.")
    }
    .alert("Имя чата на этом Mac", isPresented: $editingLocalName, presenting: editedChat) { chat in
      TextField("Имя", text: $localName)
      Button("Сохранить") { saveLocalName(localName, for: chat) }
        .disabled(localName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      Button("Сбросить имя") { saveLocalName("", for: chat) }
        .disabled(chat.nickname == nil)
      Button("Отмена", role: .cancel) {}
    } message: { _ in
      Text("Это имя отображается только в PingVela на этом Mac.")
    }
    .alert("Не удалось изменить имя чата", isPresented: $nameSaveFailed) {
      Button("OK", role: .cancel) {}
    }
  }

  @ViewBuilder private var detail: some View {
    if let chat = s.chats.first(where: { chat in
      let id = UnifiedChatID(profile: s.profile.id, key: chat.key)
      return chat.key == s.selected && (hub.unified ? hub.unifiedSelection == id : hub.openFolder?.contains(id) != false)
    }) {
      ThreadView(s: s, api: api, chat: chat, editName: { editLocalName(chat) })
        .id(UnifiedChatID(profile: s.profile.id, key: chat.key))
    } else {
      VStack(spacing: 13) {
        Image(systemName: "sailboat.fill").font(.system(size: 48)).foregroundStyle(Color.sea)
        Text("Выберите чат").font(.title2.bold())
        Text(hub.unified ? "Выберите переписку из любого аккаунта" : "Здесь появятся сообщения из \(s.profile.service.rawValue)")
          .foregroundStyle(.secondary)
        Button { hub.showingBeacon = true } label: {
          Label("Открыть Маяк   ⌘K", systemImage: "light.beacon.max.fill").font(.body.weight(.medium))
            .foregroundStyle(Harbor.accent).padding(.horizontal, 15).padding(.vertical, 9)
            .background(Harbor.accent.opacity(0.12), in: Capsule())
        }.buttonStyle(.plain).padding(.top, 6)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func editLocalName(_ chat: Chat) {
    guard !savingLocalName else { return }
    editedChat = chat
    localName = chat.visibleName ?? ""
    editingLocalName = true
  }

  private func saveLocalName(_ name: String, for chat: Chat) {
    guard !savingLocalName else { return }
    savingLocalName = true
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    Task {
      defer { savingLocalName = false }
      do {
        let response = try await api.setLocalName(key: chat.key, name: normalized)
        if response.ok {
          await s.reload()
        } else {
          nameSaveFailed = true
        }
      } catch {
        nameSaveFailed = true
      }
    }
  }
}
struct ThreadView: View {
  @ObservedObject var s: Session
  @EnvironmentObject private var hub: Hub
  let api: PingVela
  let chat: Chat
  let editName: () -> Void
  @StateObject var voice = VoiceController()
  @State var messages = [Message]()
  @State var search = ""
  @State var searching = false
  @State var more = false
  @State var reply: Message?
  @State private var forwarding: Message?
  @AppStorage("theme") private var theme = 0
  @AppStorage("incomingColor") private var incoming = BubbleTint.standard
  @AppStorage("outgoingColor") private var outgoing = BubbleTint.standard
  @AppStorage("messageScale") private var scale = 100
  @Environment(\.colorScheme) private var scheme
  @State var problem: String?
  @State var atEnd = true
  @State var jump = 0
  @State private var historyHint = ""
  @State private var expanded = false
  @State private var reachedStart = false
  @StateObject private var viewport = HistoryViewport()
  @State private var restoringScroll = false
  @State private var firstVisible: String?
  @State private var scrollID: String?
  @State private var loadingOlder = false
  @State private var pagingError = false

  private func loadEarlier() {
    guard more, !loadingOlder, !messages.isEmpty else { return }
    pagingError = false
    loadingOlder = true
    historyHint = ""
  }
  @Environment(\.scenePhase) private var phase
  @Environment(\.controlActiveState) private var window
  @State private var visibleTail: String?
  @State private var sendingRead = false
  @State private var readProblem: String?

  private var alertID: UnifiedChatID { UnifiedChatID(profile: s.profile.id, key: chat.key) }
  private var watchingTail: Bool {
    phase == .active && window == .key && !searching && atEnd && !hub.settings && !hub.showingBeacon && forwarding == nil && hub.editingFolder == nil
  }

  private var readTarget: ReadReceipt? {
    return ReadReceipt.target(
      chat: chat, selected: s.selected, visible: visibleTail,
      active: watchingTail, offline: s.offline, searching: searching)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Portrait(chat: chat, api: api, profile: s.profile, showMark: hub.unified, opensAvatar: true).scaleEffect(0.82).frame(width: 35, height: 35)
        Button { hub.select(s.profile) } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(chat.visibleTitle).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            if hub.unified {
              Text(s.profile.attribution(phone: s.accountPhone, multiple: true))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
          }
        }.help("Открыть профиль · " + s.profile.tooltip(phone: s.accountPhone))
          .accessibilityLabel(chat.visibleTitle + " · " + s.profile.attribution(phone: s.accountPhone, multiple: true))
        Spacer()
        BeaconMenu(row: UnifiedChat(profile: s.profile, chat: chat))
        ChatMuteButton(alerts: hub.alerts, id: alertID)
        if s.profile.service != .tg {
          Button(action: editName) {
            Image(systemName: "pencil").frame(width: 28, height: 28).contentShape(Rectangle())
          }
          .help("Изменить имя на этом Mac…")
          .accessibilityLabel("Изменить имя на этом Mac")
        }
        Button {
          searching.toggle()
          search = ""
        } label: {
          Image(systemName: "magnifyingglass").frame(width: 28, height: 28).contentShape(Rectangle())
            .foregroundStyle(searching ? Color.sea : Color.primary)
        }.keyboardShortcut("f").help("Поиск по переписке")
          .accessibilityLabel("Поиск по переписке")
      }.font(.system(size: 15)).buttonStyle(.plain).padding(.horizontal, 16)
        .padding(.top, 11).padding(.bottom, 9).background(theme == 3 ? Color.black : Harbor.sidebar)
      Divider()
      if searching { SearchBox(text: $search, title: "Искать в этом чате").padding(12) }
      if let readProblem, !s.offline {
        HStack {
          Text(readProblem).font(.callout).fixedSize(horizontal: false, vertical: true)
          Spacer()
          if let target = readTarget, !readProblem.contains("MAX_READ_LIMIT") {
            Button("Повторить") { Task { await markRead(target) } }.disabled(sendingRead)
          }
          Button("Закрыть") { self.readProblem = nil }
        }.padding(9).background(.orange.opacity(0.10))
      }
      if let problem = problem ?? voice.problem {
        HStack {
          Text(problem).foregroundStyle(.red)
          Spacer()
          Button("Закрыть") {
            self.problem = nil
            voice.problem = nil
          }
        }.padding(9)
      }
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing: 8) {
            if more {
              HStack {
                if loadingOlder {
                  ProgressView().controlSize(.small)
                  Text("Загружаем сообщения…").font(.callout).foregroundStyle(.secondary)
                } else if pagingError {
                  Button("Повторить загрузку", action: loadEarlier)
                } else {
                  Button("Загрузить предыдущие", action: loadEarlier)
                }
              }.frame(height: 26)
            }
            if !historyHint.isEmpty {
              Text(historyHint).font(.caption).foregroundStyle(.secondary)
            }
            if messages.isEmpty {
              Text(search.isEmpty ? "Пока нет сообщений" : "Ничего не найдено").foregroundStyle(
                .secondary)
            }
            let breaks = dayStarts
            ForEach(messages, id: \.id) { m in
              VStack(spacing: 8) {
                if breaks.contains(m.id) {
                  Text(date(m.time), format: .dateTime.day().month(.wide).year())
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 11).padding(.vertical, 4)
                    .background(.primary.opacity(0.055), in: Capsule())
                    .padding(.vertical, 3)
                }
                bubble(m)
              }.background {
                GeometryReader { proxy in
                  let visible = VisibleTail.visible(
                    height: proxy.size.height, viewport: proxy.bounds(of: .scrollView))
                  Color.clear
                    .preference(key: TopMessage.self, value: [m.id: proxy.frame(in: .scrollView).minY])
                    .preference(key: VisibleTail.self,
                      value: visible && m.id == messages.last?.id ? m.id : nil)
                }
              }.id(m.id)
            }
            Color.clear.frame(height: 1).id("end").onAppear { atEnd = true }.onDisappear {
              atEnd = false
            }
          }.scrollTargetLayout().padding(16).background(HistoryMarker(viewport: viewport))
        }.defaultScrollAnchor(.bottom)
          .onChange(of: scrollID) { _, anchor in
            if let anchor { reader.scrollTo(anchor, anchor: UnitPoint(x: 0.5, y: 0.025)) }
          }
          .onPreferenceChange(TopMessage.self) { rows in
            viewport.positions = rows
            if let id = rows.filter({ $0.value >= 0 }).min(by: { $0.value < $1.value })?.key {
              firstVisible = id
            }
          }
          .onChange(of: firstVisible) { previous, current in
            guard search.isEmpty, !pagingError, !restoringScroll else { return }
            if HistoryPaging.approachingStart(
              previous: messages.firstIndex { $0.id == previous },
              current: messages.firstIndex { $0.id == current },
              loading: loadingOlder, more: more
            ) { loadEarlier() }
          }
          .onPreferenceChange(VisibleTail.self) { visibleTail = $0 }
          .overlay(alignment: .bottomTrailing) {
            if !atEnd {
              Button {
                jump += 1
              } label: {
                Image(systemName: "arrow.down").padding(11).background(
                  .regularMaterial, in: Circle())
              }.buttonStyle(.plain).padding()
            }
          }
          .onChange(of: jump) { reader.scrollTo("end", anchor: .bottom) }
          .onChange(of: messages.last?.id) { if atEnd { reader.scrollTo("end", anchor: .bottom) } }
      }
      Divider()
      if let direct = s.transport {
        RecoveredAttachments(shelf: s.transfers, direct: direct, key: chat.key) {
          Task { await s.reload() }
        }.disabled(s.offline)
      }
      Composer(api: api, direct: s.transport, key: chat.key, voice: voice, reply: $reply) {
        search = ""
        searching = false
        jump += 1
        Task { await s.reload() }
      }.background(theme == 3 ? Color.black : Harbor.sidebar).disabled(s.offline)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .sheet(isPresented: Binding(get: { forwarding != nil }, set: { if !$0 { forwarding = nil } })) {
        if let message = forwarding {
          ForwardSheet(s: s, api: api, message: message).environmentObject(hub)
        }
      }
      .onChange(of: chat.lastId) { readProblem = nil }
      .onChange(of: watchingTail, initial: true) { _, visible in
        if visible { hub.alerts.visibleChat = alertID }
        else if hub.alerts.visibleChat == alertID { hub.alerts.visibleChat = nil }
      }
      .onChange(of: chat.unread) { if (chat.unread ?? 0) == 0 { readProblem = nil } }
      .task(id: readTarget) { [target = readTarget] in
        guard let target else { return }
        // Switching chats or losing focus cancels the pending receipt.
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        while sendingRead {
          do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !Task.isCancelled, !hub.showingBeacon, s.selected == target.key, !s.offline,
          s.chats.contains(where: {
            $0.key == target.key && $0.lastId == target.id && ($0.unread ?? 0) > 0
          }) else { return }
        await markRead(target)
      }
      .onChange(of: search) {
        expanded = false
        reachedStart = false
        loadingOlder = false
        pagingError = false
        historyHint = ""
        messages = []
        more = false
      }
      // A background update must never cancel an in-flight prepend.
      .task(id: "\(loadingOlder)-\(search)") {
        if loadingOlder { await prepend() }
      }
      .task(id: "\(s.revision)-\(loadingOlder)-\(search)") {
        if !loadingOlder { await refreshTail() }
      }
      #if DEBUG
        .onAppear {
          if ProcessInfo.processInfo.environment["PV_RENDER_DIR"] != nil {
            voice.transcripts["2:c01:4:0"] = "Я возьму плед и что-нибудь к чаю. До встречи у маяка!"
          }
        }
      #endif
      .onDisappear {
        if hub.alerts.visibleChat == alertID { hub.alerts.visibleChat = nil }
        voice.reset()
      }
  }
  @MainActor private func refreshTail() async {
    do {
      if !search.isEmpty { try await Task.sleep(for: .milliseconds(280)) }
      let fetched = try await api.messages(key: chat.key, query: search.isEmpty ? nil : search,
        take: HistoryPaging.size)
      try Task.checkCancellation()
      guard !loadingOlder else { return }
      let cutoff = s.removedThrough(chat.key)
      let rows = fetched.filter { LocalHistory.visible($0, after: cutoff) }
      if search.isEmpty && rows.count < fetched.count { reachedStart = true }
      let oldest = rows.map { $0.cursor.t }.min() ?? 0
      let keep = expanded && !rows.isEmpty ? messages.filter { $0.cursor.t <= oldest } : []
      messages = HistoryPaging.merge(rows, keep)
      more = !messages.isEmpty && !reachedStart && (search.isEmpty || rows.count == HistoryPaging.size)
    } catch {
      if !Task.isCancelled { problem = "Не удалось загрузить переписку." }
    }
  }

  @MainActor private func prepend() async {
    guard let first = messages.first else { loadingOlder = false; return }
    do {
      let wa = s.profile.service == .wa && search.isEmpty
      let maxPage = s.profile.service == .max && search.isEmpty && !s.offline
      if maxPage {
        let local = try await api.messages(key: chat.key, before: first.cursor,
          take: HistoryPaging.size, localOnly: true)
        try Task.checkCancellation()
        let visible = local.filter { LocalHistory.visible($0, after: s.removedThrough(chat.key)) }
        if !visible.isEmpty { await insertHistory(visible) }
        if visible.count < local.count {
          reachedStart = true
          more = false
          loadingOlder = false
          return
        }
      }
      try Task.checkCancellation()
      var rows = try await api.messages(key: chat.key, before: first.cursor,
        query: search.isEmpty ? nil : search, take: HistoryPaging.size,
        localOnly: s.offline ? true : nil)
      try Task.checkCancellation()
      if rows.isEmpty && search.isEmpty && s.offline {
        throw PingVelaError("offline")
      }
      if wa && rows.isEmpty {
        historyHint = "Запрашиваем историю с телефона…"
        do { try await api.requestHistory(key: chat.key, lastId: first.id) }
        catch let e as PingVelaError where e.code == "cooldown" { }
        for _ in 0..<10 {
          try await Task.sleep(for: .seconds(1))
          rows = try await api.messages(key: chat.key, before: first.cursor, take: HistoryPaging.size)
          if !rows.isEmpty { break }
        }
      }
      try Task.checkCancellation()
      let visible = rows.filter { LocalHistory.visible($0, after: s.removedThrough(chat.key)) }
      if visible.count < rows.count {
        await insertHistory(visible)
        reachedStart = true
        more = false
        loadingOlder = false
        historyHint = ""
        return
      }
      let added = rows.contains { ($0.cursor.t, $0.cursor.row) < (first.cursor.t, first.cursor.row) }
      reachedStart = !added && !wa
      more = !reachedStart
      historyHint = added ? "" : (wa
        ? "Телефон пока не передал более ранние сообщения. Проверьте связь и повторите позже."
        : "Более ранних сообщений нет")
      pagingError = !added && wa
      if added { await insertHistory(rows) }
    } catch {
      guard !Task.isCancelled else { return }
      pagingError = true
      historyHint = (error as? PingVelaError)?.code == "offline"
        ? "Показана локальная история. Для продолжения нужна связь."
        : "Не удалось загрузить предыдущие сообщения."
    }
    if !Task.isCancelled { loadingOlder = false }
  }

  @MainActor private func insertHistory(_ rows: [Message]) async {
    let merged = HistoryPaging.merge(rows, messages)
    guard merged != messages else { return }
    let anchor = viewport.first
    let grew = merged.count > messages.count
    expanded = true
    restoringScroll = grew
    messages = merged
    if grew, let anchor {
      scrollID = anchor.id
      await viewport.restore(anchor.id, y: anchor.y)
      scrollID = nil
    }
    restoringScroll = false
  }

  @MainActor private func markRead(_ target: ReadReceipt) async {
    guard !sendingRead else { return }
    sendingRead = true
    readProblem = nil
    defer { sendingRead = false }
    do {
      try await target.send(using: api)
      await s.reload()
    } catch {
      guard !Task.isCancelled else { return }
      await s.reload()
      guard !Task.isCancelled, !s.offline else { return }
      if s.selected == target.key,
        let current = s.chats.first(where: { $0.key == target.key }),
        current.lastId == target.id, (current.unread ?? 0) > 0 {
        readProblem = ReadReceipt.failure(error)
      }
    }
  }

  func act(_ action: @escaping () async throws -> Void) {
    Task {
      do {
        try await action()
        await s.reload()
      } catch { problem = "Не удалось выполнить действие. Проверьте соединение и права в чате." }
    }
  }
  private var dayStarts: Set<String> {
    let calendar = Calendar.current
    var last: Date?
    var result = Set<String>()
    for m in messages {
      let stamp = date(m.time)
      if last.map({ !calendar.isDate($0, inSameDayAs: stamp) }) ?? true {
        result.insert(m.id)
      }
      last = stamp
    }
    return result
  }

  func bubble(_ m: Message) -> some View {
    let mine = m.author == "Вы"
    let photo = m.files.count == 1 && (m.files[0].kind == .photo || m.files[0].kind == .sticker || m.files[0].kind == .video)
    let caption = MediaLayout.caption(m.body, hasVoice: m.files.contains { $0.kind == .voice },
      visual: photo ? m.files.first?.kind : nil)
    let column = photo ? AnyLayout(PhotoColumn()) : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
    let voiceOnly = m.files.count == 1 && m.files[0].kind == .voice && caption.isEmpty
    let photoOnly = photo && m.forwarded != true && caption.isEmpty && m.quote == nil && m.reactions.isEmpty
    let hasMedia = !m.files.isEmpty
    let author = displayName(m.author) ?? "Без имени"
    let showAuthor = !mine && author != chat.visibleName
    let imageTime = date(m.time).formatted(date: .omitted, time: .shortened)
    let receipt = mine ? m.delivery.flatMap { HistoryPaging.delivery[$0] } : nil
    let overlay = imageTime + (receipt == nil ? "" : (m.delivery == "accepted" ? " ✓" : " ✓✓"))
    return HStack(spacing: 0) {
      if mine { Spacer(minLength: 35) }
      column {
        if showAuthor {
          Text(author).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, photo ? 8 : 0).padding(.top, photo ? 4 : 0)
        }
        if m.forwarded == true {
          Label("Пересланное сообщение", systemImage: "arrowshape.turn.up.right")
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, photo ? 8 : 0)
        }
        if let q = m.quote {
          Text((displayName(q.author) ?? "Без имени") + " · " + q.body)
            .lineLimit(2).font(.callout).padding(7)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 7))
        }
        ForEach(m.files, id: \.index) { file in
          MediaTile(api: api, direct: s.transport, transfers: s.transfers, key: chat.key, message: m, file: file, voice: voice, inbox: s.voiceInbox,
            photoTime: photoOnly ? overlay : nil, inlineVoiceStamp: voiceOnly)
            .help(photoOnly ? (receipt ?? imageTime) : "")
            .layoutValue(key: PhotoTileKey.self, value: photo)
        }
        if !photoOnly && !voiceOnly {
          HStack(alignment: .lastTextBaseline, spacing: 9) {
            if !caption.isEmpty {
              Text(verbatim: caption).font(.system(size: 14.5 * CGFloat(scale) / 100)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasMedia { Spacer(minLength: 0) }
            MessageStamp(m: m)
          }
          .padding(.horizontal, photo ? 8 : 0).padding(.bottom, photo ? 4 : 0)
        }
        if !m.reactions.isEmpty {
          HStack(spacing: 4) {
            ForEach(m.reactions, id: \.emoji) { r in
              Text("\(r.emoji) \(r.count)").font(.caption).padding(.horizontal, 6).padding(.vertical, 3)
                .background(.primary.opacity(0.06), in: Capsule())
            }
          }
        }
      }
      .frame(maxWidth: hasMedia && !photo ? 294 : nil, alignment: .leading)
      .padding(.horizontal, photo ? (photoOnly && !showAuthor ? 0 : 3) : 11)
      .padding(.vertical, photo ? (photoOnly && !showAuthor ? 0 : 3) : (hasMedia ? 9 : 7))
      .background(
        photoOnly && !showAuthor ? Color.clear : (mine ? outgoing : incoming).color(mine: mine, dark: scheme == .dark, amoled: theme == 3),
        in: .rect(cornerRadius: 15)
      )
        .contextMenu {
          Button("Ответить") { reply = m }
          if ForwardBatch.supports(m, in: chat) {
            Button("Переслать…") { forwarding = m }
          }
          if !caption.isEmpty {
            Button("Скопировать") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(caption, forType: .string)
            }
          }
          Menu("Реакция") {
            ForEach(["👍", "❤️", "🔥", "😂", "👏"], id: \.self) { e in
              Button(e) { act { _ = try await api.react(key: chat.key, id: m.id, emoji: e) } }
            }
          }
        }
      if !mine { Spacer(minLength: 35) }
    }
  }
}
