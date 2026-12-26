import PingVela
import XCTest
@testable import PingVelaMac

final class ChatBrowserTests: XCTestCase {
  private func chat(_ key: String, _ unread: Int, _ last: Int) throws -> Chat {
    try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: [
      "key": key, "id": key, "account": "fixture", "source": "MAX", "hasGap": false,
      "lastTime": last, "lastId": String(last), "title": key, "unread": unread,
    ]))
  }

  func testOrderUnreadThenPinnedThenTimeInBothLists() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var preferences = ChatPreferences(defaults: defaults)
    let p = Profile(id: UUID(), service: .max, name: "One")
    let q = Profile(id: UUID(), service: .max, name: "Two")
    let first = try [chat("read-pinned", 0, 100), chat("unread", 1, 200),
      chat("unread-pinned", 2, 1), chat("read", 0, 300), chat("unread-new", 3, 250)]
      .map { UnifiedChat(profile: p, chat: $0) }
    preferences.togglePin(first[0].id)
    preferences.togglePin(first[2].id)
    let all = preferences.rows(first, showingHidden: false)
    XCTAssertEqual(all.map(\.chat.key), ["unread-pinned", "unread-new", "unread", "read-pinned", "read"])
    let second = UnifiedChat(profile: q, chat: try chat("read-pinned", 1, 400))
    XCTAssertEqual(preferences.rows(first + [second], showingHidden: false).map(\.id),
      [all[0].id, second.id, all[1].id, all[2].id, all[3].id, all[4].id])
    preferences.setHidden(first[2].id, true)
    XCTAssertEqual(preferences.rows(first, showingHidden: true).map(\.id), [first[2].id])
    XCTAssertEqual(preferences.rows(first, showingHidden: false).first?.id, first[4].id)
  }

  func testFolderIsolationReloadAndDeletion() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let one = UnifiedChatID(profile: UUID(), key: "shared-key")
    let two = UnifiedChatID(profile: UUID(), key: one.key)
    let folder = ChatFolder(profile: one.profile, name: "  Учёба ", symbol: "book",
                            tint: .violet, transparent: true)
    var store = FolderStore(defaults: defaults)
    store.save(folder)
    store.toggle(one, in: folder.id)
    store.toggle(two, in: folder.id)
    store = FolderStore(defaults: defaults)
    let saved = try XCTUnwrap(store.folders(for: one.profile).first)
    XCTAssertEqual(saved.name, "Учёба")
    XCTAssertEqual(saved.symbol, "book")
    XCTAssertEqual(saved.tint, .violet)
    XCTAssertTrue(saved.transparent)
    XCTAssertTrue(saved.contains(one))
    XCTAssertFalse(saved.contains(two))
    XCTAssertEqual(saved.members, [one.notificationID])
    XCTAssertTrue(store.folders(for: two.profile).isEmpty)
    var prefs = ChatPreferences(defaults: defaults)
    prefs.togglePin(one)
    store.delete(folder.id)
    XCTAssertTrue(FolderStore(defaults: defaults).entries.isEmpty)
    XCTAssertTrue(ChatPreferences(defaults: defaults).isPinned(one))
    store.save(saved)
    store.forget(two.profile)
    XCTAssertEqual(store.entries.count, 1)
    store.forget(one)
    XCTAssertTrue(store.entries[0].members.isEmpty)
    store.forget(one.profile)
    XCTAssertTrue(FolderStore(defaults: defaults).entries.isEmpty)
  }

  func testDensityIndependentWidthStopsAndCycle() {
    XCTAssertEqual(ChatWidth.min.points(window: 910), 286)
    XCTAssertEqual(ChatWidth.min.points(window: 1200), 310)
    XCTAssertEqual(ChatWidth.max.points(window: 1200), 456)
    XCTAssertEqual(ChatWidth.max.points(window: 1920), 480)
    XCTAssertEqual(ChatWidth.icons.points(window: 1200), 80)
    XCTAssertEqual(ChatWidth.min.next.next.next, .min)
    XCTAssertEqual(ChatWidth.icons.moved(-1), .icons)
    XCTAssertEqual(ChatWidth.max.moved(1), .max)
    XCTAssertEqual(ChatWidth.min.dragged(-20), .min)
    XCTAssertEqual(ChatWidth.min.dragged(-65), .icons)
    XCTAssertEqual(ChatWidth.icons.dragged(280), .max)
    XCTAssertEqual(ChatWidth.max.dragged(-330), .icons)
    XCTAssertEqual([1, 12, 99, 100, 4000].map(CountBadge.label), ["1", "12", "99", "99+", "99+"])
  }

  #if DEBUG
  @MainActor func testOutOfPageIncomingChatAndNotificationExitFolder() async throws {
    let slot = Profile(id: UUID(), service: .max, name: "One")
    let session = Session(slot, fresh: false)
    let hub = Hub()
    let source = try (1...100).map { try chat("key\($0)", 0, $0) }
    let incoming = try chat("outside", 12, 0)
    let transport = LocalTransport { path, body in
      if path.hasSuffix("chats") {
        let q = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        return try JSONEncoder().encode(q?["unread"] as? Bool == true ? [incoming] : source)
      }
      if path.hasSuffix("status") { return Data(#"[{"label":"Online","connected":true}]"#.utf8) }
      XCTFail("No message downloads, reads or sends expected")
      throw PingVelaError("FIXTURE")
    }
    try session.preparePreview(api: PingVela(transport: transport), number: "+12025550100")
    hub.previewSessions([session])
    hub.current = session
    hub.unified = false
    hub.folderID = UUID()
    await session.reload()
    XCTAssertEqual(session.chats.filter { $0.key == "outside" }.count, 1)
    XCTAssertEqual(session.chats.last?.unread, 12)
    let id = UnifiedChatID(profile: slot.id, key: incoming.key)
    hub.openNotification(id.notificationID)
    for _ in 0..<20 where hub.unifiedSelection != id { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertTrue(hub.unified)
    XCTAssertNil(hub.folderID)
    XCTAssertEqual(hub.unifiedSelection, id)
    XCTAssertEqual(session.selected, incoming.key)
    await hub.shutdown()
  }
  #endif
}
