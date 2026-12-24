import PingVela
import XCTest

@testable import PingVelaMac

final class ReadReceiptTests: XCTestCase {
  func testOnlyVisibleLatestMessageInActiveChat() async throws {
    let chat = try JSONDecoder().decode(Chat.self, from: Data(
      #"{"key":"room","id":"1","source":"MAX","account":"a","title":"Команда","hasGap":false,"unread":2,"lastId":"42"}"#.utf8))
    func target(_ visible: String?, selected: String = "room", active: Bool = true,
                offline: Bool = false, searching: Bool = false) -> ReadReceipt? {
      ReadReceipt.target(chat: chat, selected: selected, visible: visible, active: active,
                         offline: offline, searching: searching)
    }
    XCTAssertNil(target(nil))
    XCTAssertNil(target("41"))
    XCTAssertNil(target("42", selected: "other"))
    XCTAssertNil(target("42", active: false))
    XCTAssertNil(target("42", searching: true))
    XCTAssertNil(target("42", offline: true))
    let receipt = try XCTUnwrap(target("42"))
    let api = PingVela(transport: LocalTransport { path, data in
      XCTAssertEqual(path, "v1/markRead")
      let input = try JSONSerialization.jsonObject(with: data) as? [String: Any]
      XCTAssertEqual(input?["lastId"] as? String, "42")
      XCTAssertEqual(input?["key"] as? String, "room")
      XCTAssertEqual(input?["remote"] as? Bool, true)
      return Data(#"{"ok":true}"#.utf8)
    })
    try await receipt.send(using: api)
  }

  func testLazyRowsOutsideViewportAreNotRead() {
    let viewport = CGRect(x: 0, y: -100, width: 200, height: 150)
    XCTAssertTrue(VisibleTail.visible(height: 50, viewport: viewport))
    XCTAssertFalse(VisibleTail.visible(height: 80, viewport: viewport))
    XCTAssertFalse(VisibleTail.visible(height: 50, viewport: nil))
    XCTAssertFalse(VisibleTail.visible(height: 50, viewport: viewport.offsetBy(dx: 0, dy: 200)))
  }
}

extension ReadReceiptTests {
  func testReadErrorsOnlyExposeKnownCodes() {
    let code = "MAX_READ_CONNECTION"
    XCTAssertTrue(ReadReceipt.failure(GoBridgeTransport.bridgeFailure(operation: "markRead", code: code)).contains(code))
    XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "auth", code: code).code, "BRIDGE_ERROR")
    XCTAssertFalse(ReadReceipt.failure(GoBridgeTransport.bridgeFailure(operation: "markRead", code: "secret")).contains("secret"))
  }
}
