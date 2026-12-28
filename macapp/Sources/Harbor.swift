import SwiftUI

enum Harbor {
  static let mint = Color(rgb: 0xc1fa45)
  static let gold = Color(rgb: 0xffc477)
  static let accent = adaptive(0x406000, 0xc1fa45)
  static let warning = adaptive(0x985100, 0xffc477)
  static let sidebar = adaptive(0xf8f8f8, 0x000000)
  static let surface = adaptive(0xffffff, 0x151515)
  static let ocean = adaptive(0xffffff, 0x000000)
  static let selected = adaptive(0xeefacd, 0x202b10)
  private static func adaptive(_ day: UInt32, _ night: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil) { style in
      NSColor(Color(rgb: style.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day))
    })
  }
}

/// Static depth contours. They stay fixed while history moves.
struct Soundings: View {
  @AppStorage("showSoundings") private var enabled = true
  @AppStorage("theme") private var theme = 0
  var body: some View {
    ZStack {
      theme == 3 ? Color.black : Harbor.ocean
      if enabled {
        Canvas { context, size in
          let w = size.width, h = size.height
          for (x, y, angle) in [(0.02, 0.13, -0.5), (1.01, 0.86, 0.45)] {
            var pad = context
            pad.translateBy(x: w * x, y: h * y)
            pad.rotate(by: .radians(angle))
            let unit = min(w, h) / 405
            pad.scaleBy(x: unit, y: unit)
            for i in 0..<18 {
              let n = CGFloat(i)
              let a = 38 + n * 9.5, b = 24 + n * 6.4
              var line = Path()
              line.move(to: CGPoint(x: -a, y: -b * 0.15))
              line.addCurve(to: CGPoint(x: a * 0.2, y: -b), control1: CGPoint(x: -a, y: -b * 1.6), control2: CGPoint(x: -a * 0.2, y: -b * 0.62))
              line.addCurve(to: CGPoint(x: a, y: 0), control1: CGPoint(x: a * 0.68, y: -b * 1.46), control2: CGPoint(x: a * 1.08, y: -b * 0.85))
              line.addCurve(to: CGPoint(x: a * 0.18, y: b), control1: CGPoint(x: a * 0.94, y: b * 0.78), control2: CGPoint(x: a * 0.72, y: b * 0.48))
              line.addCurve(to: CGPoint(x: -a, y: -b * 0.15), control1: CGPoint(x: -a * 0.42, y: b * 1.56), control2: CGPoint(x: -a, y: b * 0.96))
              pad.stroke(line, with: .color(Harbor.accent.opacity((0.092 - n * 0.004) * (theme == 3 ? 0.48 : 1))), lineWidth: 0.65)
            }
          }
        }
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
