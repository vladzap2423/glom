import PingVela
import XCTest

@testable import PingVelaMac

@MainActor final class UnifiedChatTests: XCTestCase {
  private func chat(_ key: String, time: Int, unread: Int = 0) throws -> Chat {
    let data = try JSONSerialization.data(withJSONObject: [
      "key": key, "source": "fixture", "account": "fixture", "id": key,
      "title": key, "unread": unread, "hasGap": false, "lastTime": time
    ])
    return try JSONDecoder().decode(Chat.self, from: data)
  }

  func testSortingAndAccountIdentity() throws {
    let first = Session(Profile(id: UUID(), service: .max, name: "One"), fresh: false)
    let second = Session(Profile(id: UUID(), service: .wa, name: "Two"), fresh: false)
    first.chats = [try chat("same", time: 10, unread: 2), try chat("older", time: 1)]
    second.chats = [try chat("same", time: 20)]
    let rows = UnifiedChat.sorted([first, second])
    XCTAssertEqual(rows.map { $0.chat.lastTime }, [20, 10, 1])
    XCTAssertNotEqual(rows[0].id, rows[1].id)
    XCTAssertEqual(rows[1].chat.unread, 2)
  }

  func testOpeningRoutesToAccountAndProfileSelectionExitsUnified() async throws {
    let hub = Hub()
    let first = Profile(id: UUID(), service: .max, name: "One")
    let second = Profile(id: UUID(), service: .wa, name: "Two")
    let one = Session(first, fresh: false)
    let two = Session(second, fresh: false)
    for session in [one, two] {
      session.transport = try GoBridgeTransport(
        provider: XCTUnwrap(session.profile.service.provider), slot: session.profile.id,
        client: Stub([session.profile.service == .wa ? "begin:restore:offline" : "begin:phone:ready"]))
      session.chats = [try chat("same", time: 1)]
    }
    hub.saved = [first, second]
    hub.connectSaved { $0.id == first.id ? one : two }
    let id = UnifiedChatID(profile: second.id, key: "same")
    hub.openUnified(id)
    XCTAssertTrue(hub.current === two)
    XCTAssertTrue(hub.unified)
    XCTAssertEqual(hub.unifiedSelection, id)
    XCTAssertEqual(two.selected, "same")
    XCTAssertNil(one.selected)
    hub.select(first)
    XCTAssertFalse(hub.unified)
    XCTAssertNil(hub.unifiedSelection)
    XCTAssertTrue(hub.current === one)
    await hub.shutdown()
  }
}

extension UnifiedChatTests {
  func testTwoMAXProfilesKeepDistinctChatsAndFilter() async throws {
    let hub = Hub()
    let a = Session(Profile(id: UUID(), service: .max, name: "MAX 1"), fresh: false)
    let b = Session(Profile(id: UUID(), service: .max, name: "Работа"), fresh: false)
    for s in [a, b] {
      s.transport = try GoBridgeTransport(provider: .max, slot: s.profile.id, client: Stub(["begin:phone:ready"]))
      s.chats = [try chat("shared", time: 20, unread: 2)]
    }
    hub.saved = [a.profile, b.profile]
    hub.connectSaved { $0.id == a.profile.id ? a : b }
    hub.showUnified()
    hub.unifiedFilter = "shared"
    hub.unifiedUnread = true
    let ids = hub.unifiedRows.map(\.id)
    XCTAssertEqual(Set(ids).count, 2)
    XCTAssertEqual(a.profile.sourceLabel, "MAX")
    XCTAssertEqual(b.profile.sourceLabel, "MAX · Работа")
    hub.openUnified(UnifiedChatID(profile: b.profile.id, key: "shared"))
    XCTAssertTrue(hub.current === b)
    XCTAssertEqual(hub.unifiedFilter, "shared")
    XCTAssertTrue(hub.unifiedUnread)
    XCTAssertNil(a.selected)
    XCTAssertEqual(b.selected, "shared")
    XCTAssertTrue(hub.unifiedRows.allSatisfy { $0.chat.unread == 2 })
    hub.showUnified()
    XCTAssertNil(hub.unifiedSelection)
    b.chats = [try chat("new", time: 40)]
    XCTAssertEqual(hub.unifiedRows.first?.chat.key, "new")
    await hub.shutdown()
  }
}

extension UnifiedChatTests {
  func testNotificationOpensExactAccountAndClearsFiltersAfterCacheLoads() async throws {
    let hub = Hub()
    let a = Session(Profile(id: UUID(), service: .max, name: "A"), fresh: false)
    let b = Session(Profile(id: UUID(), service: .max, name: "B"), fresh: false)
    for s in [a, b] {
      s.transport = try GoBridgeTransport(provider: .max, slot: s.profile.id, client: Stub(["begin:phone:ready"]))
    }
    a.chats = [try chat("shared", time: 20)]
    hub.saved = [a.profile, b.profile]
    hub.connectSaved { $0.id == a.profile.id ? a : b }
    hub.unifiedFilter = "other"
    hub.unifiedUnread = true
    let target = UnifiedChatID(profile: b.profile.id, key: "shared")
    hub.openNotification(target.notificationID)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertNil(a.selected)
    b.chats = [try chat("shared", time: 21)]
    for _ in 0..<50 where hub.unifiedSelection != target {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(hub.unifiedSelection, target)
    XCTAssertTrue(hub.current === b)
    XCTAssertEqual(hub.unifiedFilter, "")
    XCTAssertFalse(hub.unifiedUnread)
    XCTAssertNil(a.selected)
    await hub.shutdown()
  }
}

extension UnifiedChatTests {
  func testHiddenPinnedAndMutedAreLocalToEachAccount() async throws {
    let key = "test." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
    defer { defaults.removePersistentDomain(forName: key) }
    var preferences = ChatPreferences(defaults: defaults)
    let first = Profile(id: UUID(), service: .max, name: "One")
    let second = Profile(id: UUID(), service: .max, name: "Two")
    let rows = [
      UnifiedChat(profile: first, chat: try chat("shared", time: 20)),
      UnifiedChat(profile: second, chat: try chat("shared", time: 10)),
    ]
    let alerts = MessageAlerts(defaults: defaults)
    alerts.toggleMute(rows[0].id)
    XCTAssertTrue(alerts.isMuted(rows[0].id))
    XCTAssertFalse(alerts.isMuted(rows[1].id))
    preferences.togglePin(rows[1].id)
    XCTAssertEqual(preferences.rows(rows, showingHidden: false).map(\.id), [rows[1].id, rows[0].id])
    preferences.setHidden(rows[1].id, true)
    preferences = ChatPreferences(defaults: defaults)
    XCTAssertTrue(preferences.hasHidden(profile: second.id))
    XCTAssertFalse(preferences.hasHidden(profile: first.id))
    XCTAssertEqual(preferences.rows(rows, showingHidden: true).map(\.id), [rows[1].id])
    XCTAssertEqual(preferences.rows(rows, showingHidden: false).map(\.id), [rows[0].id])
    preferences.setHidden(rows[1].id, false)
    XCTAssertFalse(preferences.hasHidden(profile: nil))
    XCTAssertTrue(preferences.isPinned(rows[1].id))
    preferences.setHidden(rows[0].id, true)
    preferences.forget(second.id)
    XCTAssertTrue(preferences.isHidden(rows[0].id))
    XCTAssertFalse(preferences.isPinned(rows[1].id))
    XCTAssertFalse(defaults.dictionaryRepresentation().description.contains("shared\""))
  }
}

extension UnifiedChatTests {
  func testRemovalPersistsWithoutAffectingLoginOrAnotherAccountAndNewActivityReturns() async throws {
    let suite = "ChatRemoval." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let hub = Hub()
    hub.chatPreferences = ChatPreferences(defaults: defaults)
    let one = Session(Profile(id: UUID(), service: .max, name: "One"), fresh: false)
    let two = Session(Profile(id: UUID(), service: .max, name: "Two"), fresh: false)
    let head = try chat("room", time: 100)
    for profile in [one, two] {
      profile.transport = try GoBridgeTransport(provider: .max, slot: profile.profile.id,
        client: Stub(["begin:phone:ready"]))
      profile.chats = [head]
    }
    hub.saved = [one.profile, two.profile]
    hub.connectSaved { $0.id == one.profile.id ? one : two }
    let transport = try XCTUnwrap(one.transport)
    let target = UnifiedChatID(profile: one.profile.id, key: "room")
    hub.chatPreferences.togglePin(target)
    hub.chatPreferences.setHidden(target, true)
    hub.unifiedSelection = target
    one.selected = "room"
    hub.removeChatLocally(target, now: Date(timeIntervalSince1970: 1))
    XCTAssertTrue(one.transport === transport)
    XCTAssertEqual(hub.saved.count, 2)
    XCTAssertNil(hub.unifiedSelection)
    XCTAssertNil(one.selected)
    XCTAssertTrue(one.chats.isEmpty)
    XCTAssertEqual(two.chats, [head])
    let persisted = ChatPreferences(defaults: defaults)
    XCTAssertFalse(persisted.isPinned(target))
    XCTAssertFalse(persisted.isHidden(target))
    XCTAssertEqual(persisted.cutoff(target), 1000)
    XCTAssertNil(persisted.cutoff(UnifiedChatID(profile: two.profile.id, key: "room")))
    XCTAssertFalse(defaults.dictionary(forKey: "chats.removedThrough")!.keys.contains("room"))
    hub.chatPreferences = persisted
    let next = try chat("room", time: 1001)
    XCTAssertEqual(one.visibleChats([head, try chat("room", time: 1000)]), [])
    XCTAssertEqual(one.visibleChats([next]), [next])
    XCTAssertEqual(two.visibleChats([head]), [head])
    hub.chatPreferences.forget(one.profile.id)
    XCTAssertNil(ChatPreferences(defaults: defaults).cutoff(target))
    await hub.shutdown()
  }
}
