import PingVela
import SwiftUI

extension Session {
  /// Contacts without messages may sort after every active conversation.
  func openContactChat(_ key: String) async throws {
    guard let bridge = transport, let api else { throw PingVelaError("CONTACT_OFFLINE") }
    var list = [Chat]()
    var seen = Set<String>()
    var offset = 0
    while true {
      let page = try await api.chats(.init(take: 100, offset: offset))
      try Task.checkCancellation()
      guard transport === bridge else { throw PingVelaError("CONTACT_OFFLINE") }
      let before = list.count
      list.append(contentsOf: page.filter { seen.insert($0.key).inserted })
      offset += page.count
      if seen.contains(key) && (offset >= limit || page.count < 100) {
        limit = max(limit, ((offset + 99) / 100) * 100)
        chats = visibleChats(list)
        guard chats.contains(where: { $0.key == key }) else {
          throw PingVelaError("CHAT_REMOVED_LOCALLY")
        }
        more = page.count == 100
        selected = key
        revision += 1
        return
      }
      guard page.count == 100, list.count > before else { throw PingVelaError("CONTACT_STORAGE") }
    }
  }
}

struct NewContact: View {
  @ObservedObject var s: Session
  let onOpened: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var phone = ""
  @State private var name = ""
  @State private var match: ContactMatch?
  @State private var saved: ContactChat?
  @State private var error: String?
  @State private var busy = false

  private var action: String {
    if saved != nil { return "Открыть чат" }
    if match == nil { return "Найти" }
    return s.profile.service == .max ? "Добавить в MAX и открыть" : "Открыть чат"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Mark(profile: s.profile, size: 38)
        VStack(alignment: .leading) {
          Text("Новый контакт").font(.title2.bold())
          Text(s.profile.attribution(phone: s.accountPhone, multiple: true)).foregroundStyle(.secondary)
        }
      }
      if let match {
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text(match.title).font(.headline).lineLimit(2)
            if match.title != phone { Text(phone).foregroundStyle(.secondary) }
          }
          Spacer()
          if saved == nil {
            Button("Изменить номер") { self.match = nil; name = ""; error = nil }
              .buttonStyle(.link)
          }
        }.padding(12).background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
        if saved == nil {
          TextField("Имя в PingVela (необязательно)", text: $name).controlSize(.large)
          Text(s.profile.service == .max
            ? "Контакт будет добавлен в MAX. Указанное имя сохранится только в этом профиле PingVela."
            : "Контакт сохранится только в этом профиле PingVela. Адресная книга не изменится.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      } else {
        VStack(alignment: .leading, spacing: 8) {
          Text("Номер телефона с кодом страны").font(.headline)
          TextField("+7 900 000-00-00", text: $phone).controlSize(.large)
          Text("Для поиска номер будет передан в \(s.profile.service.rawValue).")
            .foregroundStyle(.secondary)
        }
      }
      if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
      HStack {
        if busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(action) { submit() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
          .disabled(phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(24).frame(width: 430).disabled(busy).interactiveDismissDisabled(busy)
  }

  private func submit() {
    guard !busy else { return }
    busy = true
    error = nil
    Task { @MainActor in
      defer { busy = false }
      do {
        guard let api = s.api else { throw PingVelaError("CONTACT_OFFLINE") }
        guard let match else {
          self.match = try await api.lookupContact(phone: phone)
          return
        }
        if saved == nil {
          saved = try await api.addContact(phone: phone, contactId: match.contactId, name: name)
        }
        guard let saved else { return }
        try await s.openContactChat(saved.key)
        onOpened()
        dismiss()
      } catch let error as PingVelaError where error.code == "CHAT_REMOVED_LOCALLY" {
        self.error = "Чат удалён с этого Mac. Он появится снова после нового сообщения."
      } catch {
        if saved != nil {
          self.error = "Контакт сохранён. Не удалось открыть чат. Повторите открытие."
          return
        }
        switch (error as? PingVelaError)?.code {
        case "INVALID_PHONE": self.error = "Проверьте номер и код страны."
        case "INVALID_NAME": self.error = "Введите имя до 80 символов без переносов строк."
        case "CONTACT_CHANGED":
          self.match = nil
          name = ""
          self.error = "Данные контакта изменились. Проверьте номер и повторите поиск."
        case "CONTACT_OFFLINE": self.error = "Нет связи с сервисом. Дождитесь подключения."
        case "CONTACT_LIMIT": self.error = "Сервис временно ограничил запросы. Попробуйте позже."
        case "CONTACT_UNAVAILABLE": self.error = "Контакт не найден или недоступен для поиска."
        case "CONTACT_REJECTED": self.error = "Сервис отклонил запрос."
        case "CONTACT_STORAGE": self.error = "Не удалось сохранить чат на Mac."
        default: self.error = "Не удалось завершить операцию. Проверьте подключение и повторите."
        }
      }
    }
  }
}
