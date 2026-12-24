import CryptoKit
import Foundation
import PingVela

/// Builds the explicit chat list exposed by the local MCP integration.
@MainActor final class AgentCatalog {
  func refresh(
    profile: UUID, api: PingVela, service: Service, send: Bool, valid: () -> Bool
  ) async throws -> [AgentGrant] {
    var offset = 0
    var chats: [Chat] = []
    var seenKeys = Set<String>()
    while true {
      guard valid() else { throw AgentFault.revoked }
      let page = try await api.chats(.init(take: 100, offset: offset))
      guard valid() else { throw AgentFault.revoked }
      let oldCount = chats.count
      for chat in page where seenKeys.insert(chat.key).inserted {
        chats.append(chat)
      }
      // A transport that ignores offsets must not make us loop without progress.
      guard page.count == 100, oldCount != chats.count else { break }
      offset += page.count
    }
    return chats.map { Self.grant(profile: profile, chat: $0, service: service, send: send) }
  }

  static func grant(profile: UUID, chat: Chat, service: Service, send: Bool) -> AgentGrant {
    let identity = Data((profile.uuidString.lowercased() + "\0" + chat.key).utf8)
    let digest = SHA256.hash(data: identity).prefix(12).map { String(format: "%02x", $0) }.joined()
    let alias = "pv_" + digest
    let negativeID = Int64(chat.id).map { $0 < 0 } ?? false
    let isGroup =
      chat.id.lowercased().hasSuffix("@g.us") || chat.key.lowercased().hasSuffix("@g.us")
      || ((service == .max || service == .tg) && negativeID)
    return AgentGrant(
      profile: profile, key: chat.key, title: chat.title, alias: alias, group: isGroup, send: send,
      unread: chat.unread)
  }
}
