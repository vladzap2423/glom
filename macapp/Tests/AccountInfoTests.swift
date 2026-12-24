import PingVela
import XCTest

@testable import PingVelaMac

private final class IdentityBridge: MobileBridgeClient, @unchecked Sendable {
  let phone: String
  private let lock = NSLock()
  private var online = true

  init(_ phone: String) { self.phone = phone }
  func disconnect() { lock.withLock { online = false } }
  func close() {}

  func call(_ operation: String, inputJSON: String) throws -> String {
    switch operation {
    case "accountPhone": return "{\"phone\":\"\(phone)\"}"
    case "chats": return "[]"
    case "status":
      let connected = lock.withLock { online }
      return """
        [{"source":"MAX","label":"test","connected":\(connected)}]
        """
    default: throw PingVelaError("TEST_UNSUPPORTED")
    }
  }
}

@MainActor final class AccountInfoTests: XCTestCase {
  private func session(_ bridge: IdentityBridge) throws -> Session {
    let profile = Profile(id: UUID(), service: .max, name: "Личный")
    let s = Session(profile, fresh: false)
    s.auth = try JSONDecoder().decode(AuthState.self, from: Data(#"{"step":"ready"}"#.utf8))
    s.transport = try GoBridgeTransport(provider: .max, slot: profile.id, client: bridge)
    return s
  }

  func testTwoProfilesAndDisconnect() async throws {
    let bridge = IdentityBridge("+12025550101")
    let first = try session(bridge)
    let second = try session(IdentityBridge("+12025550102"))
    XCTAssertEqual(first.connectionState, .checking)
    await first.reload()
    await second.reload()
    for _ in 0..<100 {
      if first.accountPhone != nil && second.accountPhone != nil { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertEqual(first.connectionState, .connected)
    XCTAssertEqual(first.accountPhone, "+12025550101")
    XCTAssertEqual(second.accountPhone, "+12025550102")
    first.profile.name = "Другое название"
    bridge.disconnect()
    await first.reload()
    XCTAssertEqual(first.connectionState, .offline)
    XCTAssertEqual(first.accountPhone, "+12025550101")
    XCTAssertEqual(second.connectionState, .connected)
    let json = String(decoding: try JSONEncoder().encode(first.profile), as: UTF8.self)
    XCTAssertFalse(json.contains("12025550101"))
    await first.stop(erase: false).value
    await second.stop(erase: false).value
  }

  func testMalformedIdentityAndWrongSlot() async throws {
    let session = try session(IdentityBridge("12025550101@lid"))
    let api = try XCTUnwrap(session.api)
    let number = try await api.accountPhone()
    XCTAssertNil(number)
    do {
      _ = try await api.scoped(to: UUID()).accountPhone()
      XCTFail("Unexpected access to another profile")
    } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("ACCOUNT_NOT_FOUND")) }
    await session.stop(erase: false).value
  }

  func testDisplayFormat() {
    XCTAssertEqual(AccountNumber.formatted("+79000000000"), "+7 900 000-00-00")
    XCTAssertEqual(AccountNumber.formatted("+12025550101"), "+12025550101")
  }
}
