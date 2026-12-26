import PingVela
import PingVelaDirect
import XCTest

@testable import PingVelaMac

final class Stub: MobileBridgeClient, @unchecked Sendable {
  private let lock = NSLock()
  private var steps: [String]
  init(_ steps: [String]) { self.steps = steps }
  func call(_ op: String, inputJSON: String) throws -> String {
    lock.lock()
    defer { lock.unlock() }
    guard op == "auth", !steps.isEmpty else { throw PingVelaError("STUB") }
    let input = try JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as! [String: Any]
    let command = input["op"] as! String
    let fields = input["fields"] as! [String: String]
    let state = steps.removeFirst().split(separator: ":").map(String.init)
    XCTAssertEqual(command, state[0])
    if command == "begin" { XCTAssertEqual(fields["method"], state[1]) }
    if command == "answer" { XCTAssertNotNil(fields[state[1]]) }
    if state[2] == "retry" {
      XCTAssertTrue(fields["password"] == " Пример!я🌊 ")
      return
        #"{"step":"max-password","error":"MAX_PASSWORD_INVALID","note":"Проверьте раскладку."}"#
    }
    return "{\"step\":\"" + state[2] + "\",\"pairingCode\":\"ABCD1234\"}"
  }
  func close() {}
}
@MainActor final class SessionTests: XCTestCase {
  func session(_ service: Service, _ script: [String]) throws -> Session {
    let p = Profile(id: UUID(), service: service, name: "test")
    let s = Session(p, fresh: true)
    s.transport = try GoBridgeTransport(
      provider: XCTUnwrap(service.provider), slot: p.id, client: Stub(script))
    return s
  }
  func testDetachedWhatsAppKeepsHistoryAndCannotRePairInPlace() async throws {
    let saved = try session(.wa, ["begin:restore:phone"])
    saved.fresh = false
    saved.chats = [try JSONDecoder().decode(Chat.self, from: Data(
      #"{"key":"fixture","id":"1","source":"WhatsApp","account":"a","title":"Test","hasGap":false}"#.utf8))]
    var disconnected = false
    saved.disconnected = { _ in disconnected = true }
    saved.reauthorize = { _ in XCTFail("Must preserve profile preferences") }
    saved.begin("restore")
    try await expect("phone", saved)
    XCTAssertTrue(saved.offline && saved.ready && saved.needsLink && disconnected)
    XCTAssertEqual(saved.chats.map(\.key), ["fixture"])
    for method in ["qr", "phone"] {
      saved.begin(method)
      XCTAssertFalse(saved.busy)
    }
    await saved.stop(erase: false).value
  }
  func expect(_ step: String, _ s: Session) async throws {
    for _ in 0..<200 {
      if s.auth?.step == step && !s.busy { return }
      try await Task.sleep(for: .milliseconds(15))
    }
    XCTFail("Expected " + step)
  }
  func testMAX() async throws {
    let s = try session(
      .max,
      [
        "begin:phone:max-verify", "answer:captchaToken:max-code", "answer:code:max-password",
        "answer:password:ready",
      ])
    defer { s.stop(erase: false) }
    s.begin("phone", phone: "+12025550100")
    try await expect("max-verify", s)
    s.submit(.answer, ["captchaToken": "fixture"])
    try await expect("max-code", s)
    s.submit(.answer, ["code": "fixture"])
    try await expect("max-password", s)
    s.submit(.answer, ["password": "fixture"])
    try await expect("ready", s)
    XCTAssertFalse(s.fresh)
  }
  func testPasswordRetry() async throws {
    let s = try session(
      .max, ["begin:qr:max-password", "answer:password:retry", "answer:password:ready"])
    defer { s.stop(erase: false) }
    s.begin("qr")
    try await expect("max-password", s)
    s.submit(.answer, ["password": " Пример!я🌊 "])
    try await expect("max-password", s)
    XCTAssertEqual(s.error, "Проверьте раскладку. (MAX_PASSWORD_INVALID)")
    s.submit(.answer, ["password": "fixture"])
    try await expect("ready", s)
    XCTAssertNil(s.error)
  }
  func testWhatsAppRestore() async throws {
    let saved = try session(.wa, ["begin:restore:offline"])
    saved.fresh = false
    saved.begin("restore")
    try await expect("offline", saved)
    XCTAssertTrue(saved.ready && saved.offline)
    XCTAssertNil(saved.error)
    await saved.stop(erase: false).value
    let unlinked = try session(.wa, ["begin:restore:phone"])
    unlinked.fresh = false
    unlinked.begin("restore")
    try await expect("phone", unlinked)
    XCTAssertFalse(unlinked.ready)
    XCTAssertTrue(unlinked.error?.contains("WA_UNLINKED") == true)
    await unlinked.stop(erase: false).value
  }
  func testLink() async throws {
    let s = try session(.wa, ["begin:phone:wa-link", "poll:wait:ready"])
    defer { s.stop(erase: false) }
    s.begin("phone", phone: "+12025550100")
    try await expect("wa-link", s)
    XCTAssertEqual(s.auth?.pairingCode, "ABCD1234")
    try await expect("ready", s)
  }
  func testCancelQR() async throws {
    let s = try session(.wa, ["begin:qr:qr", "begin:cancel:phone"])
    defer { s.stop(erase: false) }
    s.begin("qr")
    try await expect("qr", s)
    s.begin("cancel")
    try await expect("phone", s)
    XCTAssertTrue(s.fresh)
  }
  func testSpeechBuffer() async throws {
    let wav = try VoiceCodec.decode(VoiceCodec.encode(Data(repeating: 1, count: 96000)))
    let b = try XCTUnwrap(VoiceController.speechBuffer(wav))
    XCTAssertEqual(Int(b.frameLength) * 2, wav.count - 44)
    XCTAssertNil(VoiceController.speechBuffer(Data(repeating: 0, count: 100)))
  }
}

extension SessionTests {
  func testLiveQR() async throws {
    guard ProcessInfo.processInfo.environment["PV_LIVE_QR"] == "1" else {
      throw XCTSkip("Opt-in provider test")
    }
    for service in [Service.max, .wa] {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let p = Profile(id: UUID(), service: service, name: "test")
      let s = Session(p, fresh: true)
      s.transport = try GoBridgeTransport.openMobile(
        provider: XCTUnwrap(service.provider), directory: root, slot: p.id,
        key: Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
      s.begin("qr")
      for _ in 0..<120 {
        if s.auth?.qr != nil || s.error != nil { break }
        try await Task.sleep(for: .milliseconds(250))
      }
      let qr = s.auth?.qr ?? ""
      XCTAssertTrue(qr.hasPrefix("data:image/png;base64,") && qr.count > 500, service.rawValue)
      s.begin("cancel")
      try await expect("phone", s)
      await s.stop(erase: false).value
    }
  }
}

extension SessionTests {
  func testBackgroundMAXStartupPreservesSelection() async throws {
    let hub = Hub()
    let foreground = try session(.wa, [])
    let first = try session(.max, ["begin:phone:ready"])
    let second = try session(.max, ["begin:phone:ready"])
    first.fresh = false
    second.fresh = false
    hub.current = foreground
    let wa = try session(.wa, ["begin:restore:offline"])
    wa.fresh = false
    hub.saved = [foreground.profile, first.profile, second.profile, wa.profile]
    hub.connectSaved { $0.id == wa.profile.id ? wa : ($0.id == first.profile.id ? first : second) }
    hub.connectSaved { _ in
      XCTFail("Duplicate background session")
      return first
    }
    try await expect("ready", first)
    try await expect("ready", second)
    try await expect("offline", wa)
    XCTAssertTrue(hub.session(for: wa.profile.id) === wa)
    XCTAssertTrue(hub.current === foreground)
    XCTAssertTrue(hub.session(for: first.profile.id) === first)
    XCTAssertTrue(hub.session(for: second.profile.id) === second)
    XCTAssertNil(hub.session(for: foreground.profile.id))
    await hub.shutdown()
    await foreground.stop(erase: false).value
  }
}
