import SwiftUI
import Glom

struct CountBadge: View {
  let count: Int
  var rail = false
  static func label(_ value: Int) -> String { value > 99 ? "99+" : String(max(0, value)) }
  var body: some View {
    if count > 0 {
      Text(Self.label(count)).font(.system(size: rail ? 10 : 11, weight: .bold)).monospacedDigit()
        .foregroundStyle(.white).padding(.horizontal, 4)
        .frame(minWidth: 18, minHeight: 18)
        .background(rail ? Color(rgb: 0xd93658) : Color.sea, in: Capsule())
        .fixedSize().accessibilityLabel("Непрочитанных сообщений \(count)")
    }
  }
}

struct AccountRail: View {
  @EnvironmentObject private var hub: Hub
  @AppStorage("theme") private var theme = 0
  var body: some View {
    VStack(spacing: 16) {
      Image("GlomMark").resizable().scaledToFit().frame(width: 32, height: 34).accessibilityHidden(true)
      ScrollView {
        VStack(spacing: 9) {
          Button { hub.showUnified() } label: {
            Image(systemName: "tray.full.fill").frame(width: 42, height: 42)
              .foregroundStyle(hub.unified ? Harbor.mint : Color.white).background(Harbor.mint.opacity(hub.unified ? 0.16 : 0.06), in: .rect(cornerRadius: 13))
              .overlay { if hub.unified { RoundedRectangle(cornerRadius: 13).stroke(Harbor.mint.opacity(0.48)) } }
          }.help("Все чаты").accessibilityLabel("Все чаты")
            .accessibilityAddTraits(hub.unified ? .isSelected : [])
          BeaconShortcut()
          Divider().frame(width: 29).overlay(.white.opacity(0.13)).padding(.vertical, 1)
          ForEach(hub.saved) { profile in
            AccountStack(profile: profile)
          }
          Button { hub.add(.max) } label: {
            Image(systemName: "plus").frame(width: 40, height: 40)
              .background(.white.opacity(0.07), in: .rect(cornerRadius: 12))
          }.help("Добавить аккаунт").accessibilityLabel("Добавить аккаунт")
        }.frame(width: 76).padding(.vertical, 5)
      }.scrollIndicators(.hidden)
      AgentShortcut(access: hub.agent)
      Button { hub.openSettings() } label: { Image(systemName: "gearshape") }
        .help("Настройки").accessibilityLabel("Настройки")
    }.font(.title3).buttonStyle(.plain).foregroundStyle(.white)
      .padding(.top, 40).padding(.bottom, 20).frame(width: 76)
      .background(theme == 3 ? Color.black : Color(rgb: 0x0d2931))
  }
}

private struct AccountStack: View {
  @EnvironmentObject private var hub: Hub
  @Environment(\.accessibilityReduceMotion) private var reduced
  let profile: Profile
  private var active: Bool { !hub.unified && hub.current?.profile.id == profile.id }
  private var session: Session? { hub.session(for: profile.id) }
  private var title: String {
    profile.tooltip(phone: session?.accountPhone) + " · " + (session?.connectionState.label ?? "Нет связи")
  }
  private var chats: [Chat] {
    (session?.chats ?? []).filter { !hub.chatPreferences.isHidden(.init(profile: profile.id, key: $0.key)) }
  }
  private func total(_ rows: [Chat]) -> Int {
    rows.reduce(0) { min(999999, $0 + min(999999, max(0, $1.unread ?? 0))) }
  }
  var body: some View {
    let folders = hub.folders.folders(for: profile.id)
    let rows = chats
    let counts = [total(rows)] + folders.map { folder in
      total(rows.filter { folder.contains(.init(profile: profile.id, key: $0.key)) })
    }
    VStack(spacing: 0) {
      Button { hub.select(profile) } label: {
        Mark(profile: profile, size: 40)
          .overlay(alignment: .topTrailing) { CountBadge(count: counts[0], rail: true).offset(x: 3, y: -3) }
          .frame(width: 58, height: 52).contentShape(Rectangle())
      }.accessibilityLabel(title + " · Непрочитанных \(counts[0])").help(title)
        .accessibilityAddTraits(active && hub.folderID == nil ? .isSelected : [])
        .contextMenu {
          Button("Новая папка…") { hub.editingFolder = ChatFolder(profile: profile.id) }
            .disabled(session == nil)
          Button("Настройки аккаунтов…") { hub.openSettings(.accounts) }
        }
      // Keep the rows at their natural positions and reveal them through one moving edge.
      VStack(spacing: 0) {
        ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
          let selected = hub.folderID == folder.id
          let label = folder.name + " · Чатов \(folder.members.count)"
          Button { hub.selectFolder(folder) } label: {
            Image(systemName: folder.symbol).font(.system(size: 16, weight: .medium))
              .foregroundStyle(folder.transparent ? folder.tint.ink(.dark) : .white)
              .frame(width: 32, height: 32)
              .background { if !folder.transparent { RoundedRectangle(cornerRadius: 10).fill(folder.tint.gradient) } }
              .overlay {
                RoundedRectangle(cornerRadius: 10).stroke(
                  selected ? .white : folder.tint.ink(.dark).opacity(folder.transparent ? 0.75 : 0),
                  lineWidth: selected ? 1.8 : 1)
              }
              .overlay(alignment: .topTrailing) {
                CountBadge(count: counts[index + 1], rail: true).offset(x: 5, y: -4)
              }
              .frame(width: 52, height: 44).contentShape(Rectangle())
          }.help(label).accessibilityLabel(label + " · Непрочитанных \(counts[index + 1])")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu {
              Button("Изменить папку…") { hub.editingFolder = folder }
              Button("Новая папка…") { hub.editingFolder = ChatFolder(profile: profile.id) }
            }
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: 66)
      .modifier(FolderReveal(height: active ? CGFloat(folders.count) * 44 : 0))
      .animation(reduced ? nil : .easeInOut(duration: 0.20), value: active)
      .accessibilityHidden(!active)
      .allowsHitTesting(active)
    }.frame(width: 66).padding(.vertical, 3)
      .overlay {
        if active { StackOutline().allowsHitTesting(false).accessibilityHidden(true) }
      }
  }
}

// Relayout the stack at the interpolated height so the next messenger and
// the outline always follow the same edge, including on direction changes.
private struct FolderReveal: AnimatableModifier {
  var height: CGFloat
  var animatableData: CGFloat {
    get { height }
    set { height = newValue }
  }
  func body(content: Content) -> some View {
    content.frame(height: max(0, height), alignment: .top).clipped()
  }
}

private struct StackOutline: View {
  @AppStorage("outlineColor") private var rgb = 0xb36aff
  @AppStorage("outlineGlow") private var glow = true
  var body: some View {
    let color = Color(rgb: UInt32(clamping: rgb))
    RoundedRectangle(cornerRadius: 16, style: .continuous)
      .strokeBorder(color, lineWidth: 1.2)
      .frame(width: 54).padding(.vertical, 2)
      .shadow(color: color.opacity(glow ? 0.6 : 0), radius: 2)
      .transition(.identity)
  }
}
