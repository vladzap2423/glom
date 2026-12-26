import AppKit
import CryptoKit
import Foundation
import ImageIO
import PingVela

/// Account-scoped encrypted thumbnail cache. Disk entries are disposable, bounded and opaque.
@MainActor
final class AvatarCache {
  static let shared = AvatarCache(
    root: Local.root,
    keyForProfile: { id in
      try Local.keys().load(id)
    })

  private struct Key: Hashable {
    let profile: UUID
    let chat: String
  }
  private struct Entry {
    let image: NSImage?
    let updated: Date
    let cost: Int
  }
  private struct Flight {
    let id: UUID
    let task: Task<NSImage?, Never>
  }
  private struct DiskEntry: Codable {
    let updated: Date
    let png: Data
  }

  private let root: URL
  private let keyForProfile: @Sendable (UUID) throws -> Data?
  let refreshAfter: TimeInterval
  nonisolated private static let diskEntryLimit = 160
  private var entries: [Key: Entry] = [:]
  private var flights: [Key: Flight] = [:]
  private var recency: [Key] = []
  private var totalCost = 0
  private let maxEntries = 160
  private let maxCost = 48 * 1024 * 1024
  private let negativeTTL: TimeInterval = 30
  private var profileKeyCache: [UUID: Data] = [:]
  private var keyRetry = [UUID: Date]()
  private var writes = [Key: Task<Void, Never>]()
  private var generations = [UUID: Int]()
  private var keyFlights: [UUID: (id: UUID, task: Task<Data?, Never>)] = [:]
  private var activeDiskOperations: [UUID: Int] = [:]

  init(
    root: URL, refreshAfter: TimeInterval = 5 * 60,
    keyForProfile: @escaping @Sendable (UUID) throws -> Data?
  ) {
    self.root = root
    self.refreshAfter = refreshAfter
    self.keyForProfile = keyForProfile
  }

  /// Memory-only access for SwiftUI body. Never performs filesystem or Keychain work.
  func cached(profile: UUID, key: String) -> NSImage? {
    let id = Key(profile: profile, chat: key)
    guard let entry = entries[id] else { return nil }
    touch(id)
    return entry.image
  }

  /// Loads memory/disk data, returning local content without waiting for the network.
  func local(profile: UUID, key: String) async -> NSImage? {
    let id = Key(profile: profile, chat: key)
    if let entry = entries[id] {
      touch(id)
      return entry.image
    }
    let epoch = generations[profile, default: 0]
    guard let disk = await readDisk(id), generations[profile, default: 0] == epoch else {
      return nil
    }
    if let current = entries[id] { return current.image }
    put(id, image: disk.0, updated: disk.1)
    return disk.0
  }

  /// Fetches a current provider thumbnail. Concurrent requests share one call.
  /// A failed refresh keeps any good cached image and applies a brief retry backoff.
  func refresh(profile: UUID, key: String, api: PingVela) async -> NSImage? {
    let id = Key(profile: profile, chat: key)
    let epoch = generations[profile, default: 0]
    _ = await local(profile: profile, key: key)
    guard generations[profile, default: 0] == epoch, !Task.isCancelled else { return nil }
    if let entry = entries[id], Date().timeIntervalSince(entry.updated) < refreshAfter {
      return entry.image
    }
    if let flight = flights[id] { return await flight.task.value ?? entries[id]?.image }
    let flightID = UUID()
    let task = Task<NSImage?, Never> {
      guard !Task.isCancelled, let cg = await Self.thumbnail(key: key, api: api), !Task.isCancelled
      else { return nil }
      return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    flights[id] = Flight(id: flightID, task: task)
    activeDiskOperations[id.profile, default: 0] += 1
    let result = await task.value
    guard flights[id]?.id == flightID else {
      finishDiskOperation(id.profile)
      return entries[id]?.image
    }
    flights[id] = nil
    if let result {
      let updated = Date()
      put(id, image: result, updated: updated)
      await writeDisk(id, image: result, updated: updated)
      finishDiskOperation(id.profile)
      return result
    }
    // Keep an old thumbnail; store failures briefly only for chats with no good image.
    if let current = entries[id], current.image != nil {
      put(id, image: current.image, updated: Date())
      finishDiskOperation(id.profile)
      return current.image
    }
    put(id, image: nil, updated: Date().addingTimeInterval(-(refreshAfter - negativeTTL)))
    finishDiskOperation(id.profile)
    return nil
  }

  /// Bytes occupied by recognized encrypted avatar and media files, excluding unrelated account data.
  func diskSizeBytes() async -> Int64 {
    let root = self.root
    return await Task.detached(priority: .utility) { CacheMaintenance.sizeBytes(root: root) }.value
  }

  /// Removes eligible thumbnails and media cache entries. Automatic calls respect the toggle;
  /// manual calls always run. Profiles with active avatar work are left untouched.
  func cleanup(policy: CachePolicy = .default, automatic: Bool = false) async -> CacheCleanupResult {
    if automatic && !policy.automaticEnabled {
      let size = await diskSizeBytes()
      return CacheCleanupResult(bytesBefore: size, bytesAfter: size, filesRemoved: 0)
    }
    let root = self.root
    let protected = Set(activeDiskOperations.compactMap { $0.value > 0 ? $0.key : nil })
    return await Task.detached(priority: .utility) {
      CacheMaintenance.cleanup(
        root: root, policy: policy, protectedProfiles: protected, automatic: automatic)
    }.value
  }

  /// Call once during app startup to apply the persisted automatic-cleanup policy.
  func cleanupAtStartup() async -> CacheCleanupResult {
    await cleanup(policy: .saved, automatic: true)
  }

  /// Convenience retained for callers/tests that want local-first behavior in one call.
  func image(profile: UUID, key: String, api: PingVela) async -> NSImage? {
    if let localImage = await local(profile: profile, key: key) {
      if let entry = entries[Key(profile: profile, chat: key)],
        Date().timeIntervalSince(entry.updated) >= refreshAfter
      {
        Task { @MainActor [weak self] in
          _ = await self?.refresh(profile: profile, key: key, api: api)
        }
      }
      return localImage
    }
    return await refresh(profile: profile, key: key, api: api)
  }

  func delay(profile: UUID, key: String) -> TimeInterval {
    guard let entry = entries[Key(profile: profile, chat: key)] else { return negativeTTL }
    return max(1, min(refreshAfter, refreshAfter - Date().timeIntervalSince(entry.updated)))
  }

  @discardableResult func remove(profile: UUID) -> Task<Void, Never> {
    generations[profile, default: 0] += 1
    for key in entries.keys where key.profile == profile { removeEntry(key) }
    for key in flights.keys where key.profile == profile {
      flights[key]?.task.cancel()
      flights[key] = nil
    }
    keyFlights[profile]?.task.cancel()
    keyFlights[profile] = nil
    profileKeyCache[profile] = nil
    keyRetry[profile] = nil
    let pending = writes.filter { $0.key.profile == profile }.map(\.value)
    return Task { for task in pending { await task.value } }
  }

  private func profileKey(_ profile: UUID) async -> Data? {
    if let cached = profileKeyCache[profile] { return cached }
    if let deadline = keyRetry[profile], deadline > Date() { return nil }
    let flightID: UUID
    let task: Task<Data?, Never>
    if let active = keyFlights[profile] {
      flightID = active.id
      task = active.task
    } else {
      let provider = keyForProfile
      let created = Task.detached(priority: .utility) { try? provider(profile) }
      flightID = UUID()
      keyFlights[profile] = (flightID, created)
      task = created
    }
    let result = await task.value
    guard !task.isCancelled else { return nil }
    if keyFlights[profile]?.id == flightID { keyFlights[profile] = nil }
    if let result, result.count >= 32 {
      profileKeyCache[profile] = result
      return result
    }
    keyRetry[profile] = Date().addingTimeInterval(30)
    return nil
  }

  nonisolated private static func thumbnail(key: String, api: PingVela) async -> CGImage? {
    guard !Task.isCancelled, let payload = try? await api.avatar(key: key), !Task.isCancelled,
      let data = payload.data, let source = CGImageSourceCreateWithData(data as CFData, nil)
    else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 128,
        kCGImageSourceShouldCacheImmediately: true,
      ] as CFDictionary)
  }

  nonisolated private static func diskURL(_ key: Key, root: URL, namingKey: SymmetricKey) -> URL {
    let code = HMAC<SHA256>.authenticationCode(for: Data(key.chat.utf8), using: namingKey)
    let name = code.map { String(format: "%02x", $0) }.joined()
    return root.appendingPathComponent(key.profile.uuidString.lowercased(), isDirectory: true)
      .appendingPathComponent("avatars", isDirectory: true).appendingPathComponent(name + ".sealed")
  }

  nonisolated private static func derivedKeys(_ profile: UUID, keyData data: Data?) -> (
    SymmetricKey, SymmetricKey
  )? {
    guard let data, data.count >= 32 else { return nil }
    let base = SymmetricKey(data: data)
    let salt = Data(profile.uuidString.lowercased().utf8)
    return (
      HKDF<SHA256>.deriveKey(
        inputKeyMaterial: base, salt: salt, info: Data("PingVela avatar encryption v1".utf8),
        outputByteCount: 32),
      HKDF<SHA256>.deriveKey(
        inputKeyMaterial: base, salt: salt, info: Data("PingVela avatar filenames v1".utf8),
        outputByteCount: 32)
    )
  }

  private func readDisk(_ key: Key) async -> (NSImage, Date)? {
    guard let profileKey = await profileKey(key.profile) else { return nil }
    let root = self.root
    return await Task.detached(priority: .utility) {
      Self.readDiskSync(key, root: root, keyData: profileKey)
    }.value
  }

  nonisolated private static func readDiskSync(_ key: Key, root: URL, keyData: Data) -> (
    NSImage, Date
  )? {
    guard let (encryption, naming) = derivedKeys(key.profile, keyData: keyData) else { return nil }
    let url = diskURL(key, root: root, namingKey: naming)
    guard let attr = try? FileManager.default.attributesOfItem(atPath: url.path),
      attr[.type] as? FileAttributeType == .typeRegular,
      let size = attr[.size] as? NSNumber, size.intValue <= 100_000,
      let data = try? Data(contentsOf: url), let box = try? AES.GCM.SealedBox(combined: data),
      let plain = try? AES.GCM.open(box, using: encryption, authenticating: Data(key.chat.utf8)),
      let entry = try? JSONDecoder().decode(DiskEntry.self, from: plain),
      let image = NSImage(data: entry.png)
    else { return nil }
    return (image, entry.updated)
  }

  private func writeDisk(_ key: Key, image: NSImage, updated: Date) async {
    let epoch = generations[key.profile, default: 0]
    guard let profileKey = await profileKey(key.profile),
      epoch == generations[key.profile, default: 0],
      let thumbnail = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    else { return }
    let root = self.root
    let task = Task.detached(priority: .utility) {
      let rep = NSBitmapImageRep(cgImage: thumbnail)
      guard let png = rep.representation(using: .png, properties: [:]),
        let plain = try? JSONEncoder().encode(DiskEntry(updated: updated, png: png))
      else { return }
      Self.writeDiskSync(key, root: root, keyData: profileKey, plain: plain)
    }
    writes[key] = task
    await task.value
    writes[key] = nil
  }

  nonisolated private static func writeDiskSync(_ key: Key, root: URL, keyData: Data, plain: Data) {
    guard let (encryption, naming) = derivedKeys(key.profile, keyData: keyData),
      let box = try? AES.GCM.seal(plain, using: encryption, authenticating: Data(key.chat.utf8)),
      let combined = box.combined
    else { return }
    let url = diskURL(key, root: root, namingKey: naming)
    let dir = url.deletingLastPathComponent()
    do {
      try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let values = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard values.isDirectory == true, values.isSymbolicLink != true else { return }
      var directory = dir
      var flags = URLResourceValues()
      flags.isExcludedFromBackup = true
      try? directory.setResourceValues(flags)
      try combined.write(to: url, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      let files =
        (try? FileManager.default.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]))
        ?? []
      guard files.count > diskEntryLimit else { return }
      let sealed = files.filter {
        $0.pathExtension == "sealed" && $0.lastPathComponent.count == 71
          && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      }.sorted { a, b in
        let aDate =
          (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
          ?? .distantPast
        let bDate =
          (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
          ?? .distantPast
        return aDate > bDate
      }
      for old in sealed.dropFirst(diskEntryLimit) { try? FileManager.default.removeItem(at: old) }
    } catch {}
  }

  private func put(_ key: Key, image: NSImage?, updated: Date) {
    if let old = entries.removeValue(forKey: key) { totalCost -= old.cost }
    let cost = image.map { min(maxCost, max(1, Int($0.size.width * $0.size.height) * 4)) } ?? 0
    entries[key] = Entry(image: image, updated: updated, cost: cost)
    totalCost += cost
    touch(key)
    evictIfNeeded()
  }
  private func touch(_ key: Key) {
    recency.removeAll { $0 == key }
    recency.append(key)
  }
  private func removeEntry(_ key: Key) {
    if let entry = entries.removeValue(forKey: key) { totalCost -= entry.cost }
    recency.removeAll { $0 == key }
  }
  private func evictIfNeeded() {
    while entries.count > maxEntries || totalCost > maxCost {
      guard let oldest = recency.first else { break }
      removeEntry(oldest)
    }
  }

  private func finishDiskOperation(_ profile: UUID) {
    let count = activeDiskOperations[profile, default: 0] - 1
    if count > 0 { activeDiskOperations[profile] = count }
    else { activeDiskOperations[profile] = nil }
  }
}
