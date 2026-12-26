import SwiftUI
import PingVela

struct ChatList: View {
    @EnvironmentObject private var inbox: Inbox
    @EnvironmentObject private var beacon: BeaconStore
    let rows: [InboxItem]
    let open: (InboxItem) -> Void
    @State private var selected: UUID?
    @State private var query = ""
    @State private var unread = false
    @State private var compose = false
    @State private var created: InboxItem?

    private var profiles: [Profile] {
        if !inbox.sessions.isEmpty { return inbox.sessions.map(\.profile) }
        var seen = Set<UUID>()
        return rows.map(\.profile).filter { seen.insert($0.id).inserted }
    }

    private var filtered: [InboxItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { row in
            (selected == nil || row.profile.id == selected) && (!unread || row.chat.unread ?? 0 > 0) &&
            (term.isEmpty || [row.title, row.profile.title, row.chat.preview ?? ""].contains { $0.localizedCaseInsensitiveContains(term) })
        }
    }

    var body: some View {
        List {
            if profiles.count > 1 || !rows.isEmpty {
                filters.listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
            }
            ForEach(inbox.sessions.filter { (selected == nil || selected == $0.id) && (!$0.online || $0.syncIssue) }) { s in
                Button {
                    if s.authorized { Task { await s.refresh() } }
                    else { inbox.login = s }
                } label: {
                    AccountLabel(session: s)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profiles.open." + s.profile.service.rawValue)
            }
            let entries = filtered
            if entries.isEmpty {
                Notice(title: query.isEmpty ? (unread ? "Всё прочитано" : "Здесь появятся чаты") : "Совпадений нет",
                       icon: unread ? "checkmark.bubble" : "bubble.left.and.bubble.right",
                       detail: query.isEmpty ? (unread ? "В этом списке нет непрочитанных сообщений." :
                        (inbox.sessions.contains(where: { $0.authorized }) ? "Потяните вниз, чтобы обновить список." : "Выберите аккаунт выше, чтобы продолжить вход.")) :
                        "Попробуйте другое имя или фразу из последнего сообщения.")
                    .listRowSeparator(.hidden)
            }
            ForEach(entries) { row in
                Button { open(row) } label: {
                    ChatLine(item: row, multiple: profiles.count > 1 && selected == nil)
                }.buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if beacon.hasReminder(row) {
                            Button { beacon.clear(row) } label: { Label("Снять", systemImage: "clock.badge.xmark") }.tint(.gray)
                        } else {
                            Button { beacon.remind(row, at: Date().addingTimeInterval(3600)) } label: {
                                Label("Через час", systemImage: "clock")
                            }.tint(.orange)
                        }
                    }
                    .accessibilityIdentifier("inbox.chat")
            }
        }
        .listStyle(.plain)
        .refreshable { await inbox.refresh() }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Чаты и последние сообщения")
        .navigationTitle("Чаты")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                AddMenu { Image(systemName: "person.crop.circle.badge.plus") }
            }
            ToolbarItem(placement: .primaryAction) {
                if inbox.sessions.contains(where: \.online) {
                    Button { compose = true } label: { Label("Новый чат",systemImage: "square.and.pencil") }
                }
            }
        }
        .sheet(isPresented: $compose, onDismiss: {
            if let created { self.created = nil; open(created) }
        }) {
            NewChat(selected: selected) { item in created = item; compose = false }
                .privacyCover()
        }
        .onChange(of: profiles.map(\.id)) { ids in if let selected, !ids.contains(selected) { self.selected = nil } }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Все", active: selected == nil && !unread) { selected = nil; unread = false }
                chip("Непрочитанные", active: unread) { unread.toggle() }
                if profiles.count > 1 {
                    ForEach(profiles) { p in
                        chip(p.title, active: selected == p.id, profile: p) {
                            selected = selected == p.id ? nil : p.id
                        }
                    }
                }
            }.padding(.horizontal, 16)
        }
    }

    private func chip(_ name: String, active: Bool, profile: Profile? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let p = profile { ServiceMark(service: p.service, size: 18, number: p.number) }
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            }.padding(.horizontal, 14).frame(minHeight: 36)
                .background(active ? accent.opacity(0.15) : backdrop, in: Capsule())
                .foregroundStyle(active ? accent : Color.secondary)
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct AccountLabel: View {
    @ObservedObject var session: ProfileSession
    private var status: String {
        if session.syncIssue { return "Обновить список чатов" }
        if session.online { return session.phone ?? "Подключено" }
        if session.waiting || session.busy { return "Подключение…" }
        return session.authorized ? "Локальная история" : "Продолжить вход"
    }
    var body: some View {
        HStack(spacing: 12) {
            ServiceMark(service: session.profile.service, size: 38, number: session.profile.number)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(session.profile.title).font(.headline).lineLimit(1)
                    Circle().fill(session.online ? Color.green : Color.orange).frame(width: 7,height: 7)
                        .accessibilityLabel(session.online ? "Подключено" : "Нет подключения")
                }
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if session.busy { ProgressView() }
            else if !session.authorized { Image(systemName: "arrow.right").foregroundStyle(accent) }
        }.contentShape(Rectangle()).padding(.vertical, 4)
    }
}

private struct ChatLine: View {
    let item: InboxItem
    let multiple: Bool
    private var stamp: String {
        guard let milliseconds = item.chat.lastTime, milliseconds > 0 else { return "" }
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ru_RU"))) }
        if cal.isDateInYesterday(date) { return "Вчера" }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier:"ru_RU")))
    }
    var body: some View {
        let count = item.chat.unread ?? 0
        HStack(spacing: 13) {
            ChatPortrait(item: item, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).font(.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(stamp).font(.caption).foregroundStyle(count > 0 ? accent : .secondary).fixedSize()
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if multiple {
                            Text(item.profile.title).font(.caption.weight(.medium)).foregroundStyle(accent).lineLimit(1)
                        }
                        Text(item.chat.preview.flatMap { $0.isEmpty ? nil : $0 } ?? "Открыть чат")
                            .font(.subheadline).lineLimit(multiple ? 1 : 2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if count > 0 {
                        Text(count > 999 ? "999+" : String(count)).font(.caption.bold()).monospacedDigit()
                            .foregroundStyle(Color(uiColor: .systemBackground)).padding(.horizontal, 6)
                            .frame(minWidth: 22, minHeight: 22).background(accent, in: Capsule()).fixedSize()
                    }
                }
            }
        }.padding(.vertical, 4).contentShape(Rectangle())
    }
}

private struct NewChat: View {
    @EnvironmentObject var inbox: Inbox
    @Environment(\.dismiss) private var dismiss
    @State var selected: UUID?
    let open: (InboxItem) -> Void
    @State private var phone = ""
    @State private var name = ""
    @State private var match: ContactMatch?
    @State private var busy = false
    @State private var error: String?
    private var sessions: [ProfileSession] { inbox.sessions.filter(\.online) }
    private var session: ProfileSession? { sessions.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Аккаунт") {
                    Picker("Отправитель", selection: $selected) {
                        ForEach(sessions) { s in Text(s.profile.title).tag(Optional(s.id)) }
                    }
                }
                Section("Номер телефона с кодом страны") {
                    TextField("+7 900 000-00-00", text: $phone).keyboardType(.phonePad)
                    if let match {
                        Label(match.title, systemImage: "person.crop.circle")
                        TextField("Имя контакта", text: $name)
                    }
                }
                Section {
                    Button(match == nil ? "Найти контакт" : "Добавить и открыть чат") {
                        Task { await proceed() }
                    }.disabled(session == nil || phone.isEmpty)
                    if busy { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red) }
                } footer: { Text("Поиск выполняется только в выбранном аккаунте. Сообщение не отправляется.") }
            }.disabled(busy)
                .navigationTitle("Новый чат").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) } }
                .onAppear { if session == nil { selected = sessions.first?.id } }
                .onChange(of: selected) { _ in reset() }
                .onChange(of: phone) { _ in reset() }
        }.interactiveDismissDisabled(busy)
    }

    private func reset() { match = nil; name = ""; error = nil }
    private func proceed() async {
        guard !busy, let s = session, let api = s.client else { return }
        busy = true
        defer { busy = false }
        error = nil
        let normalized = phone.filter { !$0.isWhitespace && !"-()".contains($0) }
        do {
            guard let match else {
                let result = try await api.lookupContact(phone: normalized)
                self.match = result
                name = result.title
                return
            }
            let added = try await api.addContact(phone: normalized, contactId: match.contactId, name: name.isEmpty ? nil : name)
            await s.refresh()
            guard let chat = s.chats.first(where: { $0.key == added.key }) else {
                error = "Контакт добавлен. Обновите список чатов."; self.match = nil; return
            }
            open(InboxItem(profile: s.profile, chat: chat, client: api))
        } catch {
            switch (error as? PingVelaError)?.code {
            case "INVALID_PHONE": self.error = "Проверьте номер и код страны."
            case "CONTACT_LIMIT": self.error = "Сервис ограничил поиск. Повторите позже."
            case "CONTACT_OFFLINE": self.error = "Подождите восстановления связи."
            default: self.error = "Не удалось подтвердить контакт. Проверьте номер и доступность профиля."
            }
        }
    }
}
