import PingVela
import SwiftUI

struct ChatBrowser: View {
  @EnvironmentObject private var hub: Hub
  @ObservedObject var s: Session
  let api: PingVela
  @Binding var width: ChatWidth
  let icons: Bool
  let editName: (Chat) -> Void
  @AppStorage("compactChats") private var compact = false
  @AppStorage("theme") private var theme = 0
  @State private var filter = ""
  @State private var unread = false
  @State private var hidden = false
  @State private var loadingMore = false
  @State private var newContact: Session?
  @FocusState private var searchFocused: Bool

  private var query: Binding<String> {
    Binding(get: { hub.unified ? hub.unifiedFilter : filter },
            set: { if hub.unified { hub.unifiedFilter = $0 } else { filter = $0 } })
  }
  private var onlyUnread: Binding<Bool> {
    Binding(get: { hub.unified ? hub.unifiedUnread : unread },
            set: { if hub.unified { hub.unifiedUnread = $0 } else { unread = $0 } })
  }
  private var sessions: [Session] {
    hub.unified ? hub.saved.compactMap { hub.session(for: $0.id) } : [s]
  }
  private var rows: [UnifiedChat] {
    let source = sessions.flatMap { session in
      session.chats.map { UnifiedChat(profile: session.profile, chat: $0) }
    }
    let folder = hub.openFolder
    let term = query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return hub.chatPreferences.rows(source, showingHidden: hidden).filter { row in
      guard folder?.contains(row.id) != false, !onlyUnread.wrappedValue || (row.chat.unread ?? 0) > 0 else { return false }
      if term.isEmpty { return true }
      let phone = hub.session(for: row.profile.id)?.accountPhone.map { String($0.suffix(4)) } ?? ""
      return [row.chat.visibleTitle, row.chat.preview ?? "", row.profile.sourceLabel, row.profile.tint.name, phone]
        .contains { $0.localizedCaseInsensitiveContains(term) }
    }
  }

  private func showSearch() {
    if icons { width = .min }
    Task { @MainActor in
      await Task.yield()
      searchFocused = true
    }
  }

  @ViewBuilder private var newButton: some View {
    if hub.unified {
      let available = sessions.filter { $0.profile.service != .tg }
      Menu {
        ForEach(available, id: \.profile.id) { session in
          Button(session.profile.attribution(phone: session.accountPhone, multiple: true)) {
            newContact = session
          }.disabled(session.offline || !session.ready)
        }
      } label: { composeIcon }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        .disabled(available.isEmpty).help("Новый чат · выбрать аккаунт").accessibilityLabel("Новый чат")
    } else if s.profile.service != .tg {
      Button { newContact = s } label: { composeIcon }
        .disabled(s.offline).help("Новый чат по номеру телефона").accessibilityLabel("Новый чат")
    }
  }
  private var composeIcon: some View {
    Image(systemName: "square.and.pencil").font(.system(size: 16)).frame(width: 24, height: 24)
  }

  @ViewBuilder private var header: some View {
    if icons {
      VStack(spacing: 10) {
        Button(action: showSearch) { Image(systemName: "magnifyingglass").frame(width: 25, height: 25) }
          .help("Поиск чатов").accessibilityLabel("Поиск чатов")
        newButton
      }.font(.title3).padding(.top, 29).padding(.bottom, 14)
    } else {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 7) {
            Text(hub.unified ? "Все чаты" : (hub.openFolder?.name ?? s.profile.displayTitle))
              .font(.title2.bold()).lineLimit(1)
            if !hub.unified { ConnectionDot(state: s.connectionState) }
          }
          if hub.unified {
            Text("\(sessions.filter { $0.connectionState == .connected }.count) из \(hub.saved.count) на связи")
              .font(.caption).foregroundStyle(.secondary)
          } else {
            AccountNumber(number: s.accountPhone, fallback: s.connectionState == .checking ? "Проверяем номер…" : "Номер недоступен")
          }
        }
        Spacer(minLength: 0)
        newButton
        Button {
          for session in sessions { Task { await session.refresh() } }
        } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
          .help("Обновить").keyboardShortcut("r")
      }.font(.title3).padding(.horizontal, 16).padding(.top, 30)
      SearchBox(text: query, title: "Поиск чатов").focused($searchFocused)
        .padding(.horizontal, 14).padding(.vertical, 12)
      HStack(spacing: 5) {
        tab("Все", selected: !hidden && !onlyUnread.wrappedValue) { hidden = false; onlyUnread.wrappedValue = false }
        tab("Непрочитанные", selected: onlyUnread.wrappedValue) { hidden = false; onlyUnread.wrappedValue = true }
        tab("Архив", selected: hidden) { hidden = true; onlyUnread.wrappedValue = false }
        Spacer(minLength: 0)
      }.padding(.horizontal, 12).padding(.bottom, 7)
    }
  }

  private func tab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular))
        .foregroundStyle(selected ? Color.primary : .secondary)
        .padding(.vertical, 5).padding(.horizontal, 9)
        .background(selected ? Color.sea.opacity(0.23) : .clear, in: Capsule())
    }.accessibilityAddTraits(selected ? .isSelected : [])
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(sessions.filter { $0.offline || $0.error != nil }, id: \.profile.id) { session in
            offlineNotice(session)
          }
          let items = rows
          ForEach(items) { row in
            rowView(row)
          }
          let more = sessions.filter(\.more)
          if !more.isEmpty {
            Button {
              loadingMore = true
              Task {
                await withTaskGroup(of: Void.self) { group in
                  for session in more {
                    group.addTask { @MainActor in session.limit += 100; await session.reload() }
                  }
                }
                loadingMore = false
              }
            } label: {
              if icons { Image(systemName: "ellipsis") }
              else { Text(loadingMore ? "Загружаем чаты…" : "Показать ещё") }
            }.disabled(loadingMore).help("Загрузить ещё чаты").padding(12)
          }
          if items.isEmpty {
            if icons {
              Image(systemName: "tray").help("Чаты не найдены").padding()
            } else {
              Text(hidden ? "Здесь появятся скрытые чаты" :
                (hub.openFolder != nil && query.wrappedValue.isEmpty && !onlyUnread.wrappedValue ? "В этой папке пока нет чатов" : "Чаты не найдены"))
                .font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary).padding()
              if let folder = hub.openFolder {
                Button("Изменить папку…") { hub.editingFolder = folder }.buttonStyle(.link)
              }
            }
          }
        }.padding(.horizontal, 7).padding(.vertical, 4)
      }.scrollIndicators(icons ? .hidden : .automatic)
    }.buttonStyle(.plain)
      .background(theme == 3 ? Color.black : Harbor.sidebar)
      .sheet(item: $newContact) { session in
        NewContact(s: session) {
          if hub.unified, let key = session.selected { hub.openUnified(.init(profile: session.profile.id, key: key)) }
          hub.folderID = nil
          query.wrappedValue = ""
          onlyUnread.wrappedValue = false
          hidden = false
        }
      }
      .onChange(of: hub.unified) { hidden = false }
      .onChange(of: s.profile.id) { if !hub.unified { hidden = false; filter = ""; unread = false } }
      .onChange(of: hub.folderID) { hidden = false; filter = ""; unread = false }
      .onChange(of: hub.notificationSequence) {
        hidden = hub.unifiedSelection.map(hub.chatPreferences.isHidden) ?? false
      }
  }

  @ViewBuilder private func offlineNotice(_ session: Session) -> some View {
    let message = session.needsLink ? session.status : (session.error ?? session.status)
    Button {
      if session.needsLink { hub.add(.wa) }
      else if hub.unified { hub.select(session.profile) }
      else { Task { await session.refresh() } }
    } label: {
      HStack {
        Image(systemName: "wifi.slash")
        if !icons {
          VStack(alignment: .leading, spacing: 3) {
            Text(hub.unified ? session.profile.sourceLabel : "Локальная история").font(.caption.bold())
            Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
            if session.needsLink { Text("Подключить WhatsApp в новом профиле…").font(.callout) }
          }
          Spacer(minLength: 0)
        }
      }.padding(9).background(.orange.opacity(0.10), in: .rect(cornerRadius: 9))
    }.help(session.profile.displayTitle + " · " + message)
  }

  private func rowView(_ row: UnifiedChat) -> some View {
    let chat = row.chat
    let selected = hub.unified ? hub.unifiedSelection == row.id : s.selected == chat.key
    let session = hub.session(for: row.profile.id)
    let label = chat.visibleTitle + " · " + row.profile.attribution(phone: session?.accountPhone, multiple: true)
    let count = chat.unread ?? 0
    return Button {
      if hub.unified { hub.openUnified(row.id) } else { s.selected = chat.key }
    } label: {
      HStack(spacing: 10) {
        Group {
          if let client = session?.api ?? (row.profile.id == s.profile.id ? api : nil) {
            Portrait(chat: chat, api: client, profile: row.profile, showMark: hub.unified)
          } else { Mark(profile: row.profile, size: 42) }
        }
        .overlay(alignment: .topTrailing) {
          if icons { CountBadge(count: count).offset(x: 8, y: -4) }
        }
        if !icons {
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
              Text(chat.visibleTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1)
              Spacer(minLength: 0)
              if hub.beacon.state(row, now: .now).reminder {
                Image(systemName: "clock.badge").font(.caption).foregroundStyle(Harbor.warning).help("В Маяке")
              }
              ChatIndicators(alerts: hub.alerts, id: row.id)
              if let ms = chat.lastTime {
                Text(date(ms), format: Calendar.current.isDateInToday(date(ms))
                  ? .dateTime.hour().minute() : .dateTime.day().month())
                  .font(.caption).foregroundStyle(.secondary).fixedSize()
              }
            }
            HStack(spacing: 4) {
              Text(chat.preview ?? "").lineLimit(1).foregroundStyle(.secondary)
              Spacer(minLength: 0)
              CountBadge(count: count)
            }.frame(height: 18)
          }
        }
      }
      .padding(.horizontal, icons ? 0 : 10).frame(maxWidth: .infinity)
      .padding(.vertical, compact ? 6 : 11)
      .background(selected ? (theme == 3 ? Color.sea.opacity(0.32) : Harbor.selected) : .clear, in: .rect(cornerRadius: 13))
      .contentShape(Rectangle())
    }
    .help(label).accessibilityLabel(label)
    .accessibilityValue(count > 0 ? "Непрочитанных \(count)" : "Прочитано")
    .accessibilityAddTraits(selected ? .isSelected : [])
    .contextMenu {
      if hub.unified {
        Button("Перейти к аккаунту") { hub.select(row.profile) }
      } else if row.profile.service != .tg {
        Button("Изменить имя на этом Mac…") { editName(chat) }
      }
      if !hidden { BeaconMenu(row: row, expanded: true) }
      ChatActions(alerts: hub.alerts, id: row.id)
    }
  }
}
