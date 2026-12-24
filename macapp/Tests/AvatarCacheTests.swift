import AppKit
import PingVela
import XCTest

@testable import PingVelaMac

private final class AvatarRequestCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = 0
  var value: Int { lock.withLock { stored } }
  func increment() { lock.withLock { stored += 1 } }
}

private final class KeyRequestCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = 0
  var value: Int { lock.withLock { stored } }
  func increment() { lock.withLock { stored += 1 } }
}

@MainActor final class AvatarCacheTests: XCTestCase {
  private let png =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lS8AAAAASUVORK5CYII="
  private func api(counter: AvatarRequestCounter, response: String? = nil) -> PingVela {
    let defaultResponse = "{\"base64\":\"\(png)\"}"
    return PingVela(
      transport: LocalTransport { _, _ in
        counter.increment()
        try await Task.sleep(for: .milliseconds(30))
        return Data((response ?? defaultResponse).utf8)
      })
  }
  private func cache(_ root: URL, profile: UUID, key: Data, refreshAfter: TimeInterval = -1)
    -> AvatarCache
  {
    AvatarCache(root: root, refreshAfter: refreshAfter) { $0 == profile ? key : nil }
  }

  func testEncryptedDiskCacheLoadsImmediatelyAfterRestartAndRefreshesInBackground() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = UUID()
    let accountKey = Data(repeating: 4, count: 32)
    let counter = AvatarRequestCounter()
    let first = cache(root, profile: profile, key: accountKey)
    let original = await first.image(profile: profile, key: "chat", api: api(counter: counter))
    XCTAssertNotNil(original)
    try await Task.sleep(for: .milliseconds(100))
    let urls = try FileManager.default.contentsOfDirectory(
      at: root.appendingPathComponent(profile.uuidString.lowercased()).appendingPathComponent(
        "avatars"), includingPropertiesForKeys: nil)
    XCTAssertEqual(urls.count, 1)
    XCTAssertFalse(
      String(data: try Data(contentsOf: urls[0]), encoding: .utf8)?.contains("chat") ?? false)
    first.remove(profile: profile)

    let restarted = cache(root, profile: profile, key: accountKey)
    let startCount = counter.value
    let immediate = await restarted.image(profile: profile, key: "chat", api: api(counter: counter))
    XCTAssertNotNil(immediate)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(counter.value, startCount + 1)
  }

  func testAccountKeyIsolationAndFailedRefreshPreservesThumbnail() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = UUID()
    let goodKey = Data(repeating: 1, count: 32)
    let counter = AvatarRequestCounter()
    let first = cache(root, profile: profile, key: goodKey)
    let initial = await first.image(profile: profile, key: "chat", api: api(counter: counter))
    XCTAssertNotNil(initial)
    try await Task.sleep(for: .milliseconds(100))
    first.remove(profile: profile)
    let otherAccount = cache(root, profile: profile, key: Data(repeating: 2, count: 32))
    let isolated = await otherAccount.image(
      profile: profile, key: "chat",
      api: api(counter: counter, response: "{\"base64\":\"invalid\"}"))
    XCTAssertNil(isolated)
    otherAccount.remove(profile: profile)
    let restored = cache(root, profile: profile, key: goodKey)
    let beforeFailure = counter.value
    let cached = await restored.image(
      profile: profile, key: "chat",
      api: api(counter: counter, response: "{\"base64\":\"invalid\"}"))
    XCTAssertNotNil(cached)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertNotNil(restored.cached(profile: profile, key: "chat"))
    XCTAssertEqual(counter.value, beforeFailure + 1)
  }

  func testFailedFetchReturnsNil() async {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = UUID()
    let counter = AvatarRequestCounter()
    let result = await cache(root, profile: profile, key: Data(repeating: 1, count: 32))
      .image(
        profile: profile, key: "missing",
        api: api(counter: counter, response: "{\"base64\":\"invalid\"}"))
    XCTAssertNil(result)
    XCTAssertEqual(counter.value, 1)
  }

  func testConcurrentFetchesShareOneRequestAndCacheIsAccountScoped() async {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = UUID()
    let accountKey = Data(repeating: 3, count: 32)
    let counter = AvatarRequestCounter()
    let cache = self.cache(root, profile: profile, key: accountKey)
    async let a = cache.refresh(profile: profile, key: "same-chat", api: api(counter: counter))
    async let b = cache.refresh(profile: profile, key: "same-chat", api: api(counter: counter))
    let (one, two) = await (a, b)
    XCTAssertNotNil(one)
    XCTAssertNotNil(two)
    XCTAssertEqual(counter.value, 1)
    XCTAssertNotNil(cache.cached(profile: profile, key: "same-chat"))
    XCTAssertNil(cache.cached(profile: UUID(), key: "same-chat"))
  }

  func testNegativeCacheAndProfileKeyLookupAreCoalesced() async {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = UUID()
    let accountKey = Data(repeating: 5, count: 32)
    let keyCounter = KeyRequestCounter()
    let requestCounter = AvatarRequestCounter()
    let cache = AvatarCache(root: root, refreshAfter: 30) { _ in
      keyCounter.increment()
      Thread.sleep(forTimeInterval: 0.03)
      return accountKey
    }
    let badAPI = api(counter: requestCounter, response: "{\"base64\":\"invalid\"}")
    async let first = cache.refresh(profile: profile, key: "missing", api: badAPI)
    async let second = cache.refresh(profile: profile, key: "missing", api: badAPI)
    let (a, b) = await (first, second)
    XCTAssertNil(a)
    XCTAssertNil(b)
    let again = await cache.refresh(profile: profile, key: "missing", api: badAPI)
    XCTAssertNil(again)
    XCTAssertEqual(requestCounter.value, 1)
    XCTAssertEqual(keyCounter.value, 1)
  }
}
