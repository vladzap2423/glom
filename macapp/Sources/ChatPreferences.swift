import SwiftUI
import PingVela

/// Only per-profile salted identifiers go to preferences. Chat names and keys stay in the store.
struct ChatPreferences {
  private let defaults: UserDefaults
  private var pinned: Set<String>
  private var hidden: Set<String>

  private var removedThrough: [String: Int64]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    pinned = Set(defaults.stringArray(forKey: "chats.pinned") ?? [])
    hidden = Set(defaults.stringArray(forKey: "chats.hidden") ?? [])
    removedThrough = defaults.dictionary(forKey: "chats.removedThrough") as? [String: Int64] ?? [:]
  }

  func isPinned(_ id: UnifiedChatID) -> Bool { pinned.contains(id.notificationID) }
  func isHidden(_ id: UnifiedChatID) -> Bool { !hidden.isEmpty && hidden.contains(id.notificationID) }
  func hasHidden(profile: UUID?) -> Bool {
    guard let profile else { return !hidden.isEmpty }
    return hidden.contains { $0.hasPrefix(UnifiedChatID.notificationPrefix(profile)) }
  }

  mutating func togglePin(_ id: UnifiedChatID) {
    if !pinned.insert(id.notificationID).inserted { pinned.remove(id.notificationID) }
    defaults.set(Array(pinned), forKey: "chats.pinned")
  }
  mutating func setHidden(_ id: UnifiedChatID, _ value: Bool) {
    if value { hidden.insert(id.notificationID) } else { hidden.remove(id.notificationID) }
    defaults.set(Array(hidden), forKey: "chats.hidden")
  }
  func cutoff(_ id: UnifiedChatID) -> Int64? {
    guard !removedThrough.isEmpty else { return nil }
    return removedThrough[id.notificationID]
  }

  /// A per-account view boundary. The original conversation and login keys stay in the SDK.
  mutating func removeLocally(_ id: UnifiedChatID, head: Int64?, now: Date = Date()) {
    let stamp = Int64(now.timeIntervalSince1970 * 1000)
    removedThrough[id.notificationID] = max(stamp, head ?? 0, cutoff(id) ?? 0)
    defaults.set(removedThrough, forKey: "chats.removedThrough")
    setHidden(id, false)
    if isPinned(id) { togglePin(id) }
  }

  mutating func forget(_ profile: UUID) {
    let prefix = UnifiedChatID.notificationPrefix(profile)
    removedThrough = removedThrough.filter { !$0.key.hasPrefix(prefix) }
    defaults.set(removedThrough, forKey: "chats.removedThrough")
    pinned = pinned.filter { !$0.hasPrefix(prefix) }
    hidden = hidden.filter { !$0.hasPrefix(prefix) }
    defaults.set(Array(pinned), forKey: "chats.pinned")
    defaults.set(Array(hidden), forKey: "chats.hidden")
  }

  func rows(_ chats: [UnifiedChat], showingHidden: Bool) -> [UnifiedChat] {
    var groups = Array(repeating: [UnifiedChat](), count: 4)
    for row in chats {
      let route = hidden.isEmpty && pinned.isEmpty ? "" : row.id.notificationID
      guard hidden.contains(route) == showingHidden else { continue }
      let group = ((row.chat.unread ?? 0) > 0 ? 0 : 2) + (pinned.contains(route) ? 0 : 1)
      groups[group].append(row)
    }
    return groups.flatMap { $0.sorted { ($0.chat.lastTime ?? 0) > ($1.chat.lastTime ?? 0) } }
  }
}

struct ChatActions: View {
  @EnvironmentObject private var hub: Hub
  @ObservedObject var alerts: MessageAlerts
  let id: UnifiedChatID

  var body: some View {
    let pinned = hub.chatPreferences.isPinned(id)
    let muted = alerts.isMuted(id)
    let hidden = hub.chatPreferences.isHidden(id)
    FolderActions(id: id)
    Button {
      hub.chatPreferences.togglePin(id)
    } label: {
      Label(pinned ? "Открепить" : "Закрепить", systemImage: pinned ? "pin.slash" : "pin")
    }
    Button {
      alerts.toggleMute(id)
    } label: {
      if alerts.isMuted(profile: id.profile) {
        Label("Уведомления отключены для аккаунта", systemImage: "bell.slash")
      } else {
        Label(muted ? "Включить уведомления" : "Отключить уведомления",
          systemImage: muted ? "bell" : "bell.slash")
      }
    }.disabled(alerts.isMuted(profile: id.profile))
    Button {
      hub.setHidden(id, !hidden)
    } label: {
      Label(hidden ? "Вернуть в список чатов" : "Скрыть на этом Mac",
        systemImage: hidden ? "eye" : "eye.slash")
    }
    Divider()
    Button(role: .destructive) {
      hub.pendingChatRemoval = id
    } label: {
      Label("Удалить чат с этого Mac…", systemImage: "trash")
    }
  }
}

struct ChatIndicators: View {
  @EnvironmentObject private var hub: Hub
  @ObservedObject var alerts: MessageAlerts
  let id: UnifiedChatID
  var body: some View {
    if hub.chatPreferences.isPinned(id) {
      Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary)
        .accessibilityLabel("Закреплено")
    }
    if alerts.isMuted(id) || alerts.isMuted(profile: id.profile) {
      Image(systemName: "bell.slash.fill").font(.caption).foregroundStyle(.secondary)
        .accessibilityLabel("Уведомления отключены")
    }
  }
}

enum LocalHistory {
  static func visible(_ message: Message, after cutoff: Int64?) -> Bool {
    guard let cutoff else { return true }
    return message.time > cutoff
  }

  static func visible(_ chat: Chat, after cutoff: Int64?) -> Bool {
    guard let cutoff else { return true }
    return (chat.lastTime ?? 0) > cutoff
  }
}
