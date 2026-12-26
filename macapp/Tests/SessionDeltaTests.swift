import PingVela
import XCTest
@testable import PingVelaMac

final class SessionDeltaTests: XCTestCase {
  private func chat(_ key: String, _ stamp: Int) throws -> Chat {
    try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: [
      "key": key, "id": key, "source": "MAX", "account": "test", "title": key,
      "lastId": String(stamp), "lastTime": stamp, "hasGap": false, "unread": 0
    ]))
  }
  private func event(_ key: String) throws -> ChangeBatch {
    try JSONDecoder().decode(ChangeBatch.self, from: JSONSerialization.data(withJSONObject: [
      "cursor": "next", "changed": true, "reset": false, "events": [["kind": "messages", "key": key]]
    ]))
  }
  @MainActor private func account(_ api: PingVela) throws -> Session {
    let session = Session(.init(id: UUID(), service: .max, name: "fixture"), fresh: false)
    try session.preparePreview(api: api, number: "")
    session.chats = try [chat("a", 9), chat("b", 7)]
    session.selected = "b"
    return session
  }
  @MainActor func testSingleChangedRowDoesNotRereadUnrelatedThread() async throws {
    let update = try JSONEncoder().encode([chat("a", 17)])
    let api = PingVela(transport: LocalTransport { path, body in
      XCTAssertEqual(path, "v1/chats")
      let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any]
      XCTAssertEqual(fields?["keys"] as? [String], ["a"])
      return update
    })
    let session = try account(api)
    let revision = session.revision
    let patched = try await session.applyUpdates(event("a"), api: api)
    XCTAssertTrue(patched)
    XCTAssertEqual(session.chats.map(\.lastTime), [17,7])
    XCTAssertEqual(session.revision, revision)
    session.selected = "a"
    let edit = try await session.applyUpdates(event("a"), api: api)
    XCTAssertTrue(edit)
    XCTAssertEqual(session.revision, revision + 1)
  }

  @MainActor func testUnknownMissingOrRemovedRowRequiresSnapshot() async throws {
    let empty = PingVela(transport: LocalTransport { _, _ in Data("[]".utf8) })
    let session = try account(empty)
    let before = session.chats
    let missing = try await session.applyUpdates(event("a"), api: empty)
    XCTAssertFalse(missing)
    let blocked = PingVela(transport: LocalTransport { _, _ in
      XCTFail("Unknown or global events must not use a partial read")
      return Data("[]".utf8)
    })
    let newChat = try await session.applyUpdates(event("new"), api: blocked)
    XCTAssertFalse(newChat)
    let stale = try JSONEncoder().encode([chat("a", 10)])
    session.removedThrough = { _ in 12 }
    let old = PingVela(transport: LocalTransport { _, _ in stale })
    let removed = try await session.applyUpdates(event("a"), api: old)
    XCTAssertFalse(removed)
    XCTAssertEqual(session.chats, before)
  }
}
