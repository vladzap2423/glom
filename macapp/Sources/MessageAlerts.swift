import AppKit
import Combine
import PingVela
import UserNotifications

@MainActor final class MessageAlerts: ObservableObject {
  @Published private(set) var authorization = UNAuthorizationStatus.notDetermined
  @Published private(set) var enabled: Bool
  @Published private var permissionRequestFailed = false
  @Published private var deliveryProblem: String?
  @Published private(set) var testAccepted = false
  var problem: String? {
    if permissionRequestFailed && authorization == .notDetermined {
      return "Не удалось запросить разрешение macOS. Проверьте настройки системы."
    }
    return deliveryProblem
  }
  @Published var sound: Bool { didSet { defaults.set(sound, forKey: "alerts.sound") } }
  @Published var previews: Bool {
    didSet {
      defaults.set(previews, forKey: "alerts.previews")
      if !previews { clearNotifications() }
    }
  }
  @Published var badge: Bool {
    didSet {
      defaults.set(badge, forKey: "alerts.badge")
      updateBadge()
    }
  }
  @Published var keepRunning: Bool {
    didSet { defaults.set(keepRunning, forKey: "alerts.background") }
  }
  @Published private var muted: Set<String> {
    didSet {
      defaults.set(Array(muted), forKey: "alerts.muted")
      updateBadge()
    }
  }

  private let defaults: UserDefaults
  private var center: UNUserNotificationCenter?
  private var feed = NotificationFeed()
  private var tasks = [UnifiedChatID: Task<Void, Never>]()
  private var badgeTask: Task<Void, Never>?
  private var lastBadge: Int?
  private var systemBadge = false
  private var requesting = false
  private var reconciledProfiles = Set<UUID>()
  var visibleChat: UnifiedChatID?
  var runningInBackground: Bool { keepRunning && permitted }
  private var permitted: Bool {
    enabled && (authorization == .authorized || authorization == .provisional)
  }
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    enabled = defaults.object(forKey: "alerts.enabled") as? Bool ?? true
    sound = defaults.object(forKey: "alerts.sound") as? Bool ?? true
    previews = defaults.object(forKey: "alerts.previews") as? Bool ?? false
    badge = defaults.object(forKey: "alerts.badge") as? Bool ?? true
    keepRunning = defaults.object(forKey: "alerts.background") as? Bool ?? true
    muted = Set(defaults.stringArray(forKey: "alerts.muted") ?? [])
  }

  // Called only by the bundled app, never by command-line previews or tests.
  func start() {
    guard center == nil else { return }
    center = .current()
    let mute = UNNotificationAction(
      identifier: "pv.mute", title: "Отключить в чате", options: [.authenticationRequired])
    center?.setNotificationCategories([
      UNNotificationCategory(identifier: "pv.message", actions: [mute], intentIdentifiers: [])
    ])
    Task { await refreshAuthorization() }
  }

  func requestIfNeeded() async {
    guard enabled, center != nil, !requesting else { return }
    await refreshAuthorization()
    if enabled && authorization == .notDetermined { await setEnabled(true) }
  }

  func refreshAuthorization() async {
    guard let center else { return }
    let settings = await center.notificationSettings()
    authorization = settings.authorizationStatus
    systemBadge = settings.badgeSetting == .enabled
    updateBadge()
  }

  func setEnabled(_ value: Bool) async {
    guard let center, !requesting else { return }
    deliveryProblem = nil
    permissionRequestFailed = false
    testAccepted = false
    enabled = value
    defaults.set(value, forKey: "alerts.enabled")
    if !value {
      clearNotifications()
      updateBadge()
      return
    }
    requesting = true
    defer { requesting = false }
    if authorization == .notDetermined {
      do { _ = try await center.requestAuthorization(options: [.alert, .sound, .badge]) } catch {
        // The authorization callback can time out while the user is still choosing.
        // Always defer to the current system settings once they have decided.
        permissionRequestFailed = true
      }
    }
    await refreshAuthorization()
  }

  func openSystemSettings() {
    if let url = URL(
      string:
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=io.pingvela.mac")
    {
      NSWorkspace.shared.open(url)
    }
  }

  func isMuted(_ id: UnifiedChatID) -> Bool { !muted.isEmpty && muted.contains(id.notificationID) }
  func isMuted(profile: UUID) -> Bool { muted.contains(profile.uuidString) }
  func toggleMute(_ id: UnifiedChatID) {
    if isMuted(id) { muted.remove(id.notificationID) } else { muteNotification(id.notificationID) }
  }
  func muteNotification(_ identifier: String) {
    guard identifier.hasPrefix("pv.msg.") else { return }
    muted.insert(identifier)
    if let id = tasks.keys.first(where: { $0.notificationID == identifier }) {
      tasks.removeValue(forKey: id)?.cancel()
    }
    center?.removePendingNotificationRequests(withIdentifiers: [identifier])
    center?.removeDeliveredNotifications(withIdentifiers: [identifier])
  }
  func toggleMute(profile: UUID) {
    if isMuted(profile: profile) {
      muted.remove(profile.uuidString)
    } else {
      muted.insert(profile.uuidString)
      clearProfile(profile)
    }
  }
  func remove(_ profile: UUID, forget: Bool = false) {
    clearProfile(profile)
    reconciledProfiles.remove(profile)
    feed.remove(profile)
    if forget {
      let prefix = UnifiedChatID.notificationPrefix(profile)
      muted = muted.filter { $0 != profile.uuidString && !$0.hasPrefix(prefix) }
    }
    updateBadge()
  }
  private func clearProfile(_ profile: UUID) {
    for key in Array(tasks.keys) where key.profile == profile { clear(key) }
    guard let center else { return }
    let prefix = UnifiedChatID.notificationPrefix(profile)
    Task {
      let ids = await center.deliveredNotifications().map(\.request.identifier).filter {
        $0.hasPrefix(prefix)
      }
      if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }
  }
  func clearRemovedChat(_ id: UnifiedChatID) {
    feed.remove(id)
    clear(id)
    updateBadge()
  }
  private func clear(_ id: UnifiedChatID) {
    tasks.removeValue(forKey: id)?.cancel()
    center?.removePendingNotificationRequests(withIdentifiers: [id.notificationID])
    center?.removeDeliveredNotifications(withIdentifiers: [id.notificationID])
  }
  private func clearNotifications() {
    for task in tasks.values { task.cancel() }
    tasks.removeAll()
    center?.removeAllPendingNotificationRequests()
    center?.removeAllDeliveredNotifications()
  }

  private func updateBadge() {
    guard let center, authorization != .notDetermined else { return }
    let value = permitted && badge && systemBadge ? unreadCount : 0
    guard lastBadge != value else { return }
    lastBadge = value
    let previous = badgeTask
    badgeTask = Task { [weak self] in
      await previous?.value
      guard self?.lastBadge == value else { return }
      do { try await center.setBadgeCount(value) } catch { self?.lastBadge = nil }
    }
  }
  var unreadCount: Int {
    feed.unread.reduce(0) { count, item in
      guard !isMuted(profile: item.key.profile), !isMuted(item.key) else { return count }
      return min(999_999, count + min(999_999, item.value))
    }
  }

  private func shouldPresent(_ id: UnifiedChatID) -> Bool {
    permitted && !isMuted(profile: id.profile) && !isMuted(id)
      && !(NSApp.isActive && visibleChat == id)
  }

  func presentationOptions(for identifier: String) -> UNNotificationPresentationOptions {
    guard permitted else { return [] }
    if identifier != "pv.test" {
      guard let id = feed.unread.keys.first(where: { $0.notificationID == identifier }),
        shouldPresent(id)
      else { return [] }
    }
    return sound ? [.banner, .list, .sound] : [.banner, .list]
  }

  func update(profile: Profile, chats: [Chat], complete: Bool, live: Bool, api: PingVela) {
    let changes = feed.update(profile: profile.id, chats: chats, complete: complete, live: live)
    for key in changes.cleared { clear(key) }
    updateBadge()
    guard permitted, let center else { return }
    // Drop banners left over from an earlier launch if the messages were already read elsewhere.
    if complete && live && reconciledProfiles.insert(profile.id).inserted {
      let prefix = UnifiedChatID.notificationPrefix(profile.id)
      Task {
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let unread = Set(feed.unread.keys.filter { $0.profile == profile.id }.map(\.notificationID))
        let stale = delivered.filter { $0.hasPrefix(prefix) && !unread.contains($0) }
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
      }
    }
    for chat in changes.candidates {
      let id = UnifiedChatID(profile: profile.id, key: chat.key)
      tasks.removeValue(forKey: id)?.cancel()
      guard let head = chat.lastId, shouldPresent(id) else { continue }
      tasks[id] = Task { [weak self] in
        defer { if !Task.isCancelled { self?.tasks[id] = nil } }
        do {
          // A short burst produces one banner and sound. Never send read receipts.
          try await Task.sleep(for: .milliseconds(350))
          guard let self, self.shouldPresent(id), self.feed.current(id, head: head) else { return }
          let rows = try await api.messages(
            key: chat.key, take: 5, localOnly: profile.service == .tg ? nil : true)
          guard !Task.isCancelled, self.shouldPresent(id), self.feed.current(id, head: head),
            let message = NotificationFeed.incoming(rows, for: chat)
          else { return }
          let content = UNMutableNotificationContent()
          content.categoryIdentifier = "pv.message"
          let title = NotificationFeed.clean(chat.visibleTitle, limit: 64)
          content.title = self.previews ? title : "PingVela"
          content.subtitle =
            self.previews
            ? NotificationFeed.clean(profile.tooltip(phone: nil), limit: 70)
            : profile.service.rawValue + " · " + profile.tint.name
          content.body = NotificationFeed.body(message, title: title, preview: self.previews)
          content.threadIdentifier = id.notificationID
          if self.sound { content.sound = .default }
          try await center.add(
            UNNotificationRequest(identifier: id.notificationID, content: content, trigger: nil))
          if self.feed.unread[id] == nil || !self.shouldPresent(id)
            || (Task.isCancelled && !self.previews)
          {
            center.removeDeliveredNotifications(withIdentifiers: [id.notificationID])
          }
        } catch {
          if !Task.isCancelled {
            self?.deliveryProblem =
              "Не удалось показать последнее уведомление. Проверьте соединение и разрешения macOS."
          }
        }
      }
    }
  }

  func testNotification() async {
    guard permitted, let center else { return }
    deliveryProblem = nil
    testAccepted = false
    let content = UNMutableNotificationContent()
    content.title = "PingVela"
    content.body = "Уведомления включены. Так будут выглядеть оповещения о новых сообщениях."
    if sound { content.sound = .default }
    do {
      try await center.add(
        UNNotificationRequest(identifier: "pv.test", content: content, trigger: nil))
      testAccepted = true
    } catch { deliveryProblem = "Не удалось показать пробное уведомление." }
  }
}
