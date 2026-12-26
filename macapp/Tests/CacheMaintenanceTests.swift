import Foundation
import XCTest

@testable import PingVelaMac

final class CacheMaintenanceTests: XCTestCase {
  private func writeCacheFile(
    root: URL, profile: UUID, directory: String, name: String, size: Int, modified: Date
  ) throws -> URL {
    let dir = root.appendingPathComponent(profile.uuidString.lowercased())
      .appendingPathComponent(directory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent(name)
    try Data(repeating: 0x5a, count: size).write(to: file)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
    return file
  }

  private func writeProfileIndex(_ profiles: [Profile], root: URL) throws {
    try JSONEncoder().encode(profiles).write(to: root.appendingPathComponent("profiles.json"))
  }

  private func mediaName(_ char: Character) -> String { String(repeating: char, count: 64) }
  private func avatarName(_ char: Character) -> String { mediaName(char) + ".sealed" }

  func testAutomaticCleanupUsesAgeAndGlobalLimitForMAXAndWhatsApp() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let max = Profile(id: UUID(), service: .max, name: "MAX")
    let wa = Profile(id: UUID(), service: .wa, name: "WhatsApp")
    try writeProfileIndex([max, wa], root: root)
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let oldMedia = try writeCacheFile(
      root: root, profile: max.id, directory: "media", name: mediaName("a"), size: 40,
      modified: now.addingTimeInterval(-8 * 24 * 60 * 60))
    let freshAvatar = try writeCacheFile(
      root: root, profile: max.id, directory: "avatars", name: avatarName("b"), size: 50,
      modified: now.addingTimeInterval(-2 * 24 * 60 * 60))
    let freshMedia = try writeCacheFile(
      root: root, profile: wa.id, directory: "media", name: mediaName("c"), size: 60,
      modified: now.addingTimeInterval(-2 * 24 * 60 * 60))

    let result = CacheMaintenance.cleanup(
      root: root, policy: CachePolicy(maxAgeDays: 30, maxSizeBytes: 1024 * 1024),
      protectedProfiles: [], automatic: true, now: now)

    XCTAssertFalse(FileManager.default.fileExists(atPath: oldMedia.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: freshAvatar.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: freshMedia.path))
    XCTAssertEqual(result.bytesBefore, 150)
    XCTAssertEqual(result.bytesAfter, 110)
    XCTAssertEqual(result.filesRemoved, 1)
  }

  func testManualCleanupRemovesAllEligibleFilesAndPreservesProtectedData() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let max = Profile(id: UUID(), service: .max, name: "MAX")
    let telegram = Profile(id: UUID(), service: .tg, name: "Telegram")
    let restored = Profile(id: UUID(), service: .wa, name: "Restored")
    let protected = Profile(id: UUID(), service: .max, name: "Busy")
    let unknown = UUID()
    try writeProfileIndex([max, telegram, restored, protected], root: root)
    let now = Date()
    let eligibleAvatar = try writeCacheFile(
      root: root, profile: max.id, directory: "avatars", name: avatarName("d"), size: 120,
      modified: now)
    let eligibleMedia = try writeCacheFile(
      root: root, profile: max.id, directory: "media", name: mediaName("e"), size: 130,
      modified: now)
    let telegramMedia = try writeCacheFile(
      root: root, profile: telegram.id, directory: "media", name: mediaName("f"), size: 140,
      modified: now)
    let restoredMedia = try writeCacheFile(
      root: root, profile: restored.id, directory: "media", name: mediaName("1"), size: 150,
      modified: now)
    let restoredRoot = root.appendingPathComponent(restored.id.uuidString.lowercased())
    try Data().write(to: restoredRoot.appendingPathComponent(".restored"))
    let protectedMedia = try writeCacheFile(
      root: root, profile: protected.id, directory: "media", name: mediaName("2"), size: 160,
      modified: now)
    let unknownMedia = try writeCacheFile(
      root: root, profile: unknown, directory: "media", name: mediaName("3"), size: 170,
      modified: now)
    let tempFile = try writeCacheFile(
      root: root, profile: max.id, directory: "media", name: ".media-pending", size: 180,
      modified: now)
    let arbitrary = root.appendingPathComponent("secret.db")
    try Data(repeating: 0, count: 190).write(to: arbitrary)

    let result = CacheMaintenance.cleanup(
      root: root, policy: .default, protectedProfiles: [protected.id], automatic: false)

    XCTAssertFalse(FileManager.default.fileExists(atPath: eligibleAvatar.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: eligibleMedia.path))
    for file in [telegramMedia, restoredMedia, protectedMedia, unknownMedia, tempFile, arbitrary] {
      XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    XCTAssertEqual(result.filesRemoved, 2)
    XCTAssertEqual(result.bytesRemoved, 250)
  }

  func testSizeCountsOnlyKnownRegularCacheFiles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let profile = Profile(id: UUID(), service: .wa, name: "WhatsApp")
    try writeProfileIndex([profile], root: root)
    _ = try writeCacheFile(
      root: root, profile: profile.id, directory: "media", name: mediaName("4"), size: 123,
      modified: Date())
    _ = try writeCacheFile(
      root: root, profile: profile.id, directory: "media", name: "other.bin", size: 77,
      modified: Date())
    let arbitrary = root.appendingPathComponent("credentials.key")
    try Data(repeating: 0, count: 99).write(to: arbitrary)

    XCTAssertEqual(CacheMaintenance.sizeBytes(root: root), 123)
  }

  func testSavedPolicyClampsHostileValues() {
    let policy = CachePolicy(maxAgeDays: Int.max, maxSizeBytes: Int64.max)
    XCTAssertEqual(policy.maxAgeDays, 365)
    XCTAssertEqual(policy.maxSizeBytes, 1024 * 1024 * 1024)
  }
}
