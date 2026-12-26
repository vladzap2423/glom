import SwiftUI

enum ChatWidth: String, CaseIterable {
  case icons, min, max

  var title: String {
    switch self {
    case .icons: "Иконки"
    case .min: "Узкий"
    case .max: "Широкий"
    }
  }

  func points(window: CGFloat) -> CGFloat {
    switch self {
    case .icons: 80
    case .min: window < 1000 ? 286 : 310
    case .max: Swift.min(window - 76 - 420, Swift.min(480, Swift.max(360, window * 0.38)))
    }
  }

  func moved(_ step: Int) -> ChatWidth {
    let widths = Self.allCases
    return widths[Swift.max(0, Swift.min(widths.count - 1, (widths.firstIndex(of: self) ?? 1) + step))]
  }
  var next: ChatWidth { self == .max ? .icons : moved(1) }
  func dragged(_ dx: CGFloat) -> ChatWidth {
    let steps = abs(dx) < 36 ? 0 : (abs(dx) > 250 ? 2 : 1)
    return moved(dx < 0 ? -steps : steps)
  }
}

/// Measure drags in window coordinates. The divider moves while previewing
/// a stop, so its own local coordinate system cannot be used for the delta.
struct ListDivider: NSViewRepresentable {
  @Binding var mode: ChatWidth
  @Binding var preview: ChatWidth?

  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ view: Handle, context: Context) {
    view.mode = mode
    view.preview = { preview = $0 }
    view.commit = { mode = $0; preview = nil }
    view.setAccessibilityValue(mode.title)
  }

  final class Handle: NSView {
    var mode: ChatWidth = .min
    var preview: (ChatWidth?) -> Void = { _ in }
    var commit: (ChatWidth) -> Void = { _ in }
    private var start: (x: CGFloat, width: ChatWidth)?
    private var hover = false
    private var area: NSTrackingArea?
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let area { removeTrackingArea(area) }
      let track = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                 owner: self, userInfo: nil)
      addTrackingArea(track)
      area = track
    }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      toolTip = "Нажмите, потяните или используйте стрелки для изменения ширины"
      setAccessibilityElement(true)
      setAccessibilityRole(.splitter)
      setAccessibilityLabel("Ширина списка чатов")
    }
    override func accessibilityPerformPress() -> Bool { commit(mode.next); return true }
    override func accessibilityPerformIncrement() -> Bool { commit(mode.moved(1)); return true }
    override func accessibilityPerformDecrement() -> Bool { commit(mode.moved(-1)); return true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
      window?.makeFirstResponder(self)
      start = (event.locationInWindow.x, mode)
    }
    override func mouseDragged(with event: NSEvent) {
      if let start { preview(start.width.dragged(event.locationInWindow.x - start.x)) }
    }
    override func mouseUp(with event: NSEvent) {
      guard let start else { return }
      self.start = nil
      let dx = event.locationInWindow.x - start.x
      commit(abs(dx) < 5 ? start.width.next : start.width.dragged(dx))
    }
    override func keyDown(with event: NSEvent) {
      switch event.keyCode {
      case 123: commit(mode.moved(-1))
      case 124: commit(mode.moved(1))
      case 115: commit(.icons)
      case 119: commit(.max)
      case 36, 49, 76: commit(mode.next)
      case 53: start = nil; preview(nil)
      default: super.keyDown(with: event)
      }
    }
    override func draw(_ dirtyRect: NSRect) {
      NSColor.separatorColor.setFill()
      NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
      let active = hover || window?.firstResponder === self
      (active ? NSColor(Color.sea) : NSColor.secondaryLabelColor.withAlphaComponent(0.35)).setFill()
      NSBezierPath(roundedRect: NSRect(x: bounds.midX - 1.5, y: bounds.midY - 18, width: 3, height: 36),
                   xRadius: 1.5, yRadius: 1.5).fill()
    }
  }
}

enum BubbleTint: String, CaseIterable {
  case standard = "Стандартный", mint = "Мятный", blue = "Синий", violet = "Сиреневый",
       rose = "Розовый", amber = "Янтарный", graphite = "Графитовый"

  func color(mine: Bool, dark: Bool, amoled: Bool) -> Color {
    if self == .standard {
      if amoled { return mine ? Color(rgb: 0x103631) : Color(rgb: 0x181818) }
      return mine ? Color(rgb: dark ? 0x134a46 : 0xcdf1e7) : Harbor.surface
    }
    let pair: (UInt32, UInt32)
    switch self {
    case .mint: pair = (0xd1f4e3, 0x124037)
    case .blue: pair = (0xd9eaff, 0x193957)
    case .violet: pair = (0xe9e1ff, 0x392d59)
    case .rose: pair = (0xf9dfeb, 0x51263a)
    case .amber: pair = (0xffebce, 0x503820)
    default: pair = (0xe4e8ec, 0x282f38)
    }
    return Color(rgb: dark ? pair.1 : pair.0)
  }
}

extension Color {
  init(rgb: UInt32) {
    self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
  }
}

struct AppearanceSettings: View {
  @AppStorage("theme") private var theme = 0
  @AppStorage("chatWidth") private var width = ChatWidth.min
  @AppStorage("showSoundings") private var soundings = true
  @AppStorage("compactChats") private var compact = false
  @AppStorage("messageScale") private var scale = 100
  @AppStorage("incomingColor") private var incoming = BubbleTint.standard
  @AppStorage("outgoingColor") private var outgoing = BubbleTint.standard
  @AppStorage("outlineColor") private var outline = 0xb36aff
  @AppStorage("outlineGlow") private var glow = true
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Form {
      Section("Оформление") {
        Picker("Тема", selection: $theme) {
          Text("Системная").tag(0)
          Text("Светлая").tag(1)
          Text("Тёмная").tag(2)
          Text("AMOLED").tag(3)
        }.pickerStyle(.segmented)
        Picker("Список чатов", selection: $width) {
          ForEach(ChatWidth.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented)
        Toggle("Контуры морских глубин на фоне", isOn: $soundings)
        Toggle("Компактные строки", isOn: $compact)
        Picker("Размер текста", selection: $scale) {
          ForEach([90, 100, 110, 120], id: \.self) { Text("\($0) %").tag($0) }
        }.pickerStyle(.segmented)
      }
      Section("Аккаунты и папки") {
        LabeledContent("Цвет контура") {
          HStack(spacing: 9) {
            ForEach([0xb36aff, 0x689cff, 0x44e2ff, 0x35e4af, 0xffca61, 0xff71ae, 0xe1fbfa], id: \.self) { rgb in
              let label = [0xb36aff:"Фиолетовый", 0x689cff:"Синий", 0x44e2ff:"Голубой",
                0x35e4af:"Мятный", 0xffca61:"Янтарный", 0xff71ae:"Розовый", 0xe1fbfa:"Белый"][rgb] ?? ""
              Button { outline = rgb } label: {
                Circle().fill(Color(rgb: UInt32(rgb))).frame(width: 21, height: 21)
                  .overlay { if outline == rgb { Image(systemName: "checkmark").bold().foregroundStyle(.black) } }
              }.buttonStyle(.plain).help(label).accessibilityLabel(label)
                .accessibilityAddTraits(outline == rgb ? .isSelected : [])
            }
          }
        }
        Toggle("Свечение контура", isOn: $glow)
      }
      Section("Цвет сообщений") {
        palette("Входящие", selection: $incoming, mine: false)
        palette("Исходящие", selection: $outgoing, mine: true)
      }
    }.formStyle(.grouped)
  }

  private func palette(_ title: String, selection: Binding<BubbleTint>, mine: Bool) -> some View {
    LabeledContent(title) {
      HStack(spacing: 9) {
        ForEach(BubbleTint.allCases, id: \.self) { tint in
          Button { selection.wrappedValue = tint } label: {
            Circle().fill(tint.color(mine: mine, dark: scheme == .dark, amoled: theme == 3))
              .frame(width: 22, height: 22).overlay(Circle().stroke(.secondary.opacity(0.4)))
              .overlay { if selection.wrappedValue == tint { Image(systemName: "checkmark").bold() } }
          }.buttonStyle(.plain).help(tint.rawValue).accessibilityLabel(title + " · " + tint.rawValue)
            .accessibilityAddTraits(selection.wrappedValue == tint ? .isSelected : [])
        }
      }
    }
  }
}
