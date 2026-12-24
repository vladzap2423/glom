import PingVela
import XCTest
@testable import PingVelaMac

private struct PagedContacts: MobileBridgeClient {
  func call(_ operation: String, inputJSON: String) throws -> String {
    guard operation == "chats" else { throw PingVelaError("UNEXPECTED_OPERATION") }
    let options = try JSONDecoder().decode(ChatOptions.self, from: Data(inputJSON.utf8))
    let offset = options.offset ?? 0
    guard [0, 100].contains(offset) else { throw PingVelaError("INVALID_OFFSET") }
    let list: [[String: Any]] = (offset..<min(offset + 100, 102)).map {
      ["key": "k\($0 == 100 ? 99 : $0)", "id": String($0), "title": "Contact",
       "account": "test", "source": "MAX", "hasGap": false]
    }
    return String(decoding: try JSONSerialization.data(withJSONObject: list), as: UTF8.self)
  }
  func close() {}
}

@MainActor final class NewContactTests: XCTestCase {
  func testOpenContactOutsideFirstPage() async throws {
    let profile = Profile(id: UUID(), service: .max, name: "Test")
    let s = Session(profile, fresh: false)
    s.transport = try GoBridgeTransport(provider: .max, slot: profile.id, client: PagedContacts())
    try await s.openContactChat("k101")
    XCTAssertEqual(s.selected, "k101")
    XCTAssertEqual(s.limit, 200)
    XCTAssertEqual(s.chats.count, 101)
    XCTAssertFalse(s.more)
    do {
      try await s.openContactChat("absent")
      XCTFail("Unexpected success")
    } catch {
      XCTAssertEqual(s.selected, "k101")
    }
    await s.stop(erase: false).value
  }
}
