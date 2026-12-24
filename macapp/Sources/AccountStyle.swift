import SwiftUI

enum AccountTint: String, CaseIterable {
  case ocean, coral, violet, green, sky, rose, amber, slate

  private var palette: (name: String, start: UInt32, end: UInt32, light: UInt32, dark: UInt32) {
    switch self {
    case .ocean: return ("Синий", 0x20BEFF, 0x5236EB, 0x274FC6, 0x92B8FF)
    case .coral: return ("Коралловый", 0xFF9464, 0xDF3947, 0xB93621, 0xFFA38A)
    case .violet: return ("Фиолетовый", 0xB581FF, 0x7028D1, 0x7135B9, 0xC4A0FF)
    case .green: return ("Зелёный", 0x29D975, 0x008B54, 0x087447, 0x64DFA4)
    case .sky: return ("Голубой", 0x46C8F5, 0x007DC4, 0x026690, 0x69D0F9)
    case .rose: return ("Розовый", 0xFA7BAB, 0xCB207A, 0xAD2362, 0xFF99C7)
    case .amber: return ("Янтарный", 0xFFC44C, 0xD77800, 0x935200, 0xF9BF57)
    case .slate: return ("Графитовый", 0x889AB3, 0x364561, 0x42536F, 0xBDCADF)
    }
  }

  private func color(_ rgb: UInt32) -> Color {
    Color(
      red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
  var name: String { palette.name }
  var gradient: LinearGradient {
    LinearGradient(
      colors: [color(palette.start), color(palette.end)], startPoint: .topLeading,
      endPoint: .bottomTrailing)
  }
  func ink(_ scheme: ColorScheme) -> Color { color(scheme == .dark ? palette.dark : palette.light) }

  static func primary(_ service: Service) -> Self {
    switch service {
    case .max: return .ocean
    case .wa: return .green
    case .tg: return .sky
    }
  }
  static func next(_ service: Service, among profiles: [Profile]) -> Self {
    let used = profiles.filter { $0.service == service }.compactMap {
      $0.tintID.flatMap(Self.init(rawValue:))
    }
    let candidates = [primary(service), .coral, .violet, .amber, .rose, .slate] + allCases
    return candidates.first { !used.contains($0) } ?? allCases[used.count % allCases.count]
  }
}

extension Profile {
  var tint: AccountTint { tintID.flatMap(AccountTint.init(rawValue:)) ?? .primary(service) }

  static func assigningColors(_ profiles: [Self]) -> [Self] {
    var result = profiles
    for i in result.indices where result[i].tintID.flatMap(AccountTint.init(rawValue:)) == nil {
      let tint = AccountTint.next(result[i].service, among: result)
      result[i].tintID = tint.rawValue
    }
    return result
  }

  // Legacy auto-names were the service followed by a counter. Leave stored names
  // intact and always respect an explicit rename, including a numeric one.
  var displayTitle: String {
    let prefix = service.rawValue + " "
    guard userNamed != true, name.hasPrefix(prefix),
      let n = Int(name.dropFirst(prefix.count)), (1...99).contains(n),
      name == prefix + String(n) else { return name }
    return service.rawValue
  }

  var sourceLabel: String {
    let source = service.rawValue
    let title = displayTitle
    return title == source || title.hasPrefix(source + " ") ? title : source + " · " + title
  }

  func tooltip(phone: String?) -> String {
    guard let phone else { return sourceLabel + " · " + tint.name }
    return sourceLabel + " · " + AccountNumber.formatted(phone)
  }

  func attribution(phone: String?, multiple: Bool) -> String {
    guard multiple else { return sourceLabel }
    guard let phone else { return displayTitle == service.rawValue ? tooltip(phone: nil) : sourceLabel }
    return sourceLabel + " · •• " + phone.suffix(4)
  }
}

struct Mark: View {
  let service: Service
  let size: CGFloat
  let tint: AccountTint

  init(service: Service, size: CGFloat = 26) {
    self.service = service
    self.size = size
    self.tint = .primary(service)
  }

  init(profile: Profile, size: CGFloat = 26) {
    self.service = profile.service
    self.size = size
    self.tint = profile.tint
  }

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: size * 0.30, style: .continuous).fill(tint.gradient)
      if let glyph = MessengerGlyph.image(for: service) {
        Image(nsImage: glyph).resizable().interpolation(.high).scaledToFit()
      } else {
        Text(String(service.rawValue.prefix(1))).font(.system(size: size * 0.55, weight: .bold))
          .foregroundStyle(.white)
      }
    }.frame(width: size, height: size).accessibilityLabel(service.rawValue)
  }
}

struct AccountPalette: View {
  @EnvironmentObject private var hub: Hub
  let profile: Profile
  var body: some View {
    HStack(spacing: 4) {
      ForEach(AccountTint.allCases, id: \.self) { tint in
        let selected = tint == profile.tint
        Button {
          hub.setTint(tint, for: profile.id)
        } label: {
          Circle().fill(tint.gradient).frame(width: 15, height: 15)
            .overlay {
              if selected {
                Circle().stroke(.primary.opacity(0.8), lineWidth: 1.4).frame(width: 20, height: 20)
              }
            }
            .frame(width: 23, height: 23).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tint.name)
        .accessibilityLabel("Цвет значка · " + tint.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }
}

struct AccountAttribution: View {
  @EnvironmentObject private var hub: Hub
  @Environment(\.colorScheme) private var scheme
  let profile: Profile
  var opensProfile = false

  var body: some View {
    if opensProfile && hub.unified {
      Button { hub.select(profile) } label: { label }
        .buttonStyle(.plain)
        .help("Открыть чаты этого аккаунта")
    } else {
      label
    }
  }

  private var label: some View {
    let phone = hub.session(for: profile.id)?.accountPhone
    let multiple = hub.saved.lazy.filter { $0.service == profile.service }.prefix(2).count > 1
    return HStack(spacing: 5) {
      Circle().fill(profile.tint.gradient).frame(width: 6, height: 6)
      Text(profile.attribution(phone: phone, multiple: multiple))
        .font(.caption.weight(.medium)).monospacedDigit().lineLimit(1).truncationMode(.middle)
        .foregroundStyle(profile.tint.ink(scheme))
    }.help(profile.tooltip(phone: phone))
  }
}
