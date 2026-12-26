import Darwin
import Foundation

/// User-facing policy for disposable, reconstructible cache files.
struct CachePolicy: Equatable, Sendable {
  var automaticEnabled: Bool = true
  var maxAgeDays: Int = 30
  var maxSizeBytes: Int64 = 256 * 1024 * 1024

  static let `default` = CachePolicy()

  static var saved: CachePolicy {
    let defaults = UserDefaults.standard
    let age = defaults.object(forKey: "cacheMaxAgeDays") as? Int ?? 30
    let megabytes = defaults.object(forKey: "cacheMaxSizeMB") as? Int ?? 256
    let automatic = defaults.object(forKey: "cacheAutomaticCleanup") as? Bool ?? true
    return CachePolicy(
      automaticEnabled: automatic, maxAgeDays: age,
      maxSizeBytes: Int64(max(1, min(1024, megabytes))) * 1024 * 1024)
  }

  init(
    automaticEnabled: Bool = true, maxAgeDays: Int = 30,
    maxSizeBytes: Int64 = 256 * 1024 * 1024
  ) {
    self.automaticEnabled = automaticEnabled
    self.maxAgeDays = max(0, min(365, maxAgeDays))
    self.maxSizeBytes = max(1, min(1024, maxSizeBytes / (1024 * 1024))) * 1024 * 1024
  }

  func save() {
    let defaults = UserDefaults.standard
    defaults.set(automaticEnabled, forKey: "cacheAutomaticCleanup")
    defaults.set(maxAgeDays, forKey: "cacheMaxAgeDays")
    defaults.set(Int(maxSizeBytes / (1024 * 1024)), forKey: "cacheMaxSizeMB")
  }
}

struct CacheCleanupResult: Equatable, Sendable {
  let bytesBefore: Int64
  let bytesAfter: Int64
  let filesRemoved: Int
  var bytesRemoved: Int64 { max(0, bytesBefore - bytesAfter) }
}

/// Operates only on known-profile encrypted avatar and downloaded-media cache files.
/// History databases, downloads in progress, credentials, drafts, restored profiles, and
/// Telegram-managed paths are out of scope.
enum CacheMaintenance {
  private struct Stamp: Equatable {
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let seconds: Int64
    let nanoseconds: Int64

    var modified: Date {
      Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1_000_000_000)
    }
  }

  private struct File {
    let url: URL
    let stamp: Stamp
    let profile: UUID

    var size: Int64 { stamp.size }
    var modified: Date { stamp.modified }
  }

  static func sizeBytes(root: URL) -> Int64 {
    scan(root: root).reduce(0) { $0 + $1.size }
  }

  static func cleanup(
    root: URL, policy: CachePolicy, protectedProfiles: Set<UUID>, automatic: Bool,
    now: Date = Date()
  ) -> CacheCleanupResult {
    let allFiles = scan(root: root)
    let before = allFiles.reduce(Int64(0)) { $0 + $1.size }
    let files = allFiles.filter { !protectedProfiles.contains($0.profile) }
    var candidates = Set<String>()

    if automatic {
      let cutoffForPreviews = policy.maxAgeDays == 0
        ? nil : now.addingTimeInterval(-Double(policy.maxAgeDays) * 24 * 60 * 60)
      let mediaDays = min(policy.maxAgeDays == 0 ? 7 : policy.maxAgeDays, 7)
      let mediaCutoff = now.addingTimeInterval(-Double(mediaDays) * 24 * 60 * 60)
      for file in files {
        guard let cutoff = file.url.deletingLastPathComponent().lastPathComponent == "media"
          ? mediaCutoff : cutoffForPreviews, file.modified < cutoff
        else { continue }
        candidates.insert(file.url.path)
      }

      var remaining = before
      let oldestFirst = files.sorted { $0.modified < $1.modified }
      for file in oldestFirst where candidates.contains(file.url.path) {
        remaining -= file.size
      }
      for file in oldestFirst where remaining > policy.maxSizeBytes
        && !candidates.contains(file.url.path)
      {
        candidates.insert(file.url.path)
        remaining -= file.size
      }
    } else {
      candidates = Set(files.map { $0.url.path })
    }

    var removed = 0
    for file in files where candidates.contains(file.url.path) {
      guard let current = stamp(at: file.url), current == file.stamp else { continue }
      if unlink(file.url) == 0 { removed += 1 }
    }
    let after = scan(root: root).reduce(Int64(0)) { $0 + $1.size }
    return CacheCleanupResult(bytesBefore: before, bytesAfter: after, filesRemoved: removed)
  }

  private static func scan(root: URL) -> [File] {
    guard stamp(at: root) != nil, isDirectory(root) else { return [] }
    let index = root.appendingPathComponent("profiles.json")
    guard let indexStamp = stamp(at: index), isRegularFile(index), indexStamp.size <= 1_000_000,
      let data = try? Data(contentsOf: index),
      let profiles = try? JSONDecoder().decode([Profile].self, from: data)
    else { return [] }

    var result: [File] = []
    for profile in profiles {
      let slot = profile.id.uuidString.lowercased()
      let profileDir = root.appendingPathComponent(slot, isDirectory: true)
      guard stamp(at: profileDir) != nil, isDirectory(profileDir) else { continue }
      let restoredMarker = profileDir.appendingPathComponent(".restored")
      var markerInfo = stat()
      let markerMissing = lstat(restoredMarker.path, &markerInfo) != 0 && errno == ENOENT
      let mediaAllowed = profile.service == .max || profile.service == .wa
      let avatarAllowed = mediaAllowed
      guard markerMissing else { continue }

      if avatarAllowed {
        let avatars = profileDir.appendingPathComponent("avatars", isDirectory: true)
        if stamp(at: avatars) != nil && isDirectory(avatars) {
          result += files(in: avatars, profile: profile.id, mode: .avatar)
        }
      }
      if mediaAllowed {
        let media = profileDir.appendingPathComponent("media", isDirectory: true)
        if stamp(at: media) != nil && isDirectory(media) {
          result += files(in: media, profile: profile.id, mode: .media)
        }
      }
    }
    return result
  }

  private enum FileMode { case avatar, media }

  private static func files(in directory: URL, profile: UUID, mode: FileMode) -> [File] {
    guard let urls = try? FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else { return [] }
    return urls.compactMap { url in
      let name = url.lastPathComponent
      let matches = mode == .media
        ? name.count == 64 && name.allSatisfy({ $0.isHexDigit && !$0.isUppercase })
        : name.count == 71 && name.hasSuffix(".sealed")
          && name.dropLast(7).allSatisfy({ $0.isHexDigit && !$0.isUppercase })
      guard matches, let stamp = stamp(at: url), isRegularFile(url) else { return nil }
      return File(url: url, stamp: stamp, profile: profile)
    }
  }

  private static func stamp(at url: URL) -> Stamp? {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { return nil }
    return Stamp(
      device: UInt64(info.st_dev), inode: UInt64(info.st_ino), size: Int64(info.st_size),
      seconds: Int64(info.st_mtimespec.tv_sec), nanoseconds: Int64(info.st_mtimespec.tv_nsec))
  }

  private static func isRegularFile(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
  }

  private static func isDirectory(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
  }

  private static func unlink(_ url: URL) -> Int32 {
    Darwin.unlink(url.path)
  }
}
