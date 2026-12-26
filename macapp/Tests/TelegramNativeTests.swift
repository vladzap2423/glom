import Foundation
import PingVela
import PingVelaDirect
import XCTest

@testable import PingVelaMac

final class TelegramNativeTests: XCTestCase {
  // Explicit local path only. This probe cannot request a code, scan a QR or sign in.
  func testBundledTDLibReopensAtPhonePrompt() async throws {
    guard ProcessInfo.processInfo.environment["PV_CHECK_BUNDLED_TDLIB"] == "1" else {
      throw XCTSkip("Opt-in TDLib startup with a temporary database")
    }
    let framework = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Applications/PingVela.app/Contents/Frameworks/libtdjson.dylib")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = UUID()
    let key = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
    for _ in 0..<2 {
      let direct = try GoBridgeTransport.openTelegram(directory: root, slot: id, key: key,
        library: framework, apiID: 1, apiHash: String(repeating: "a", count: 32))
      defer { try? direct.close() }
      let api = PingVela(transport: direct).scoped(to: id)
      var state = try await api.auth(account: id, op: .begin)
      for _ in 0..<50 where state.step == "connecting" {
        try await Task.sleep(for: .milliseconds(100))
        state = try await api.auth(account: id, op: .poll)
      }
      XCTAssertEqual(state.step, "phone")
      XCTAssertNil(state.error)
      XCTAssertNil(state.qr)
      let jobs = try await direct.listTransfers()
      XCTAssertTrue(jobs.isEmpty)
    }
  }
}
