import PingVela
import SwiftUI

struct ReadReceipt: Equatable {
  let key: String
  let id: String

  static func target(
    chat: Chat, selected: String?, visible: String?, active: Bool, offline: Bool, searching: Bool
  ) -> Self? {
    guard active, !offline, !searching, selected == chat.key, (chat.unread ?? 0) > 0,
      let id = chat.lastId, !id.isEmpty, id == visible
    else { return nil }
    return Self(key: chat.key, id: id)
  }

  func send(using api: PingVela) async throws {
    try Task.checkCancellation()
    let result = try await api.markRead(key: key, lastId: id, remote: true)
    guard result.ok else { throw PingVelaError("READ_FAILED") }
  }
}

// LazyVStack may create offscreen rows. Only acknowledge the bottom of the
// actual last bubble when it intersects the enclosing scroll viewport.
struct VisibleTail: PreferenceKey {
  static let defaultValue: String? = nil
  static func reduce(value: inout String?, nextValue: () -> String?) {
    value = nextValue() ?? value
  }

  static func visible(height: CGFloat, viewport: CGRect?) -> Bool {
    guard let viewport, height > 0 else { return false }
    return viewport.minY < height && viewport.maxY >= height - 1
  }
}

extension ReadReceipt {
  static func failure(_ error: Error) -> String {
    let code = (error as? PingVelaError)?.code
    let reason: String
    switch code {
    case "MAX_READ_CONNECTION": reason = "Связь с MAX прервалась."
    case "MAX_READ_LIMIT": reason = "MAX временно ограничил запросы. Повторите позже."
    case "MAX_READ_REJECTED": reason = "MAX отклонил отметку прочтения."
    case "MAX_READ_ID": reason = "Не удалось определить последнее сообщение MAX."
    case "MAX_READ_RESPONSE": reason = "Не удалось разобрать подтверждение MAX."
    case "MAX_READ_STORAGE": reason = "Не удалось сохранить отметку прочтения."
    case "CHANGED_CHAT": reason = "В чате появились изменения."
    default: return "Не удалось подтвердить прочтение."
    }
    return reason + " (" + (code ?? "") + ")"
  }
}
