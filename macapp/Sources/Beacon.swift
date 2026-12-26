import CryptoKit
import Foundation
import PingVela

/// A follow-up belongs to one account and one head of a conversation.
/// No messages, names or raw provider identifiers are copied to preferences.
struct BeaconStore {
  private struct Mark: Codable {
    let head: String
    let until: Date?  // nil means dismissed for this head
  }
  private let defaults: UserDefaults
  private static let key = "beacon.followups.v1"
  private var marks: [String: Mark]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    marks = defaults.data(forKey: Self.key).flatMap {
      try? JSONDecoder().decode([String: Mark].self, from: $0)
    } ?? [:]
  }

  private func head(_ row: UnifiedChat) -> String {
    let version = row.chat.lastId.flatMap { $0.isEmpty ? nil : $0 }
      .map { "id:" + $0 } ?? "time:\(row.chat.lastTime ?? 0)"
    return Data(SHA256.hash(data: Data((row.id.notificationID + ":" + version).utf8))).base64EncodedString()
  }

  private func save() {
    if marks.isEmpty { defaults.removeObject(forKey: Self.key) }
    else if let encoded = try? JSONEncoder().encode(marks) { defaults.set(encoded, forKey: Self.key) }
  }
  mutating func remind(_ row: UnifiedChat, at date: Date) {
    marks[row.id.notificationID] = Mark(head: head(row), until: date)
    save()
  }
  mutating func dismiss(_ row: UnifiedChat) {
    marks[row.id.notificationID] = Mark(head: head(row), until: nil)
    save()
  }
  mutating func clear(_ id: UnifiedChatID) {
    if marks.removeValue(forKey: id.notificationID) != nil { save() }
  }
  mutating func forget(_ profile: UUID) {
    let prefix = UnifiedChatID.notificationPrefix(profile)
    marks = marks.filter { !$0.key.hasPrefix(prefix) }
    save()
  }

  enum State: Equatable {
    case due, update, question, unread, later(Date), dismissed, idle
    var active: Bool {
      switch self {
      case .due, .update, .question, .unread: true
      default: false
      }
    }
    var reminder: Bool {
      switch self {
      case .due, .update, .later: true
      default: false
      }
    }
    var priority: Int {
      switch self {
      case .due: 0
      case .update: 1
      case .question: 2
      default: 3
      }
    }
  }

  func state(_ row: UnifiedChat, now: Date) -> State {
    if !marks.isEmpty, let mark = marks[row.id.notificationID] {
      if mark.head == head(row) {
        guard let until = mark.until else { return .dismissed }
        return until <= now ? .due : .later(until)
      }
      if mark.until != nil { return .update }
    }
    guard (row.chat.unread ?? 0) > 0 else { return .idle }
    return row.chat.preview?.contains(where: { $0 == "?" || $0 == "？" }) == true ? .question : .unread
  }

  struct Item: Identifiable {
    let row: UnifiedChat
    let state: State
    var id: UnifiedChatID { row.id }
  }
  func queue(_ rows: [UnifiedChat], now: Date) -> [Item] {
    rows.compactMap { row -> Item? in
      let value = state(row, now: now)
      return value == .idle ? nil : Item(row: row, state: value)
    }.sorted { a, b in
      if case let .later(x) = a.state, case let .later(y) = b.state, x != y { return x < y }
      if a.state.priority != b.state.priority { return a.state.priority < b.state.priority }
      return (a.row.chat.lastTime ?? 0) > (b.row.chat.lastTime ?? 0)
    }
  }
}

struct BeaconPreview {
  static func load(_ api: PingVela, key: String, after cutoff: Int64?) async throws -> [Message] {
    let messages = try await api.messages(key: key, take: 6, localOnly: true)
    try Task.checkCancellation()
    return messages.filter { $0.key == key && $0.time > (cutoff ?? Int64.min) }
      .sorted { $0.time < $1.time }
  }
}

extension Hub {
  var beaconRows: [UnifiedChat] {
    saved.flatMap { profile -> [UnifiedChat] in
      guard let session = session(for: profile.id) else { return [] }
      return session.chats.compactMap { chat -> UnifiedChat? in
        let row = UnifiedChat(profile: profile, chat: chat)
        guard !chatPreferences.isHidden(row.id) else { return nil }
        if let cutoff = chatPreferences.cutoff(row.id), (chat.lastTime ?? 0) <= cutoff { return nil }
        return row
      }
    }
  }
}
