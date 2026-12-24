import CryptoKit
import Foundation
import PingVela

// The system receives an opaque route. A WhatsApp key can contain a phone number.
extension UnifiedChatID {
  static func notificationPrefix(_ profile: UUID) -> String { "pv.msg.\(profile.uuidString)." }
  var notificationID: String {
    Self.notificationPrefix(profile)
      + SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}

/// Compare snapshots of the local store. A new chat page, edit, or unread count alone
/// must not trigger banners. Coalesce each chat to the newest incoming message.
struct NotificationFeed {
  private struct Head {
    let time: Int64
    let id: String
    var announced: Bool
  }
  private let start: Int64
  private var heads = [UnifiedChatID: Head]()
  private(set) var unread = [UnifiedChatID: Int]()
  init(start: Date = Date()) { self.start = Int64(start.timeIntervalSince1970 * 1000) }

  struct Delta {
    var candidates = [Chat]()
    var cleared = Set<UnifiedChatID>()
  }
  mutating func update(
    profile: UUID, chats: [Chat], complete: Bool, live: Bool, now: Date = Date()
  ) -> Delta {
    let stamp = Int64(now.timeIntervalSince1970 * 1000)
    var result = Delta()
    var seen = Set<UnifiedChatID>()
    for chat in chats {
      let key = UnifiedChatID(profile: profile, key: chat.key)
      guard seen.insert(key).inserted else { continue }
      let count = max(0, chat.unread ?? 0)
      if count == 0 {
        if unread.removeValue(forKey: key) != nil { result.cleared.insert(key) }
      } else {
        unread[key] = count
      }
      guard let time = chat.lastTime, let id = chat.lastId, !id.isEmpty else { continue }
      let previous = heads[key]
      // Older local history can move the apparent head backwards after a delete.
      guard time >= (previous?.time ?? 0), time <= stamp + 60_000 else { continue }
      if previous?.id == id && previous?.announced == true { continue }
      let recent = time >= start && time >= stamp - 120_000
      // An unread count can arrive one change after the actual message.
      heads[key] = Head(time: time, id: id, announced: count > 0 || !live || !recent)
      if live && recent && count > 0 { result.candidates.append(chat) }
    }
    if complete {
      for key in unread.keys where key.profile == profile && !seen.contains(key) {
        unread[key] = nil
        result.cleared.insert(key)
      }
    }
    return result
  }

  func current(_ key: UnifiedChatID, head: String) -> Bool {
    unread[key] != nil && heads[key]?.id == head
  }
  mutating func remove(_ chat: UnifiedChatID) {
    heads[chat] = nil
    unread[chat] = nil
  }
  mutating func remove(_ profile: UUID) {
    heads = heads.filter { $0.key.profile != profile }
    unread = unread.filter { $0.key.profile != profile }
  }

  static func incoming(_ messages: [Message], for chat: Chat) -> Message? {
    guard let message = messages.first(where: { $0.key == chat.key && $0.id == chat.lastId }),
      message.author != "Вы", message.time == chat.lastTime
    else { return nil }
    return message
  }

  static func body(_ message: Message, title: String, preview: Bool) -> String {
    guard preview, !message.files.contains(where: { $0.transient == true }) else {
      return "Новое сообщение"
    }
    let attachment: String
    switch message.files.first?.kind {
    case .photo: attachment = "Фото"
    case .voice: attachment = "Голосовое сообщение"
    case .audio: attachment = "Аудио"
    case .video: attachment = "Видео"
    case .sticker: attachment = "Стикер"
    case .document: attachment = "Документ"
    case nil: attachment = "Новое сообщение"
    }
    let text = clean(message.body, limit: 180)
    let name = clean(message.author, limit: 48)
    let prefix = name.isEmpty || name == title || name.contains("@lid") ? "" : name + " · "
    return clean(
      prefix + (text.isEmpty || text == "[\(attachment)]" ? attachment : text), limit: 180)
  }

  static func clean(_ string: String, limit: Int) -> String {
    let line = string.prefix(limit + 1).split(whereSeparator: { $0.isWhitespace }).joined(
      separator: " ")
    return line.count <= limit ? line : String(line.prefix(limit - 1)) + "…"
  }
}
