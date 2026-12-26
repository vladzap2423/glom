import PingVela
import XCTest
@testable import PingVelaMac

private actor ForwardTransport: PingVelaTransport {
  private(set) var keys = [String]()

  func request(path: String, body: Data) throws -> Data {
    let payload = try JSONSerialization.jsonObject(with: body) as? [String: Any]
    let request = payload?["request"] as? [String: String]
    guard path == "v1/command", payload?["key"] as? String == "origin",
      request?["id"] == "9223372036854775807", request?["op"] == "forward",
      let key = request?["to"] else { throw PingVelaError("INVALID_INPUT") }
    keys.append(key)
    if key == "second" && keys.filter({ $0 == key }).count == 1 {
      throw PingVelaError("MAX_FORWARD_DENIED")
    }
    return Data(#"{"note":"OK"}"#.utf8)
  }
}

final class ForwardTests: XCTestCase {
  private func chat(_ key: String, account: String = "local") throws -> Chat {
    let row: [String: Any] = ["key": key, "id": key, "account": account, "source": "MAX",
      "title": "Чат \(key)", "nickname": "Получатель", "hasGap": false]
    return try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: row))
  }

  private func message(transient: Bool = false) throws -> Message {
    let row: [String: Any] = ["key": "origin", "id": "9223372036854775807", "time": 10,
      "author": "Вы", "body": "sample", "forwarded": true, "reactions": [], "cursor": ["t": 10, "row": 1],
      "files": [["kind": "photo", "name": "photo", "index": 0, "duration": 0, "transient": transient]]]
    return try JSONDecoder().decode(Message.self, from: JSONSerialization.data(withJSONObject: row))
  }

  func testForwardErrorsSurviveOnlyForTheRightOperation() {
    for code in ["MAX_FORWARD_DENIED", "MAX_FORWARD_MISSING", "MAX_FORWARD_FORMAT", "UNSUPPORTED_MESSAGE",
                 "SEND_UNCONFIRMED", "MAX_LIMIT"] {
      XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "command", code: code).code, code)
      XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "markRead", code: code).code, "BRIDGE_ERROR")
    }
    XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "command", code: "private details").code, "BRIDGE_ERROR")
  }

  @MainActor func testPartialFailureAndRetry() async throws {
    let origin = try chat("origin")
    let recipients = try [chat("first"), chat("second"), chat("other", account: "foreign")]
    let transport = ForwardTransport()
    let api = PingVela(transport: transport)
    let message = try message()
    XCTAssertEqual(message.forwarded, true)
    let batch = ForwardBatch()
    batch.toggle("first")
    batch.toggle("second")
    await batch.submit(message: message, source: origin, api: api) { recipients }
    XCTAssertEqual(batch.sent, ["first"])
    XCTAssertEqual(batch.selected, ["second"])
    XCTAssertEqual(batch.failures["second"], "MAX запретил пересылку.")
    batch.toggle("first")
    await batch.submit(message: message, source: origin, api: api) { recipients }
    let keys = await transport.keys
    XCTAssertEqual(keys, ["first", "second", "second"])
    XCTAssertTrue(batch.selected.isEmpty && batch.failures.isEmpty)
  }

  @MainActor func testIsolationSearchAndTransientMedia() async throws {
    let origin = try chat("origin")
    let recipients = try [chat("first"), chat("second"), chat("other", account: "foreign")]
    XCTAssertEqual(ForwardBatch.recipients(recipients, source: origin, query: " ЧАТ F ").map(\.key), ["first"])
    XCTAssertEqual(ForwardBatch.recipients(recipients, source: origin, query: "получатель").count, 2)
    let transport = ForwardTransport()
    let api = PingVela(transport: transport)
    let batch = ForwardBatch()
    batch.toggle("first")
    await batch.submit(message: try message(transient: true), source: origin, api: api) { recipients }
    batch.toggle("first")
    batch.toggle("other")
    await batch.submit(message: try message(), source: origin, api: api) { recipients }
    let keys = await transport.keys
    XCTAssertTrue(keys.isEmpty)
    XCTAssertNotNil(batch.failures["other"])
  }
}
