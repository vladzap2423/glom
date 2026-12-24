import SwiftUI

struct AgentShortcut: View {
  @ObservedObject var access: AgentAccess
  @EnvironmentObject var hub: Hub
  var body: some View {
    if !access.proposals.isEmpty {
      Button {
        hub.openSettings(.agents)
      } label: {
        Image(systemName: "paperplane.circle.fill").font(.title)
          .overlay(alignment: .topTrailing) { Circle().fill(.orange).frame(width: 9, height: 9) }
      }.help("Проверить сообщения от агента").accessibilityLabel("Заявки на отправку")
    }
  }
}

struct AgentSettings: View {
  @EnvironmentObject var hub: Hub
  @ObservedObject var access: AgentAccess
  @State private var pendingTab = false
  @State private var showingAdd = false
  @State private var copied: String?
  @State private var revoke: AgentClient?
  @State private var rotate: AgentClient?
  @State private var confirmingDisable = false
  @State private var copiedClient: UUID?

  var body: some View {
    VStack(spacing: 0) {
      Picker("Раздел", selection: $pendingTab) {
        Text("Доступ").tag(false)
        Text("На проверке · \(access.proposals.count)").tag(true)
      }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20)
      Form {
        if let message = access.problem { Text(message).foregroundStyle(.red) }
        if pendingTab { proposals } else { clients }
      }.formStyle(.grouped)
    }
    .onAppear { pendingTab = !access.proposals.isEmpty }
    .alert(
      "Отозвать доступ клиента?",
      isPresented: Binding(get: { revoke != nil }, set: { if !$0 { revoke = nil } })
    ) {
      Button("Отмена", role: .cancel) { revoke = nil }
      Button("Отозвать", role: .destructive) {
        if let id = revoke?.id { access.revokeClient(id) }
        revoke = nil
      }
    } message: {
      Text("Ключ этого клиента перестанет работать. Другие клиенты сохранят доступ.")
    }
    .alert(
      "Сменить ключ клиента?",
      isPresented: Binding(get: { rotate != nil }, set: { if !$0 { rotate = nil } })
    ) {
      Button("Отмена", role: .cancel) { rotate = nil }
      Button("Сменить ключ", role: .destructive) {
        if let id = rotate?.id { Task { await access.rotate(id: id) } }
        rotate = nil
      }
    } message: {
      Text("Старый ключ сразу перестанет работать. Новый ключ можно будет скопировать отдельно.")
    }
    .confirmationDialog(
      "Выключить локальный MCP?", isPresented: $confirmingDisable, titleVisibility: .visible
    ) {
      Button("Выключить и аннулировать ключи", role: .destructive) {
        copied = nil
        Task { await access.setEnabled(false) }
      }
      Button("Отмена", role: .cancel) {}
    } message: {
      Text("Ключи всех клиентов перестанут работать. Настройки клиентов сохранятся.")
    }
    .sheet(isPresented: $showingAdd) { AddAgentClient(access: access) }

  }

  private var clients: some View {
    Group {
      Section {
        Toggle(
          "Локальный MCP на этом Mac",
          isOn: Binding(
            get: { access.enabled },
            set: { value in
              if !value && !access.policy.clients.isEmpty {
                confirmingDisable = true
                return
              }
              copied = nil
              Task { await access.setEnabled(value) }
            })
        )
        .disabled(access.authorizing)
        Toggle("Запускать MCP при открытии PingVela", isOn: Binding(
          get: { access.policy.autoStart },
          set: { value in Task { await access.setAutoStart(value) } }))
          .disabled(access.authorizing || (!access.policy.autoStart &&
            (!access.enabled || access.policy.clients.isEmpty)))
        Label("Доступ только по личному ключу клиента", systemImage: "lock.shield")
          .font(.callout.weight(.medium))
        Text(
          "Для включения и выдачи ключей macOS запросит подтверждение. При автозапуске клиенты получают доступ сразу, в том числе к отправке без проверки, если вы её разрешили."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Section("Клиенты") {
        if access.policy.clients.isEmpty {
          Text("Клиенты ещё не добавлены.").foregroundStyle(.secondary)
        }
        ForEach(access.policy.clients) { client in
          VStack(alignment: .leading, spacing: 7) {
            HStack {
              Text(client.name).font(.headline)
              Spacer()
              Button("Отозвать") { revoke = client }
            }
            if client.profiles.isEmpty {
              DisclosureGroup(accessDescription(client)) {
                ForEach(client.grants) { grant in
                  HStack {
                    if let profile = hub.saved.first(where: { $0.id == grant.profile }) {
                      Mark(profile: profile, size: 20)
                    }
                    Text(verbatim: grant.title).lineLimit(1)
                    Spacer()
                    Text(verbatim: grant.alias).font(.caption.monospaced()).textSelection(.enabled)
                  }
                }
              }
            } else {
              Text(accessDescription(client)).font(.callout).foregroundStyle(.orange)
            }
            if client.allowSend {
              let resume = access.canResumeWithDirectSend(client)
              Toggle(
                "Отправлять без подтверждения",
                isOn: Binding(
                  get: { client.directSend },
                  set: { value in Task { await access.setDirectSend(id: client.id, enabled: value) }
                  })
              )
              .toggleStyle(.switch).controlSize(.small)
              .disabled(access.authorizing || (!access.enabled && !resume && !client.directSend))
              .accessibilityLabel("Отправлять без подтверждения · \(client.name)")
              Text(
                client.directSend
                  ? (access.enabled
                    ? "Клиент может сразу писать во все разрешённые ему чаты. Выключите, чтобы вернуть проверку."
                    : "MCP на паузе. После включения клиент сможет писать без подтверждения.")
                  : (resume
                    ? "Переключатель включит MCP и прямую отправку для этого клиента. Потребуется Touch ID или пароль Mac."
                    : "Новые сообщения поступают на проверку. При смене режима ожидающие заявки отменяются.")
              ).font(.caption).foregroundStyle(client.directSend ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
              Text("Только чтение").font(.caption).foregroundStyle(.secondary)
            }
            if access.enabled {
              HStack {
                Button("Скопировать настройки") { copyConfig(client: client, onlyKey: false) }
                Button("Ключ для бота") { copyConfig(client: client, onlyKey: true) }
                Button("Сменить ключ…") { rotate = client }
              }.controlSize(.small).disabled(access.authorizing)
              if copiedClient == client.id, let copied {
                Text(copied).font(.caption).foregroundStyle(.secondary)
              }
            }
          }.padding(.vertical, 3)
        }
        Button("Добавить клиента…") { showingAdd = true }.disabled(!access.enabled)
        if !access.enabled {
          Text("Включите MCP, чтобы добавить клиента и создать ключ.").font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      Section {
        Text(
          "Выключение аннулирует все ключи. Чтобы отключить одного клиента, нажмите «Отозвать» рядом с его именем."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var proposals: some View {
    Group {
      if let notice = access.notice { Text(notice).foregroundStyle(.secondary) }
      if access.proposals.isEmpty { Label("Нет сообщений для проверки", systemImage: "tray") }
      ForEach(access.proposals) { item in
        VStack(alignment: .leading, spacing: 8) {
          Text(item.clientName).font(.caption).foregroundStyle(.secondary)
          let g = item.grant
          if let profile = hub.saved.first(where: { $0.id == g.profile }) {
            HStack {
              Mark(profile: profile)
              VStack(alignment: .leading) {
                Text(access.resolve(g)?.chat?.title ?? g.title).font(.headline)
                Text(profile.tooltip(phone: hub.session(for: g.profile)?.accountPhone)).font(
                  .caption)
              }
            }
          }
          if let reply = item.reply {
            Text("Ответ на сообщение \(reply)").font(.caption).textSelection(.enabled)
          }
          Text(verbatim: item.text).textSelection(.enabled).fixedSize(
            horizontal: false, vertical: true)
          HStack {
            Text("До \(item.expires.formatted(date: .omitted, time: .standard))").font(.caption)
            Spacer()
            Button("Отклонить") { Task { await access.decide(item.id, approve: false) } }
            Button("Отправить") { Task { await access.decide(item.id, approve: true) } }
              .buttonStyle(.borderedProminent)
          }
        }.padding(.vertical, 4)
      }
    }
  }

  private func accessDescription(_ client: AgentClient) -> String {
    if !client.profiles.isEmpty {
      let names = client.profiles.compactMap { id in
        hub.saved.first(where: { $0.id == id })?.sourceLabel
      }
      return
        "Всё приложение · профили \(names.isEmpty ? "\(client.profiles.count)" : names.joined(separator: ", "))"
    }
    return "Выбранные чаты · \(client.grants.count)"
  }

  private func copyConfig(client: AgentClient, onlyKey: Bool) {
    guard access.enabled else { return }
    Task {
      guard let token = await access.export(id: client.id) else { return }
      let path = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/PingVelaMCP").path
      let object: [String: Any] = [
        "mcpServers": [
          "pingvela": ["command": path, "env": ["PINGVELA_MCP_TOKEN": token.base64EncodedString()]]
        ]
      ]
      guard
        let json = try? JSONSerialization.data(
          withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes])
      else { return }
      NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
      NSPasteboard.general.setData(
        Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.Concealed"))
      let value = onlyKey ? token.base64EncodedString() : String(decoding: json, as: UTF8.self)
      guard NSPasteboard.general.setString(value, forType: .string) else { return }
      let count = NSPasteboard.general.changeCount
      copied = onlyKey ? "Ключ скопирован на минуту." : "Настройки скопированы на минуту."
      copiedClient = client.id
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(60))
        if NSPasteboard.general.changeCount == count {
          NSPasteboard.general.clearContents()
          copied = nil
          copiedClient = nil
        }
      }
    }
  }
}

struct AddAgentClient: View {
  @EnvironmentObject var hub: Hub
  @ObservedObject var access: AgentAccess
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var allApp = false
  init(access: AgentAccess, allApp: Bool = false) {
    self.access = access
    _allApp = State(initialValue: allApp)
  }
  @State private var confirmedAll = false
  @State private var allowSend = false
  @State private var search = ""
  @State private var selected = Set<UnifiedChatID>()
  @State private var aliases: [UnifiedChatID: String] = [:]
  @State private var groups: [UnifiedChatID: Bool] = [:]
  @State private var loading = false
  private var rows: [UnifiedChat] {
    hub.unifiedRows.filter { row in
      search.isEmpty || row.chat.title.localizedCaseInsensitiveContains(search)
        || row.profile.name.localizedCaseInsensitiveContains(search)
    }
  }
  private var selectedRows: [UnifiedChat] { hub.unifiedRows.filter { selected.contains($0.id) } }
  private var grants: [AgentGrant] {
    selectedRows.compactMap { row in
      let alias = aliases[row.id] ?? ""
      guard AgentAccess.validAlias(alias) else { return nil }
      return AgentGrant(
        profile: row.profile.id, key: row.chat.key, title: row.chat.title, alias: alias,
        group: groups[row.id]
          ?? (row.chat.id.hasSuffix("@g.us")
            || (row.profile.service != .wa && row.chat.id.hasPrefix("-"))),
        send: allowSend)
    }
  }
  private var valid: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (allApp
        ? confirmedAll && !hub.saved.isEmpty
        : !selected.isEmpty && grants.count == selected.count
          && Set(grants.map(\.alias)).count == selected.count)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Добавить клиента").font(.title3.bold())
        Spacer()
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      TextField("Имя клиента, например «Помощник»", text: $name).textFieldStyle(.roundedBorder)
      Picker("Объём доступа", selection: $allApp) {
        Text("Выбранные чаты").tag(false)
        Text("Всё приложение").tag(true)
      }.pickerStyle(.segmented)
      if allApp {
        Text(
          "Клиент увидит историю и новые чаты этих аккаунтов. Аккаунты, которые вы подключите позже, останутся закрыты."
        )
        .font(.caption).foregroundStyle(.secondary)
        ScrollView {
          VStack(alignment: .leading, spacing: 5) {
            ForEach(hub.saved) { profile in
              HStack {
                Mark(profile: profile, size: 25)
                Text(profile.name).lineLimit(1)
                Spacer()
                Text(
                  profile.service.rawValue
                    + (hub.session(for: profile.id)?.accountPhone.map { " · •• " + $0.suffix(4) }
                      ?? "")
                )
                .font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }.frame(maxHeight: 174)
          .padding(10).background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 10))
        Toggle("Разрешаю читать историю всех перечисленных аккаунтов", isOn: $confirmedAll)
          .toggleStyle(.checkbox)
      } else {
        SearchBox(text: $search, title: "Поиск по чату или профилю")
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(rows) { row in
              let key = row.id
              Toggle(
                isOn: Binding(
                  get: { selected.contains(key) },
                  set: { on in
                    if on {
                      selected.insert(key)
                      if aliases[key] == nil { aliases[key] = Self.alias(for: row.chat.title) }
                    } else {
                      selected.remove(key)
                    }
                  })
              ) {
                HStack {
                  Mark(profile: row.profile, size: 25)
                  VStack(alignment: .leading) {
                    Text(row.chat.title).lineLimit(1)
                    Text(
                      row.profile.attribution(
                        phone: hub.session(for: row.profile.id)?.accountPhone, multiple: true)
                    ).font(.caption).foregroundStyle(.secondary)
                  }
                }
              }.toggleStyle(.checkbox)
              if selected.contains(key) {
                TextField(
                  "Короткое имя чата для агента",
                  text: Binding(get: { aliases[key] ?? "" }, set: { aliases[key] = $0 })
                )
                .textFieldStyle(.roundedBorder).padding(.leading, 32)
                Toggle(
                  "Группа",
                  isOn: Binding(
                    get: {
                      groups[key]
                        ?? (row.chat.id.hasSuffix("@g.us")
                          || (row.profile.service != .wa && row.chat.id.hasPrefix("-")))
                    }, set: { groups[key] = $0 })
                ).toggleStyle(.switch).padding(.leading, 32)
              }
            }
            if hub.saved.contains(where: { hub.session(for: $0.id)?.more == true }) {
              Button(loading ? "Загружаю…" : "Загрузить ещё") {
                loading = true
                Task {
                  for p in hub.saved {
                    if let session = hub.session(for: p.id), session.more {
                      session.limit += 100
                      await session.reload()
                    }
                  }
                  loading = false
                }
              }.disabled(loading)
            }
          }
        }.frame(minHeight: 140)
      }
      Toggle("Предлагать сообщения на проверку", isOn: $allowSend)
      if !allApp && !selected.isEmpty
        && (grants.count != selected.count || Set(grants.map(\.alias)).count != selected.count)
      {
        Text(
          "Задайте каждому чату уникальное имя до 64 знаков. Подойдут латинские буквы, цифры, дефис и подчёркивание."
        )
        .font(.caption).foregroundStyle(.red)
      }
      Text(
        "Чтение не меняет счётчики. Прямую отправку можно включить в карточке клиента после его создания."
      )
      .font(.caption).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("Добавить клиента") {
          guard valid else { return }
          let profiles = allApp ? hub.saved.map(\.id) : []
          Task {
            let id: UUID? = await access.addClient(
              name: name.trimmingCharacters(in: .whitespacesAndNewlines), profiles: profiles,
              grants: allApp ? [] : grants, allowSend: allowSend)
            if id != nil { dismiss() }
          }
        }.buttonStyle(.borderedProminent).disabled(!valid || access.authorizing)
      }
      if let problem = access.problem { Text(problem).font(.caption).foregroundStyle(.red) }
    }.padding(20).frame(width: 520, height: allApp ? 465 : 560)
      .disabled(access.authorizing)
      .onChange(of: allApp) { _, value in if !value { confirmedAll = false } }
      .onChange(of: hub.saved.map(\.id)) { _, _ in confirmedAll = false }
  }

  nonisolated private static func alias(for title: String) -> String {
    let folded = title.lowercased().map { ch -> Character in
      ch.isASCII && (ch.isLetter || ch.isNumber) ? ch : "-"
    }
    let result = String(folded).split(separator: "-").joined(separator: "-").prefix(48)
    let value = String(result).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return !value.isEmpty && value.utf8.count <= 64
      && value.utf8.allSatisfy {
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
          || $0 == 95
      } ? value : "chat-\(UUID().uuidString.prefix(8).lowercased())"
  }
}
