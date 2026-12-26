import AppKit
import PingVela
import XCTest

@testable import PingVelaMac

final class TelegramDirectTests: XCTestCase {
  func testRouteIsPerProfileAndPreservesLegacyDatabase() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let old = root.appendingPathComponent(UUID().uuidString.lowercased())
    let new = root.appendingPathComponent(UUID().uuidString.lowercased())
    XCTAssertFalse(try TelegramDesktop.usesLegacyDatabase(new))
    XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
    let db = old.appendingPathComponent("telegram/db")
    try FileManager.default.createDirectory(at: db, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: new.appendingPathComponent("database"), withIntermediateDirectories: true)
    XCTAssertTrue(try TelegramDesktop.usesLegacyDatabase(old))
    XCTAssertFalse(try TelegramDesktop.usesLegacyDatabase(new))
    try FileManager.default.removeItem(at: db)
    try Data("fixture".utf8).write(to: db)
    XCTAssertThrowsError(try TelegramDesktop.usesLegacyDatabase(old))
  }

  @MainActor func testSavedEmailChallengeCanSwitchMethodsWithoutDeletingOrReauthorizingTwice() async throws {
    let profile = Profile(id: UUID(), service: .tg, name: "fixture")
    let session = Session(profile, fresh: false)
    let direct = try GoBridgeTransport(provider: .telegram, slot: profile.id,
      client: RejectedLogin(step: "emailCode", reason: "EMAIL_CODE_INVALID"))
    session.transport = direct
    var requests = 0
    session.reauthorize = { id in
      XCTAssertEqual(id, profile.id)
      requests += 1
    }
    for _ in 0..<2 {
      session.begin()
      for _ in 0..<200 where session.busy { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertEqual(session.auth?.step, "emailCode")
      XCTAssertEqual(session.connectionState, .requiresLogin)
      session.chooseTelegramLogin()
      XCTAssertFalse(session.fresh)
      XCTAssertTrue(session.transport === direct)
      XCTAssertNil(session.auth)
      XCTAssertNil(session.error)
    }
    XCTAssertEqual(requests, 1)
    await session.stop(erase: false).value
  }

  func testAuthBridgeOnlyForwardsKnownErrors() {
    XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "auth", code: "TELEGRAM_AUTH_UNSUPPORTED").code,
      "TELEGRAM_AUTH_UNSUPPORTED")
    XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "auth", code: "other-private-text").code, "BRIDGE_ERROR")
  }

  @MainActor func testQRSupportsBothLoginFormats() throws {
    let image = try XCTUnwrap(TelegramChallengeView.qrImage("tg://login?token=fixture"))
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    XCTAssertNotNil(TelegramChallengeView.qrImage("data:image/png;base64," + png.base64EncodedString()))
    XCTAssertNil(TelegramChallengeView.qrImage("data:image/png;base64,AAAA"))
    XCTAssertNil(TelegramChallengeView.qrImage("https://example.invalid"))
    XCTAssertNil(TelegramChallengeView.qrImage("tg://login?token="))
  }

  @MainActor func testRejectedAnswersKeepTheirChallengeAndAvoidEchoingErrors() async throws {
    for (step, field, reason) in [
      ("code", "code", "PHONE_CODE_INVALID"),
      ("emailCode", "code", "EMAIL_CODE_INVALID"),
      ("password", "password", "PASSWORD_HASH_INVALID"),
      ("email", "email", "EMAIL_INVALID"),
      ("code", "code", "unknown-private-text"),
    ] {
      let profile = Profile(id: UUID(), service: .tg, name: "fixture")
      let session = Session(profile, fresh: true)
      session.transport = try GoBridgeTransport(provider: .telegram, slot: profile.id,
        client: RejectedLogin(step: step, reason: reason))
      session.submit(.answer, [field: "fixture"])
      for _ in 0..<200 where session.busy { try await Task.sleep(for: .milliseconds(10)) }
      XCTAssertFalse(session.busy)
      XCTAssertEqual(session.auth?.step, step)
      XCTAssertEqual(session.error, TelegramDesktop.loginError(reason))
      XCTAssertFalse(try XCTUnwrap(session.error).contains("private-text"))
      await session.stop(erase: false).value
    }
  }
}

private struct RejectedLogin: MobileBridgeClient {
  let step: String
  let reason: String

  func call(_ operation: String, inputJSON: String) throws -> String {
    guard operation == "auth" else { throw PingVelaError("UNEXPECTED_CALL") }
    return #"{"step":"\#(step)","error":"\#(reason)","note":"private-text"}"#
  }
  func close() {}
}
