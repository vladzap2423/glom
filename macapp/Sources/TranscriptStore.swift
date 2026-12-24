import CryptoKit
import Foundation

/// Encrypted, per-profile storage for locally retained transcript text.
actor TranscriptStore {
  enum StoreError: Error {
    case invalidKey
    case tooLarge
    case invalidDirectory
  }

  private let directory: URL
  private let encryptionKey: SymmetricKey
  private let namingKey: SymmetricKey
  private let maxBytes = 8 * 1024 * 1024
  private let maxFiles = 128

  init(root: URL, profileID: UUID, key: Data) throws {
    guard key.count >= 32 else { throw StoreError.invalidKey }
    let profile = profileID.uuidString.lowercased()
    let salt = Data(profile.utf8)
    let input = SymmetricKey(data: key)
    encryptionKey = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: input, salt: salt, info: Data("PingVela transcript encryption v1".utf8),
      outputByteCount: 32)
    namingKey = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: input, salt: salt, info: Data("PingVela transcript filenames v1".utf8),
      outputByteCount: 32)
    var dir = root.appendingPathComponent(profile, isDirectory: true)
      .appendingPathComponent("transcripts", isDirectory: true)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let values = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink != true else {
      throw StoreError.invalidDirectory
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    var backup = URLResourceValues()
    backup.isExcludedFromBackup = true
    try dir.setResourceValues(backup)
    directory = dir
  }

  private func file(_ id: String) -> URL {
    let code = HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: namingKey)
    let name = code.map { String(format: "%02x", $0) }.joined()
    return directory.appendingPathComponent(name + ".sealed")
  }

  struct Record: Codable {
    let text: String
    let levels: [CGFloat]
  }

  func read(_ id: String) -> String? { record(id)?.text }

  func record(_ id: String) -> Record? {
    let url = file(id)
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
      attributes[.type] as? FileAttributeType == .typeRegular,
      let size = attributes[.size] as? NSNumber, size.intValue <= maxBytes + 64,
      let data = try? Data(contentsOf: url),
      let box = try? AES.GCM.SealedBox(combined: data),
      let plain = try? AES.GCM.open(box, using: encryptionKey, authenticating: Data(id.utf8))
    else { return nil }
    if plain.first == 0xFF {
      return try? JSONDecoder().decode(Record.self, from: plain.dropFirst())
    }
    return String(data: plain, encoding: .utf8).map { Record(text: $0, levels: []) }
  }

  func write(_ text: String, for id: String, levels: [CGFloat] = []) throws {
    let plain =
      levels.isEmpty
      ? Data(text.utf8)
      : try Data([0xFF]) + JSONEncoder().encode(Record(text: text, levels: levels))
    guard plain.count <= maxBytes else { throw StoreError.tooLarge }
    let box = try AES.GCM.seal(plain, using: encryptionKey, authenticating: Data(id.utf8))
    guard let combined = box.combined else { throw StoreError.invalidDirectory }
    let target = file(id)
    try combined.write(to: target, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    // Keep the most recently written files. Never remove unrelated files.
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])
    let files = urls.filter {
      $0.pathExtension == "sealed" && $0.deletingPathExtension().lastPathComponent.count == 64
        && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }.sorted {
      let a =
        (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? .distantPast
      let b =
        (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? .distantPast
      if $0 == target { return $1 != target }
      if $1 == target { return false }
      return a > b
    }
    for old in files.dropFirst(maxFiles) { try FileManager.default.removeItem(at: old) }
  }
}
