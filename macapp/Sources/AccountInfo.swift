import SwiftUI

enum AccountConnection: Equatable {
  case checking, connected, offline, requiresLogin

  var label: String {
    switch self {
    case .checking: return "Проверяем подключение"
    case .connected: return "Подключено"
    case .offline: return "Нет связи"
    case .requiresLogin: return "Требуется вход"
    }
  }

  var color: Color {
    switch self {
    case .checking: return .secondary
    case .connected: return .green
    case .offline: return .orange
    case .requiresLogin: return .red
    }
  }
}

struct ConnectionDot: View {
  let state: AccountConnection
  var body: some View {
    Circle().fill(state.color).frame(width: 8, height: 8)
      .accessibilityElement().accessibilityLabel(state.label).help(state.label)
  }
}

struct AccountNumber: View {
  let number: String?
  let fallback: String

  static func formatted(_ number: String) -> String {
    guard number.hasPrefix("+7"), number.count == 12 else { return number }
    let digits = number.dropFirst(2)
    return "+7 \(digits.prefix(3)) \(digits.dropFirst(3).prefix(3))-\(digits.suffix(4).prefix(2))-\(digits.suffix(2))"
  }
  var body: some View {
    Text(verbatim: number.map(Self.formatted) ?? fallback)
      .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      .lineLimit(1).minimumScaleFactor(0.85)
      .textSelection(.enabled)
  }
}
