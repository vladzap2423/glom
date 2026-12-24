import XCTest

@testable import PingVelaMac

final class TranscriptStoreTests: XCTestCase {
  func testEncryptedRoundTripAndIsolation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = UUID()
    let key = Data(repeating: 42, count: 32)
    let store = try TranscriptStore(root: root, profileID: profile, key: key)
    try await store.write("private fixture", for: "contact/one")
    let result = await store.read("contact/one")
    XCTAssertEqual(result, "private fixture")
    let dir = root.appendingPathComponent(profile.uuidString.lowercased()).appendingPathComponent(
      "transcripts")
    let files = try FileManager.default.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: nil)
    XCTAssertEqual(files.count, 1)
    XCTAssertFalse(files[0].lastPathComponent.contains("contact"))
    XCTAssertNil(
      String(data: try Data(contentsOf: files[0]), encoding: .utf8)?.range(of: "private fixture"))
    let other = try TranscriptStore(root: root, profileID: UUID(), key: key)
    let isolated = await other.read("contact/one")
    XCTAssertNil(isolated)
    let wrongKey = try TranscriptStore(
      root: root, profileID: profile, key: Data(repeating: 7, count: 32))
    let inaccessible = await wrongKey.read("contact/one")
    XCTAssertNil(inaccessible)
    try Data(repeating: 0, count: 40).write(to: files[0])
    let corrupt = await store.read("contact/one")
    XCTAssertNil(corrupt)
  }

  func testRejectsOversizeAndShortKey() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    XCTAssertThrowsError(try TranscriptStore(root: root, profileID: UUID(), key: Data()))
    let store = try TranscriptStore(
      root: root, profileID: UUID(), key: Data(repeating: 1, count: 32))
    do {
      try await store.write(String(repeating: "a", count: 8 * 1024 * 1024 + 1), for: "id")
      XCTFail("Expected size limit")
    } catch TranscriptStore.StoreError.tooLarge {}
  }
}
