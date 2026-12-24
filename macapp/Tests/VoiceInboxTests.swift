import PingVela
import PingVelaDirect
import XCTest

@testable import PingVelaMac

@MainActor final class VoiceInboxTests: XCTestCase {
  func testAutomaticIncomingAndOutgoingWithCacheAndNoRead() async throws {
    let previousAuto = UserDefaults.standard.object(forKey: "autoVoiceText")
    UserDefaults.standard.set(true, forKey: "autoVoiceText")
    defer {
      if let previousAuto {
        UserDefaults.standard.set(previousAuto, forKey: "autoVoiceText")
      } else {
        UserDefaults.standard.removeObject(forKey: "autoVoiceText")
      }
    }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let slot = UUID()
    let store = try TranscriptStore(root: dir, profileID: slot, key: Data(repeating: 1, count: 32))
    let ms = Int64(Date().timeIntervalSince1970 * 1000)
    let chat = try JSONDecoder().decode(
      Chat.self,
      from: Data(
        """
        {"key":"test","source":"WhatsApp","account":"test","id":"1","title":"demo","hasGap":false,"unread":1,"lastId":"4","lastTime":\(ms)}
        """.utf8))
    let rows = Data(
      """
      [{"key":"test","id":"3","body":"","author":"demo","time":\(ms),"files":[{"index":0,"kind":"voice","name":"demo","duration":3}],"cursor":{"t":\(ms),"row":1},"reactions":[]},
       {"key":"test","id":"4","body":"","author":"Вы","time":\(ms),"files":[{"index":0,"kind":"voice","name":"demo","duration":3}],"cursor":{"t":\(ms),"row":2},"reactions":[]}]
      """.utf8)
    let audio = try VoiceCodec.encode(Data(repeating: 0, count: 9600))
    let bin = try JSONSerialization.data(withJSONObject: ["base64": audio.base64EncodedString()])
    var downloads = [String]()
    let api = PingVela(
      transport: LocalTransport { path, body in
        if path == "v1/messages" { return rows }
        if path == "v1/download" {
          let request = try JSONSerialization.jsonObject(with: body) as? [String: Any]
          let captured = request?["id"] as? String ?? ""
          await MainActor.run { downloads.append(captured) }
          return bin
        }
        XCTFail("Unexpected operation")
        throw PingVelaError("TEST")
      })
    var calls = 0
    let inbox = VoiceInbox(slot, store: store) { wav, _ in
      XCTAssertNotNil(VoiceController.speechBuffer(wav))
      calls += 1
      return "Привет"
    }
    inbox.changed([chat], api: api, telegram: false)
    inbox.changed([chat], api: api, telegram: false)
    for _ in 0..<150 {
      if inbox.text.count == 2 && inbox.pending.isEmpty { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(calls, 2)
    XCTAssertEqual(Set(downloads), ["3", "4"])
    XCTAssertEqual(Set(inbox.text.values), ["Привет"])
    for id in inbox.text.keys {
      XCTAssertEqual(inbox.levels[id]?.count, 45)
      let saved = await store.read(id)
      XCTAssertEqual(saved, "Привет")
    }
    inbox.changed([chat], api: api, telegram: false)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(downloads.count, 2, "An unchanged head must not download again")
    inbox.stop()
    let reopened = VoiceInbox(slot, store: store) { _, _ in
      XCTFail("Repeated recognition")
      return ""
    }
    let message = try JSONDecoder().decode([Message].self, from: rows)[0]
    let cachedOnly = PingVela(
      transport: LocalTransport { _, _ in
        XCTFail("Unexpected network access")
        throw PingVelaError("TEST")
      })
    reopened.enqueue(
      message, message.files[0], api: cachedOnly,
      language: UserDefaults.standard.string(forKey: "language") ?? "ru-RU", cachedOnly: true)
    for _ in 0..<100 {
      if reopened.pending.isEmpty { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(reopened.text.values.contains("Привет"))
    XCTAssertEqual(reopened.levels.values.first?.count, 45)
    reopened.stop()
  }

  func testKnownHeadCatchesUpMessagesOlderThanStartupWindow() throws {
    let now = Int64(Date().timeIntervalSince1970 * 1000)
    let rows = try decodeRows(now: now)
    let found = VoiceInbox.newVoiceMessages(rows, after: "old", since: Date())
    XCTAssertEqual(found.map(\.id), ["new", "middle"])
  }

  func testMissingHeadFallsBackToRecentTailOnly() throws {
    let now = Int64(Date().timeIntervalSince1970 * 1000)
    let rows = try decodeRows(now: now)
    let found = VoiceInbox.newVoiceMessages(
      rows, after: "evicted", since: Date(timeIntervalSince1970: Double(now - 60_000) / 1000))
    XCTAssertEqual(found.map(\.id), ["new"])
  }

  private func decodeRows(now: Int64) throws -> [Message] {
    try JSONDecoder().decode(
      [Message].self,
      from: Data(
        """
        [{"key":"test","id":"new","body":"","author":"Вы","time":\(now - 1000),"files":[],"cursor":{"t":\(now - 3000),"row":3},"reactions":[]},
         {"key":"test","id":"middle","body":"","author":"demo","time":\(now - 3_600_000),"files":[],"cursor":{"t":\(now - 4000),"row":2},"reactions":[]},
         {"key":"test","id":"old","body":"","author":"demo","time":\(now - 3_600_000),"files":[],"cursor":{"t":\(now - 5000),"row":1},"reactions":[]}]
        """.utf8))
  }
}
