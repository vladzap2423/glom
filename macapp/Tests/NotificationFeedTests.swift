import PingVela
import XCTest

@testable import PingVelaMac

final class NotificationFeedTests: XCTestCase {
  private let profile = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
  private let otherProfile = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
  private let now = Date(timeIntervalSince1970: 1_700_000_000)

  private func chat(
    _ key: String = "room", id: String? = "m1", secondsAgo: Int = 0,
    unread: Int? = 1, title: String = "Команда"
  ) throws -> Chat {
    let time = Int64(now.timeIntervalSince1970 * 1000) - Int64(secondsAgo) * 1000
    let object: [String: Any] = [
      "key": key, "id": key, "source": "MAX", "account": "fixture", "title": title,
      "hasGap": false, "unread": unread as Any? ?? NSNull(),
      "lastId": id as Any? ?? NSNull(), "lastTime": id == nil ? NSNull() : time as Any,
    ]
    return try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: object))
  }

  private func message(
    _ id: String = "m1", key: String = "room", author: String = "Аня",
    body: String = "Привет", time: Int64? = nil, files: [[String: Any]] = []
  ) throws -> Message {
    let stamp = time ?? Int64(now.timeIntervalSince1970 * 1000)
    let object: [String: Any] = [
      "key": key, "id": id, "time": stamp, "author": author, "body": body,
      "cursor": ["t": stamp, "row": 1], "files": files, "reactions": [],
    ]
    return try JSONDecoder().decode(
      Message.self, from: JSONSerialization.data(withJSONObject: object))
  }

  func testFirstSnapshotSeedsWithoutAnnouncingAndRepeatedSnapshotDoesNotNotify() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-30))
    let item = try chat()
    XCTAssertTrue(
      feed.update(profile: profile, chats: [item], complete: true, live: false, now: now)
        .candidates.isEmpty)
    XCTAssertTrue(
      feed.update(profile: profile, chats: [item], complete: true, live: true, now: now)
        .candidates.isEmpty)
  }

  func testRecentIncomingProducesOneCandidateAndDuplicateRowsAreIgnored() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-60))
    let item = try chat()
    let delta = feed.update(
      profile: profile, chats: [item, item], complete: true, live: true, now: now)
    XCTAssertEqual(delta.candidates.map(\.lastId), ["m1"])
    XCTAssertTrue(
      feed.update(profile: profile, chats: [item], complete: true, live: true, now: now)
        .candidates.isEmpty)
  }

  func testOldMessageAfterReconnectIsNotAnnounced() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-3_600))
    let old = try chat(secondsAgo: 900)
    XCTAssertTrue(
      feed.update(profile: profile, chats: [old], complete: true, live: true, now: now)
        .candidates.isEmpty)
    XCTAssertEqual(feed.unread[UnifiedChatID(profile: profile, key: "room")], 1)
  }

  func testDelayedUnreadCountCanAnnounceAlreadySeenRecentHeadOnce() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-60))
    let clean = try chat(unread: 0)
    XCTAssertTrue(
      feed.update(profile: profile, chats: [clean], complete: true, live: true, now: now)
        .candidates.isEmpty)
    let unread = try chat(unread: 1)
    XCTAssertEqual(
      feed.update(profile: profile, chats: [unread], complete: true, live: true, now: now)
        .candidates.count, 1)
    XCTAssertTrue(
      feed.update(profile: profile, chats: [unread], complete: true, live: true, now: now)
        .candidates.isEmpty)
  }

  func testIncompletePageDoesNotClearMissingChatsAndCompletePageDoes() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-60))
    let item = try chat()
    let key = UnifiedChatID(profile: profile, key: "room")
    _ = feed.update(profile: profile, chats: [item], complete: true, live: true, now: now)
    XCTAssertTrue(feed.current(key, head: "m1"))
    XCTAssertTrue(
      feed.update(profile: profile, chats: [], complete: false, live: true, now: now)
        .cleared.isEmpty)
    XCTAssertTrue(feed.current(key, head: "m1"))
    XCTAssertEqual(
      feed.update(profile: profile, chats: [], complete: true, live: true, now: now)
        .cleared, [key])
    XCTAssertFalse(feed.current(key, head: "m1"))
  }

  func testZeroUnreadClearsOnlyObservedChatAndProfileRemovalIsScoped() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-60))
    let first = try chat("one", id: "a")
    let second = try chat("two", id: "b")
    _ = feed.update(profile: profile, chats: [first], complete: true, live: true, now: now)
    _ = feed.update(profile: otherProfile, chats: [second], complete: true, live: true, now: now)
    let cleared = try chat("one", id: "a", unread: 0)
    XCTAssertEqual(
      feed.update(profile: profile, chats: [cleared], complete: false, live: true, now: now)
        .cleared, [UnifiedChatID(profile: profile, key: "one")])
    XCTAssertTrue(feed.current(UnifiedChatID(profile: otherProfile, key: "two"), head: "b"))
    feed.remove(profile)
    XCTAssertTrue(feed.current(UnifiedChatID(profile: otherProfile, key: "two"), head: "b"))
  }

  func testAccountsWithSameChatKeyHaveIndependentHeadsAndUnreadCounts() throws {
    var feed = NotificationFeed(start: now.addingTimeInterval(-60))
    let item = try chat()
    _ = feed.update(profile: profile, chats: [item], complete: true, live: true, now: now)
    let delta = feed.update(
      profile: otherProfile, chats: [item], complete: true, live: true, now: now)
    XCTAssertEqual(delta.candidates.count, 1)
    XCTAssertEqual(feed.unread.count, 2)
  }

  func testIncomingRequiresExactLatestMessageAndNotOwnAuthor() throws {
    let item = try chat()
    XCTAssertEqual(NotificationFeed.incoming([try message()], for: item)?.id, "m1")
    XCTAssertNil(NotificationFeed.incoming([try message(author: "Вы")], for: item))
    XCTAssertNil(NotificationFeed.incoming([try message("other")], for: item))
    XCTAssertNil(
      NotificationFeed.incoming(
        [try message(time: Int64(now.timeIntervalSince1970 * 1000) - 1)], for: item))
  }

  func testPreviewCleansWhitespaceTruncatesAndHidesSensitiveOrTransientContent() throws {
    XCTAssertEqual(
      NotificationFeed.body(
        try message(author: "Аня", body: "  привет\n   мир "), title: "Команда", preview: true),
      "Аня · привет мир")
    XCTAssertEqual(
      NotificationFeed.body(
        try message(body: String(repeating: "д", count: 220)), title: "Команда", preview: true
      ).count,
      180)
    XCTAssertEqual(
      NotificationFeed.body(try message(body: "секрет"), title: "Команда", preview: false),
      "Новое сообщение")
    let transient = [
      ["index": 0, "kind": "photo", "name": "x", "duration": 0, "transient": true] as [String: Any]
    ]
    XCTAssertEqual(
      NotificationFeed.body(
        try message(body: "секрет", files: transient), title: "Команда", preview: true),
      "Новое сообщение")
    XCTAssertEqual(
      NotificationFeed.body(
        try message(
          body: "[Фото]", files: [["index": 0, "kind": "photo", "name": "x", "duration": 0]]),
        title: "Команда", preview: true), "Аня · Фото")
  }

  func testNotificationRouteDoesNotExposeRawChatKey() {
    let secretKey = "+15551234567@lid"
    let route = UnifiedChatID(profile: profile, key: secretKey).notificationID
    XCTAssertTrue(route.hasPrefix(UnifiedChatID.notificationPrefix(profile)))
    XCTAssertFalse(route.contains(secretKey))
    XCTAssertNotEqual(route, UnifiedChatID(profile: otherProfile, key: secretKey).notificationID)
    XCTAssertNotEqual(route, UnifiedChatID(profile: profile, key: "different").notificationID)
  }
}

extension NotificationFeedTests {
  @MainActor func testMuteAndBadgeAreAccountScopedAndPreserveSettings() throws {
    let suite = "io.pingvela.tests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let alerts = MessageAlerts(defaults: defaults)
    let first = Profile(id: profile, service: .max, name: "One")
    let second = Profile(id: otherProfile, service: .max, name: "Two")
    let api = PingVela(
      transport: LocalTransport { _, _ in
        XCTFail("No network calls for an offline snapshot")
        throw PingVelaError("UNEXPECTED")
      })
    let key = UnifiedChatID(profile: profile, key: "sensitive@example")
    let a = try chat(key.key, unread: 2)
    let b = try chat(key.key, unread: 4)
    alerts.update(profile: first, chats: [a], complete: true, live: false, api: api)
    alerts.update(profile: second, chats: [b], complete: true, live: false, api: api)
    XCTAssertEqual(alerts.unreadCount, 6)
    alerts.toggleMute(key)
    XCTAssertEqual(alerts.unreadCount, 4)
    alerts.toggleMute(profile: otherProfile)
    XCTAssertEqual(alerts.unreadCount, 0)
    XCTAssertFalse(alerts.previews)
    alerts.previews = true
    alerts.sound = false
    alerts.keepRunning = false
    let restored = MessageAlerts(defaults: defaults)
    XCTAssertTrue(restored.previews)
    XCTAssertFalse(restored.sound)
    XCTAssertFalse(restored.keepRunning)
    XCTAssertTrue(restored.isMuted(key))
    XCTAssertFalse(restored.isMuted(UnifiedChatID(profile: otherProfile, key: key.key)))
    XCTAssertTrue(restored.isMuted(profile: otherProfile))
    XCTAssertFalse(String(describing: defaults.persistentDomain(forName: suite)).contains(key.key))
    alerts.toggleMute(key)
    XCTAssertEqual(alerts.unreadCount, 2)
    alerts.remove(profile, forget: true)
    XCTAssertEqual(alerts.unreadCount, 0)
    XCTAssertTrue(alerts.isMuted(profile: otherProfile))
  }
}

extension NotificationFeedTests {
  @MainActor func testHiddenListAndRemovalDifferAndIncomingAfterRestartNotifiesOncePerProfile() throws {
    let suite = "fixture.local_history." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var preferences = ChatPreferences(defaults: defaults)
    var feed = NotificationFeed(start: now.addingTimeInterval(-20))
    let first = UnifiedChatID(profile: profile, key: "room")
    let second = UnifiedChatID(profile: otherProfile, key: "room")
    let old = try chat(id: "old", secondsAgo: 3, unread: 2)
    let incoming = try chat(id: "incoming", unread: 1)
    let one = Profile(id: profile, service: .max, name: "Team")
    let two = Profile(id: otherProfile, service: .max, name: "Home")
    let accounts = [UnifiedChat(profile: one, chat: old), UnifiedChat(profile: two, chat: old)]

    preferences.setHidden(first, true)
    XCTAssertEqual(preferences.rows(accounts, showingHidden: true).map(\.id), [first])
    XCTAssertEqual(preferences.rows(accounts, showingHidden: false).map(\.id), [second])
    XCTAssertNil(preferences.cutoff(first))
    for account in [first, second] {
      _ = feed.update(profile: account.profile, chats: [old], complete: true, live: false, now: now)
    }
    XCTAssertTrue(feed.current(first, head: "old"))
    preferences.removeLocally(first, head: old.lastTime, now: now.addingTimeInterval(-1))
    feed.remove(first)
    preferences = ChatPreferences(defaults: defaults)
    XCTAssertFalse(feed.current(first, head: "old"))
    XCTAssertTrue(feed.current(second, head: "old"))
    XCTAssertNil(feed.unread[first])
    XCTAssertEqual(feed.unread[second], 2)
    XCTAssertFalse(preferences.hasHidden(profile: profile))

    let cutoff = try XCTUnwrap(preferences.cutoff(first))
    let candidates = [old, try chat(id: "delayed", secondsAgo: 1)]
      .filter { LocalHistory.visible($0, after: cutoff) }
    let previous = feed.update(profile: profile, chats: candidates, complete: true, live: true, now: now)
    XCTAssertTrue(previous.candidates.isEmpty)
    XCTAssertNil(feed.unread[first])
    let visible = [incoming].filter { LocalHistory.visible($0, after: cutoff) }
    let next = feed.update(profile: profile, chats: visible, complete: true, live: true, now: now)
    XCTAssertEqual(next.candidates.map(\.lastId), ["incoming"])
    XCTAssertTrue(feed.current(first, head: "incoming"))
    XCTAssertEqual(feed.unread[first], 1)
    XCTAssertEqual(feed.unread[second], 2)
    XCTAssertTrue(feed.update(profile: profile, chats: visible, complete: true, live: true, now: now).candidates.isEmpty)
    XCTAssertEqual(NotificationFeed.incoming([try message("incoming")], for: incoming)?.id, "incoming")
    XCTAssertNil(NotificationFeed.incoming([try message("old")], for: incoming))
    XCTAssertNil(NotificationFeed.incoming([try message("incoming", author: "Вы")], for: incoming))
  }

  @MainActor func testDeletingChatClearsItsBadgeWithoutMutatingMuteOrOtherProfile() throws {
    let suite = "fixture.alerts." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let alerts = MessageAlerts(defaults: defaults)
    let first = Profile(id: profile, service: .max, name: "First")
    let other = Profile(id: otherProfile, service: .max, name: "Second")
    let chatID = UnifiedChatID(profile: profile, key: "room")
    let api = PingVela(transport: LocalTransport { _, _ in
      XCTFail("No provider traffic, receipts or notification requests expected.")
      throw PingVelaError("FIXTURE")
    })
    alerts.update(profile: first, chats: [try chat(unread: 2)], complete: true, live: false, api: api)
    alerts.update(profile: other, chats: [try chat(unread: 5)], complete: true, live: false, api: api)
    XCTAssertEqual(alerts.unreadCount, 7)
    alerts.clearRemovedChat(chatID)
    XCTAssertEqual(alerts.unreadCount, 5)
    XCTAssertFalse(alerts.isMuted(chatID))
    alerts.toggleMute(chatID)
    alerts.update(profile: first, chats: [try chat(id: "new", unread: 1)], complete: true, live: false, api: api)
    XCTAssertEqual(alerts.unreadCount, 5)
    alerts.toggleMute(chatID)
    XCTAssertEqual(alerts.unreadCount, 6)
    alerts.clearRemovedChat(chatID)
    XCTAssertEqual(alerts.unreadCount, 5)
    XCTAssertFalse(alerts.isMuted(profile: profile))
    XCTAssertFalse(alerts.isMuted(profile: otherProfile))
  }
}
