import PingVela
import SwiftUI

@MainActor final class ForwardBatch: ObservableObject {
  @Published private(set) var selected = Set<String>()
  @Published private(set) var sent = Set<String>()
  @Published private(set) var failures = [String: String]()
  @Published private(set) var busy = false

  static func supports(_ message: Message, in chat: Chat) -> Bool {
    message.key == chat.key && !message.id.isEmpty && !message.files.contains { $0.transient == true }
  }

  static func recipients(_ chats: [Chat], source: Chat, query: String) -> [Chat] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return chats.filter {
      $0.account == source.account && $0.source == source.source &&
        (term.isEmpty || $0.visibleTitle.localizedCaseInsensitiveContains(term)
          || $0.nickname?.localizedCaseInsensitiveContains(term) == true)
    }
  }

  func toggle(_ key: String) {
    guard !busy, !sent.contains(key) else { return }
    if !selected.insert(key).inserted { selected.remove(key) }
  }

  func prune(_ keys: Set<String>) {
    guard !busy else { return }
    selected.formIntersection(keys)
    failures = failures.filter { keys.contains($0.key) }
  }

  func submit(message: Message, source: Chat, api: PingVela, available: () -> [Chat]) async {
    guard !busy, Self.supports(message, in: source) else { return }
    busy = true
    defer { busy = false }
    let targets = selected.subtracting(sent)
    for key in targets.sorted() {
      guard !Task.isCancelled else { break }
      guard Self.recipients(available(), source: source, query: "").contains(where: { $0.key == key }) else {
        failures[key] = "Чат недоступен. Проверьте подключение и список чатов."
        continue
      }
      do {
        _ = try await api.command(key: message.key, request: .forward(id: message.id, to: key))
        sent.insert(key)
        selected.remove(key)
        failures[key] = nil
      } catch {
        failures[key] = Self.failure(error)
      }
    }
  }

  private static func failure(_ error: Error) -> String {
    switch (error as? PingVelaError)?.code {
    case "UNSUPPORTED_MESSAGE": return "Это сообщение нельзя переслать."
    case "MAX_FORWARD_DENIED": return "MAX запретил пересылку."
    case "MAX_FORWARD_SOURCE", "MAX_FORWARD_MISSING": return "Сообщение или чат недоступны."
    case "MAX_FORWARD_TARGET": return "Чат получателя недоступен."
    case "MAX_FORWARD_FORMAT": return "MAX отклонил формат сообщения."
    case "MAX_FORWARD_REJECTED": return "MAX отклонил пересылку."
    case "MAX_LIMIT": return "Слишком много запросов. Повторите позже."
    default: return "Отправка не подтверждена. Проверьте чат перед повтором."
    }
  }
}

struct ForwardSheet: View {
  @ObservedObject var s: Session
  let api: PingVela
  let message: Message
  @EnvironmentObject private var hub: Hub
  @Environment(\.dismiss) private var dismiss
  @StateObject private var batch = ForwardBatch()
  @State private var query = ""
  @State private var chosenOnly = false

  private var chats: [Chat] {
    s.chats.filter { !hub.chatPreferences.isHidden(UnifiedChatID(profile: s.profile.id, key: $0.key)) }
  }

  private var connected: Bool {
    hub.session(for: s.profile.id) === s && s.connectionState == .connected
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Кому переслать").font(.title2.bold())
      Text(s.profile.sourceLabel).font(.caption).foregroundStyle(.secondary)
      Text(verbatim: message.body.isEmpty ? message.files.first?.name ?? "Вложение" : message.body)
        .lineLimit(2)
      if let source = s.chats.first(where: { $0.key == message.key }) {
        let recipients = ForwardBatch.recipients(chats, source: source, query: query)
        let rows = recipients.filter { !chosenOnly || batch.selected.contains($0.key) }
        HStack {
          SearchBox(text: $query, title: "Поиск по чатам")
          Toggle("Выбрано · \(batch.selected.count)", isOn: $chosenOnly).toggleStyle(.button)
        }
        List {
          ForEach(rows, id: \.key) { chat in
            let sent = batch.sent.contains(chat.key)
            Toggle(isOn: Binding(get: { batch.selected.contains(chat.key) }, set: { _ in batch.toggle(chat.key) })) {
              HStack {
                Text(verbatim: chat.visibleTitle).lineLimit(1)
                Spacer()
                if sent { Text("Отправлено").foregroundStyle(.secondary) }
              }
            }.disabled(sent || batch.busy)
            if let error = batch.failures[chat.key] {
              Text(error).font(.caption).foregroundStyle(.red)
            }
          }
          if rows.isEmpty { Text("Чаты не найдены").foregroundStyle(.secondary) }
          if s.more && !chosenOnly {
            Button("Показать ещё") {
              s.limit += 100
              Task { await s.reload() }
            }.disabled(batch.busy)
          }
        }
        .onChange(of: Set(chats.map(\.key))) { _, keys in batch.prune(keys) }
        if !connected { Text(s.connectionState.label).foregroundStyle(.secondary) }
        HStack {
          Button("Закрыть") { dismiss() }.keyboardShortcut(.cancelAction).disabled(batch.busy)
          Spacer()
          if batch.busy { ProgressView().controlSize(.small) }
          if !batch.sent.isEmpty { Text("Отправлено · \(batch.sent.count)") }
          Button(batch.selected.isDisjoint(with: batch.failures.keys)
            ? "Переслать · \(batch.selected.count)" : "Повторить · \(batch.selected.count)") {
            Task { @MainActor in
              guard !batch.busy else { return }
              await batch.submit(message: message, source: source, api: api) {
                connected ? chats : []
              }
              query = ""
              let complete = batch.selected.isEmpty
              batch.prune(Set(chats.map(\.key)))
              chosenOnly = !batch.selected.isEmpty
              if complete { dismiss() }
              await s.reload()
            }
          }.buttonStyle(.borderedProminent)
            .disabled(!connected || batch.busy || batch.selected.isEmpty)
        }
      } else {
        Text("Исходный чат недоступен.")
        Button("Закрыть") { dismiss() }.disabled(batch.busy)
      }
    }.padding(20).frame(width: 460, height: 510).interactiveDismissDisabled(batch.busy)
  }
}
