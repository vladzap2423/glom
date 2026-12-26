import PingVela
import XCTest
@testable import PingVelaMac

final class BeaconTests: XCTestCase {
  private let now = Date(timeIntervalSinceReferenceDate: 123456)
  private let profile = Profile(id: UUID(), service: .max, name: "Fixture One")

  private func preferences() throws -> UserDefaults {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  private func row(_ key: String, _ time: Int, unread: Int = 1, text: String = "Fixture text",
                   head: String? = "fixture-message-id", account: Profile? = nil) throws -> UnifiedChat {
    var fields: [String: Any] = [
      "key": key, "id": "provider-" + key, "account": "fixture", "source": "MAX",
      "title": "Fixture title", "hasGap": false, "lastTime": time, "unread": unread, "preview": text,
    ]
    fields["lastId"] = head
    let chat = try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: fields))
    return UnifiedChat(profile: account ?? profile, chat: chat)
  }

  func testQueuePrioritizesDueUpdatedAndQuestionsThenNewestUnread() throws {
    var store = BeaconStore(defaults: try preferences())
    let due = try row("due", 1, unread: 0)
    let previous = try row("updated", 2)
    let updated = try row("updated", 3, unread: 0, head: "next")
    let first = try row("first", 5, text: "Ready?")
    let second = try row("second", 4, text: "Ready？")
    let older = try row("older", 6)
    let newer = try row("newer", 7)
    let read = try row("read", 8, unread: 0, text: "Ignored?")
    store.remind(due, at: now)
    store.remind(previous, at: now.addingTimeInterval(60))
    let items = store.queue([older, read, newer, second, updated, due, first], now: now)
    XCTAssertEqual(items.map(\.id), [due.id, updated.id, first.id, second.id, newer.id, older.id])
    XCTAssertEqual(items.map(\.state), [.due, .update, .question, .question, .unread, .unread])
    XCTAssertTrue(items.allSatisfy { $0.state.active })
  }

  func testSnoozeOrderDeadlineAndNewMessageAfterDismissal() throws {
    let defaults = try preferences()
    var store = BeaconStore(defaults: defaults)
    let one = try row("one", 1)
    let two = try row("two", 2)
    let deadline = now.addingTimeInterval(5)
    let later = now.addingTimeInterval(10)
    store.remind(two, at: later)
    store.remind(one, at: deadline)
    store = BeaconStore(defaults: defaults)
    let queue = store.queue([two, one], now: now)
    XCTAssertEqual(queue.map(\.id), [one.id, two.id])
    XCTAssertEqual(queue.map(\.state), [.later(deadline), .later(later)])
    XCTAssertFalse(queue.contains { $0.state.active })
    XCTAssertEqual(store.state(one, now: deadline), .due)
    store.dismiss(one)
    store = BeaconStore(defaults: defaults)
    XCTAssertEqual(store.state(one, now: later), .dismissed)
    let next = try row("one", 1, text: "Follow-up?", head: "different-id")
    XCTAssertEqual(store.state(next, now: now), .question)
    store.clear(two.id)
    XCTAssertEqual(BeaconStore(defaults: defaults).state(two, now: now), .unread)
  }

  func testMissingMessageIDFallsBackToTimeAndSameIDSurvivesEdits() throws {
    var store = BeaconStore(defaults: try preferences())
    store.dismiss(try row("stable", 1))
    XCTAssertEqual(store.state(try row("stable", 2, text: "Edited?"), now: now), .dismissed)
    store.remind(try row("fallback", 4, head: nil), at: now)
    XCTAssertEqual(store.state(try row("fallback", 4, head: ""), now: now), .due)
    XCTAssertEqual(store.state(try row("fallback", 5, head: nil), now: now), .update)
  }

  func testOpaquePersistenceAndForgettingOneOfTwoIdenticalChats() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let other = Profile(id: UUID(), service: .max, name: "Fixture Two")
    let one = try row("private-chat-key", 1)
    let two = try row(one.chat.key, 1, account: other)
    var store = BeaconStore(defaults: defaults)
    store.dismiss(one)
    XCTAssertEqual(store.state(two, now: now), .unread)
    store.remind(two, at: now)
    let domain = try XCTUnwrap(defaults.persistentDomain(forName: suite))
    let payload = try XCTUnwrap(domain["beacon.followups.v1"] as? Data)
    let json = try XCTUnwrap(String(data: payload, encoding: .utf8))
    for secret in [one.chat.key, one.chat.id, one.chat.title, try XCTUnwrap(one.chat.preview),
                   try XCTUnwrap(one.chat.lastId), profile.name, other.name] {
      XCTAssertFalse(json.contains(secret))
    }
    store = BeaconStore(defaults: defaults)
    XCTAssertEqual(store.state(one, now: now), .dismissed)
    XCTAssertEqual(store.state(two, now: now), .due)
    store.forget(profile.id)
    store = BeaconStore(defaults: defaults)
    XCTAssertEqual(store.state(one, now: now), .unread)
    XCTAssertEqual(store.state(two, now: now), .due)
    store.clear(two.id)
    XCTAssertNil(defaults.data(forKey: "beacon.followups.v1"))
  }

  func testPreviewMakesOneLocalRequestAndExcludesOtherChatsAndClearedHistory() async throws {
    actor Counter {
      var count = 0
      func record() { count += 1 }
    }
    let requests = Counter()
    let api = PingVela(transport: LocalTransport { path, body in
      await requests.record()
      XCTAssertEqual(path, "v1/messages")
      let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
      XCTAssertEqual(fields["key"] as? String, "fixture")
      XCTAssertEqual(fields["take"] as? Int, 6)
      XCTAssertEqual(fields["localOnly"] as? Bool, true)
      let messages: [[String: Any]] = [("fixture", 5), ("other", 6), ("fixture", 3),
                                       ("fixture", 2), ("fixture", 4)].map { key, time in
        ["key": key, "id": String(time), "time": time, "author": "fixture", "body": "body",
         "cursor": ["t": time, "row": time], "files": [], "reactions": []]
      }
      return try JSONSerialization.data(withJSONObject: messages)
    })
    let messages = try await BeaconPreview.load(api, key: "fixture", after: 3)
    let count = await requests.count
    XCTAssertEqual(count, 1)
    XCTAssertEqual(messages.map(\.time), [4, 5])
  }
}
