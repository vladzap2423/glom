import SwiftUI
import PingVela

struct BeaconShortcut: View {
  @EnvironmentObject private var hub: Hub
  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { tick in
      let count = hub.beaconRows.lazy.filter { hub.beacon.state($0, now: tick.date).active }.count
      Button { hub.showingBeacon = true } label: {
        Image(systemName: "light.beacon.max.fill").font(.system(size: 19))
          .foregroundStyle(Harbor.gold).frame(width: 42, height: 42)
          .background(Harbor.gold.opacity(0.10), in: .rect(cornerRadius: 13))
          .overlay(alignment: .topTrailing) {
            if count > 0 {
              Text(CountBadge.label(count)).font(.system(size: 10, weight: .bold)).monospacedDigit()
                .foregroundStyle(Color(rgb: 0x43260d)).padding(.horizontal, 4)
                .frame(minWidth: 17, minHeight: 17).background(Harbor.gold, in: Capsule()).offset(x: 3, y: -3)
            }
          }
      }.keyboardShortcut("k").help("Маяк · в фокусе \(count)   ⌘K")
        .accessibilityLabel("Маяк, чатов в фокусе \(count)")
    }
  }
}

struct BeaconMenu: View {
  @EnvironmentObject private var hub: Hub
  let row: UnifiedChat
  var expanded = false
  var body: some View {
    let saved = hub.beacon.state(row, now: .now).reminder
    Menu {
      Button("В фокус сейчас") { hub.beacon.remind(row, at: .now) }
      Button("Через 1 час") { hub.beacon.remind(row, at: .now.addingTimeInterval(3600)) }
      Button("Через 3 часа") { hub.beacon.remind(row, at: .now.addingTimeInterval(10800)) }
      if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now),
        let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
        Button("Завтра в 09:00") { hub.beacon.remind(row, at: morning) }
      }
      if saved {
        Divider()
        Button("Снять напоминание") { hub.beacon.clear(row.id) }
      }
    } label: {
      if expanded { Label("Отложить", systemImage: "clock") }
      else {
        Image(systemName: saved ? "clock.badge.fill" : "clock.badge")
          .foregroundStyle(saved ? Harbor.warning : Color.primary)
          .frame(width: 28, height: 28).contentShape(Rectangle())
      }
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .help("Вернуться к чату в Маяке").accessibilityLabel("Вернуться к чату в Маяке")
  }
}

private enum BeaconScope: String, CaseIterable {
  case focus = "В фокусе", later = "Позже", done = "Готово"
  func accepts(_ value: BeaconStore.State) -> Bool {
    switch self {
    case .focus: value.active
    case .done: value == .dismissed
    case .later: if case .later = value { true } else { false }
    }
  }
}

private extension BeaconStore.State {
  var title: String {
    switch self {
    case .due: "Пора вернуться"
    case .question: "Вопрос"
    case .unread: "Непрочитанное"
    case .update: "Новый ответ"
    case .later(let until): until.formatted(.dateTime.day().month().hour().minute())
    case .dismissed: "Готово"
    case .idle: ""
    }
  }
  var symbol: String {
    switch self {
    case .due, .later: "clock.fill"
    case .question: "questionmark.bubble.fill"
    case .update: "arrowshape.turn.up.left.fill"
    case .dismissed: "checkmark.circle.fill"
    default: "envelope.fill"
    }
  }
  var ink: Color { reminder || self == .question ? Harbor.warning : Harbor.accent }
}

struct BeaconPanel: View {
  @EnvironmentObject private var hub: Hub
  @State private var scope = BeaconScope.focus
  @State private var selected: UnifiedChatID?
  @State private var search = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { tick in
      let items = hub.beacon.queue(hub.beaconRows, now: tick.date)
      let visible = items.filter { item in
        scope.accepts(item.state) && (search.isEmpty || [item.row.chat.visibleTitle,
          item.row.profile.sourceLabel, item.row.chat.preview ?? ""].contains { $0.localizedCaseInsensitiveContains(search) })
      }
      let active = visible.first { $0.id == selected } ?? visible.first
      VStack(spacing: 0) {
        header
        HStack(spacing: 0) {
          VStack(spacing: 10) {
            HStack(spacing: 4) {
              ForEach(BeaconScope.allCases, id: \.self) { tab in
                let current = tab == scope
                Button {
                  selected = nil
                  scope = tab
                } label: {
                  HStack(spacing: 5) {
                    Text(tab.rawValue)
                    Text("\(items.filter { tab.accepts($0.state) }.count)").monospacedDigit()
                  }.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).frame(height: 27)
                    .foregroundStyle(current ? Harbor.accent : .secondary)
                    .background(Harbor.accent.opacity(current ? 0.13 : 0), in: Capsule())
                }.accessibilityAddTraits(current ? .isSelected : [])
              }
              Spacer(minLength: 0)
            }.padding(.horizontal, 12).padding(.top, 14)
            SearchBox(text: $search, title: "Имя, аккаунт или фраза").padding(.horizontal, 14)
            ScrollViewReader { reader in
              ScrollView {
                LazyVStack(spacing: 3) {
                  ForEach(visible) { item in
                    rowButton(item, chosen: item.id == active?.id).id(item.id)
                  }
                }.padding(.horizontal, 8)
              }
              .onChange(of: selected) { _, value in
                if let value { reader.scrollTo(value) }
              }
              .background {
                Group {
                  Button("Следующий чат") { move(1, through: visible) }.keyboardShortcut(.downArrow, modifiers: .command)
                  Button("Предыдущий чат") { move(-1, through: visible) }.keyboardShortcut(.upArrow, modifiers: .command)
                }.frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
              }
            }
            Text("⌘↑  ⌘↓   Выбрать     ⌘↩   Открыть")
              .font(.caption).foregroundStyle(.secondary).padding(.bottom, 13)
          }.frame(width: 324).background(Harbor.sidebar)
          Divider()
          if let active {
            BeaconDetail(item: active).id(active.id)
          } else {
            ContentUnavailableView(search.isEmpty ? (scope == .focus ? "Всё разобрано" : "Здесь пока пусто") : "Ничего не найдено",
              systemImage: search.isEmpty ? "sailboat.fill" : "magnifyingglass",
              description: Text(search.isEmpty ? "Нажмите на часы в переписке, чтобы вернуться к ней позже." : "Попробуйте другую фразу."))
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }.background { Soundings() }
      }.buttonStyle(.plain)
        .onChange(of: active?.id, initial: true) { _, value in selected = value }
    }.frame(width: 840, height: 540)
  }

  private func move(_ step: Int, through rows: [BeaconStore.Item]) {
    guard !rows.isEmpty else { return }
    let position = rows.firstIndex { $0.id == selected } ?? 0
    selected = rows[max(0, min(rows.count - 1, position + step))].id
  }

  private var header: some View {
    HStack(spacing: 13) {
      Image(systemName: "light.beacon.max.fill").font(.system(size: 22)).foregroundStyle(Harbor.gold)
      VStack(alignment: .leading, spacing: 4) {
        Text("Маяк").font(.system(size: 24, weight: .bold, design: .rounded))
        Text("Просмотр на этом Mac без отметки о прочтении").font(.callout).foregroundStyle(.white.opacity(0.78))
      }
      Spacer()
      Button { dismiss() } label: {
        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26)
          .background(.black.opacity(0.24), in: Circle())
      }.keyboardShortcut(.cancelAction).accessibilityLabel("Закрыть")
    }.foregroundStyle(.white).padding(.horizontal, 21).frame(height: 86)
      .background(alignment: .trailing) { BeaconCoast().frame(width: 272).padding(.trailing, 33) }
      .background(LinearGradient(colors: [Color(rgb: 0x0d2931), Color(rgb: 0x14515a)], startPoint: .leading, endPoint: .trailing))
  }

  private func rowButton(_ item: BeaconStore.Item, chosen: Bool) -> some View {
    Button { selected = item.id } label: {
      HStack(spacing: 11) {
        Mark(profile: item.row.profile, size: 31)
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(item.row.chat.visibleTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            Text(item.state.title).font(.caption.weight(.medium)).foregroundStyle(item.state.ink).fixedSize()
          }
          Text(item.row.chat.preview ?? "Нет текста").foregroundStyle(.secondary).lineLimit(1)
        }
      }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(chosen ? Harbor.selected : Color.clear, in: .rect(cornerRadius: 13)).contentShape(Rectangle())
    }.accessibilityAddTraits(chosen ? .isSelected : [])
  }
}

private struct BeaconDetail: View {
  @EnvironmentObject private var hub: Hub
  let item: BeaconStore.Item
  @State private var messages = [Message]()
  @State private var failed = false
  private var row: UnifiedChat { item.row }
  private var session: Session? { hub.session(for: row.profile.id) }
  private var cutoff: Int64? { hub.chatPreferences.cutoff(row.id) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Mark(profile: row.profile, size: 36)
        VStack(alignment: .leading, spacing: 3) {
          Text(row.chat.visibleTitle).font(.title3.bold()).lineLimit(1)
          Text(row.profile.attribution(phone: session?.accountPhone, multiple: true))
            .foregroundStyle(.secondary).font(.callout).lineLimit(1)
        }
        Spacer()
        Label(item.state.title, systemImage: item.state.symbol).font(.callout.weight(.medium))
          .foregroundStyle(item.state.ink)
      }.padding(20)
      ScrollView {
        VStack(spacing: 8) {
          ForEach(messages, id: \.id) { message in
            snippet(message.body.isEmpty ? "Вложение" : message.body, author: message.author, stamp: message.time)
          }
          if messages.isEmpty || (row.chat.lastId != nil && messages.last?.id != row.chat.lastId) {
            snippet(row.chat.preview ?? "Нет текста для просмотра", author: "", stamp: row.chat.lastTime)
          }
          if failed {
            Text("Доступна только строка из списка чатов").font(.caption).foregroundStyle(.secondary)
          }
        }.padding(.horizontal, 20).padding(.bottom, 12)
      }.defaultScrollAnchor(.bottom)
      if case let .later(until) = item.state {
        Text("Вернётся в фокус \(until.formatted(.dateTime.day().month().hour().minute())) или при новом сообщении")
          .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 10)
      }
      Divider()
      HStack(spacing: 14) {
        if item.state == .dismissed {
          Button("Вернуть в фокус") { hub.beacon.remind(row, at: .now) }
        } else {
          Button { hub.beacon.dismiss(row) } label: { Label("Готово", systemImage: "checkmark") }
            .help("Убрать из фокуса до следующего сообщения")
          BeaconMenu(row: row, expanded: true)
        }
        Spacer()
        Button {
          hub.showingBeacon = false
          hub.unifiedFilter = ""
          hub.unifiedUnread = false
          hub.openUnified(row.id)
        } label: {
          Label("Открыть чат", systemImage: "arrow.up.right").font(.body.weight(.semibold))
            .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 34)
            .background(Color.sea, in: Capsule())
        }.keyboardShortcut(.return, modifiers: .command).disabled(session?.api == nil)
      }.font(.body.weight(.medium)).padding(.horizontal, 20).padding(.vertical, 14)
        .background(Harbor.sidebar)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .task(id: row.chat) {
        failed = false
        messages = []
        guard let api = session?.api else { failed = true; return }
        do {
          let result = try await BeaconPreview.load(api, key: row.chat.key, after: cutoff)
          if !Task.isCancelled { messages = result }
        } catch { if !Task.isCancelled { failed = true } }
      }
  }

  private func snippet(_ body: String, author: String, stamp: Int64?) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        if !author.isEmpty { Text(author).lineLimit(1).font(.callout.bold()).foregroundStyle(Harbor.accent) }
        Spacer()
        if let stamp { Text(date(stamp), format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary) }
      }
      Text(String(body.prefix(1600))).font(.system(size: 15)).textSelection(.enabled).lineSpacing(2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }.padding(14).background(Harbor.surface, in: .rect(cornerRadius: 15))
  }
}
