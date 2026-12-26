import CryptoKit
import PingVela
import SwiftUI

private enum BeaconScope: String, CaseIterable {
    case focus = "В фокусе", later = "Позже", done = "Готово"

    var empty: String {
        switch self {
        case .focus: return "Здесь появятся непрочитанные чаты и напоминания."
        case .later: return "Отложите чат на час или до завтра. Новое сообщение вернёт его в фокус раньше."
        case .done: return "Нажмите «Готово», чтобы убрать чат из фокуса до следующего сообщения."
        }
    }
}

private enum BeaconState: Equatable {
    case due, update, question, unread, later(Date), done

    var scope: BeaconScope {
        switch self {
        case .later: return .later
        case .done: return .done
        default: return .focus
        }
    }

    var reminder: Bool {
        switch self {
        case .due, .update, .later: return true
        default: return false
        }
    }

    var priority: Int {
        switch self {
        case .due: return 0
        case .update: return 1
        case .question: return 2
        default: return 3
        }
    }

    var label: Label<Text, Image> {
        switch self {
        case .due: return Label("Пора вернуться", systemImage: "clock.fill")
        case .update: return Label("Новый ответ", systemImage: "arrowshape.turn.up.left.fill")
        case .question: return Label("Вопрос", systemImage: "questionmark.bubble.fill")
        case .unread: return Label("Непрочитанное", systemImage: "envelope.fill")
        case .later(let until):
            return Label(until.formatted(.dateTime.day().month().hour().minute()), systemImage: "clock")
        case .done: return Label("Готово", systemImage: "checkmark.circle.fill")
        }
    }
}

private struct BeaconItem: Identifiable {
    let row: InboxItem
    let state: BeaconState
    var id: String { row.id }
}

@MainActor
final class BeaconStore: ObservableObject {
    private struct Mark: Codable {
        let head: String
        let until: Date?  // nil marks this version of the chat as done
    }

    private static let key = "beacon.followups.v1"
    @Published private var marks: [String: Mark]

    init() {
        marks = UserDefaults.standard.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([String: Mark].self, from: $0)
        } ?? [:]
    }

    private func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    private func key(_ row: InboxItem) -> String {
        digest(row.profile.id.uuidString) + ":" + digest(row.profile.id.uuidString + ":" + row.chat.key)
    }

    private func head(_ row: InboxItem, key: String) -> String {
        let version = row.chat.lastId.flatMap { $0.isEmpty ? nil : "id:" + $0 } ?? "time:\(row.chat.lastTime ?? 0)"
        return digest(key + ":" + version)
    }

    private func save() {
        if marks.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(marks) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func forget(_ id: UUID) {
        let prefix = digest(id.uuidString) + ":"
        marks = marks.filter { !$0.key.hasPrefix(prefix) }
        save()
    }

    func remind(_ row: InboxItem, at date: Date) {
        let id = key(row)
        marks[id] = Mark(head: head(row, key: id), until: date)
        save()
    }

    fileprivate func dismiss(_ row: InboxItem) {
        let id = key(row)
        marks[id] = Mark(head: head(row, key: id), until: nil)
        save()
    }

    func clear(_ row: InboxItem) {
        if marks.removeValue(forKey: key(row)) != nil { save() }
    }

    func hasReminder(_ row: InboxItem) -> Bool {
        !marks.isEmpty && marks[key(row)]?.until != nil
    }

    private func state(_ row: InboxItem, now: Date) -> BeaconState? {
        if !marks.isEmpty {
            let id = key(row)
            if let mark = marks[id] {
                if mark.head == head(row, key: id) {
                    guard let until = mark.until else { return .done }
                    return until <= now ? .due : .later(until)
                }
                if mark.until != nil { return .update }
            }
        }
        guard (row.chat.unread ?? 0) > 0 else { return nil }
        return row.chat.preview?.contains(where: { $0 == "?" || $0 == "？" }) == true ? .question : .unread
    }

    func count(_ rows: [InboxItem], now: Date) -> Int {
        rows.reduce(0) { $0 + (state($1, now: now)?.scope == .focus ? 1 : 0) }
    }

    fileprivate func queue(_ rows: [InboxItem], now: Date) -> [BeaconItem] {
        rows.compactMap { row in
            state(row, now: now).map { BeaconItem(row: row, state: $0) }
        }.sorted { a, b in
            if case .later(let x) = a.state, case .later(let y) = b.state, x != y { return x < y }
            if a.state.priority != b.state.priority { return a.state.priority < b.state.priority }
            return (a.row.chat.lastTime ?? 0) > (b.row.chat.lastTime ?? 0)
        }
    }
}

struct BeaconView: View {
    let rows: [InboxItem]
    let open: (InboxItem) -> Void
    @EnvironmentObject var beacon: BeaconStore
    @State private var scope = BeaconScope.focus
    @State private var expanded: String?
    @State private var query = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            let items = beacon.queue(rows, now: max(tick.date, .now))
            let visible = items.filter { item in
                item.state.scope == scope && (query.isEmpty ||
                    [item.row.title, item.row.profile.title, item.row.chat.preview ?? ""].contains {
                        $0.localizedCaseInsensitiveContains(query)
                    })
            }
            ScrollView {
                LazyVStack(spacing: 12) {
                    Picker("Раздел", selection: $scope) {
                        ForEach(BeaconScope.allCases, id: \.self) { tab in
                            Text("\(tab.rawValue) \(items.filter { $0.state.scope == tab }.count)").tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: scope) { _ in expanded = nil }

                    Label("Просмотр на устройстве без отметки о прочтении", systemImage: "eye")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if visible.isEmpty {
                        Notice(title: query.isEmpty ? (scope == .focus ? "Всё разобрано" : "Здесь пока пусто") : "Ничего не найдено",
                               icon: query.isEmpty ? "sailboat.fill" : "magnifyingglass",
                               detail: query.isEmpty ? scope.empty : "Попробуйте другую фразу.")
                            .padding(.top, 36)
                    }
                    ForEach(visible) { item in
                        card(item)
                    }
                }
                .padding()
            }
        }
        .background(backdrop)
        .navigationTitle("Маяк")
        .searchable(text: $query, prompt: "Имя, профиль или фраза")
    }

    private func card(_ item: BeaconItem) -> some View {
        let row = item.row
        let showing = expanded == item.id
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                expanded = showing ? nil : item.id
            } label: {
                HStack(spacing: 12) {
                    ChatPortrait(item: row, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: row.title).font(.headline).lineLimit(1)
                        Text(row.profile.title).font(.caption).foregroundStyle(.secondary)
                        item.state.label.font(.caption.weight(.medium)).foregroundStyle(accent)
                    }
                    Spacer(minLength: 0)
                    if let unread = row.chat.unread, unread > 0 {
                        Text("\(unread)").font(.caption.bold()).monospacedDigit()
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .foregroundStyle(accent).background(accent.opacity(0.12), in: Capsule())
                    }
                    Image(systemName: showing ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(showing ? "Свернуть сообщения" : "Показать последние сообщения на устройстве")

            if showing {
                BeaconPreview(row: row).id(item.id)
                Button { open(row) } label: {
                    Label("Открыть чат", systemImage: "arrow.up.right")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }.buttonStyle(.bordered)
            } else if let preview = row.chat.preview, !preview.isEmpty {
                Text(verbatim: preview).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if item.state == .done {
                    Button { beacon.remind(row, at: .now) } label: {
                        Label("Вернуть в фокус", systemImage: "arrow.uturn.backward")
                    }
                } else {
                    Menu {
                        Button("Через час") { beacon.remind(row, at: .now.addingTimeInterval(3600)) }
                        Button("Через 3 часа") { beacon.remind(row, at: .now.addingTimeInterval(10800)) }
                        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now),
                           let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
                            Button("Завтра в 09:00") { beacon.remind(row, at: morning) }
                        }
                        if item.state.reminder {
                            Button("В фокус сейчас") { beacon.remind(row, at: .now) }
                            Button("Снять напоминание") { beacon.clear(row) }
                        }
                    } label: {
                        Label("Отложить", systemImage: "clock")
                    }
                    Spacer()
                    Button { beacon.dismiss(row) } label: {
                        Label("Готово", systemImage: "checkmark")
                    }
                }
            }.font(.subheadline.weight(.medium)).frame(minHeight: 40)
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
        .background(canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct BeaconPreview: View {
    let row: InboxItem
    @State private var messages: [Message]?
    @State private var failed = false
    private struct Request: Equatable {
        let chat: Chat
        let attempt: Int
    }
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let messages {
                if messages.isEmpty {
                    Text("На устройстве пока нет сообщений.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(messages, id: \.id) { message in
                    Divider()
                    HStack {
                        Text(verbatim: message.author).lineLimit(1).fontWeight(.semibold).foregroundStyle(accent)
                        Spacer()
                        Text(Date(timeIntervalSince1970: Double(message.time) / 1000),
                             format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                    }.font(.caption)
                    Text(verbatim: message.body.isEmpty ? "Вложение" : String(message.body.prefix(1600)))
                        .font(.subheadline).textSelection(.enabled)
                }
            } else if failed {
                Text("Не удалось загрузить сообщения с устройства.").font(.footnote)
                Button("Повторить") { retry += 1 }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task(id: Request(chat: row.chat, attempt: retry)) {
            failed = false
            messages = nil
            do {
                let key = row.chat.key
                let local = try await row.client.messages(key: key, take: 6, localOnly: true)
                try Task.checkCancellation()
                messages = Array(local.filter { $0.key == key }.sorted {
                    ($0.time, $0.cursor.row) < ($1.time, $1.cursor.row)
                }.suffix(6))
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
