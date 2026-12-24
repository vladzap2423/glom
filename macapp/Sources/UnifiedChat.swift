import Foundation
import PingVela

/// Chat keys are only unique within an account.
struct UnifiedChatID: Hashable {
  let profile: UUID
  let key: String
}

struct UnifiedChat: Identifiable {
  let profile: Profile
  let chat: Chat
  var id: UnifiedChatID { UnifiedChatID(profile: profile.id, key: chat.key) }

  @MainActor static func sorted(_ sessions: [Session]) -> [UnifiedChat] {
    sessions.flatMap { session in
      session.chats.map { UnifiedChat(profile: session.profile, chat: $0) }
    }.sorted {
      switch ($0.chat.lastTime, $1.chat.lastTime) {
      case let (a?, b?) where a != b: return a > b
      case (_?, nil): return true
      case (nil, _?): return false
      default:
        if $0.profile.id != $1.profile.id {
          return $0.profile.id.uuidString < $1.profile.id.uuidString
        }
        return $0.chat.key < $1.chat.key
      }
    }
  }
}
