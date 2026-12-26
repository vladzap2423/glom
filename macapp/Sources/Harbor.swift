import SwiftUI

enum Harbor {
  static let mint = Color(rgb: 0x6ce1ce)
  static let gold = Color(rgb: 0xffc477)
  static let accent = adaptive(0x086859, 0x71dfcd)
  static let warning = adaptive(0x985100, 0xffc477)
  static let sidebar = adaptive(0xf8fafb, 0x151e26)
  static let surface = adaptive(0xffffff, 0x1e2b35)
  static let ocean = adaptive(0xe9f0f3, 0x0d161e)
  static let selected = adaptive(0xd8eeeb, 0x1d3c40)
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

/// Drawn at native resolution in the empty state and follow-up panel.
struct BeaconCoast: View {
  var body: some View {
    Canvas { canvas, size in
      let s = size.height / 100
      canvas.translateBy(x: size.width - 275 * s, y: 0)
      canvas.scaleBy(x: s, y: s)
      func land(_ points: [(Double,Double)], _ color: Color) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        canvas.fill(path, with: .color(color))
      }
      let light = Harbor.gold
      canvas.fill(Path(ellipseIn: CGRect(x: 177,y: 11,width: 58,height: 58)), with: .color(light))
      land([(40,81),(107,54),(124,58),(160,43),(222,68),(256,53),(280,63),(280,104),(45,104)], Color(rgb: 0x3c8786))
      land([(128,66),(215,52),(228,53),(274,36),(278,72)], Color(rgb: 0x24656a))
      land([(0,71),(280,66),(280,101),(0,101)], Color(rgb: 0x287a7c))
      for i in 0..<19 {
        let x = 26 + (i*37) % 204, y = 73 + (i*13) % 26
        canvas.fill(Path(CGRect(x: Double(x), y: Double(y), width: Double(6 + i % 7 * 4), height: 0.8)), with: .color(i % 3 == 0 ? light.opacity(0.7) : .white.opacity(0.32)))
      }
      land([(140,102),(158,88),(177,85),(196,70),(216,66),(232,58),(254,62),(288,54),(288,105)], Color(rgb: 0x0a313f))
      land([(210,67),(215,36),(223,36),(227,66)], Color(rgb: 0xfff0cc))
      land([(220,36),(223,36),(227,66),(222,66)], Color(rgb: 0xe9a062))
      land([(212,46),(224,44),(225,51),(211,53)], Color(rgb: 0xe5643e))
      land([(212,37),(212,35),(226,35),(226,37)], Color(rgb: 0x102f37))
      land([(215,35),(215,28),(223,28),(223,35)], Color.white)
      land([(212,29),(219,23),(226,29)], Color(rgb: 0xda5533))
      land([(214,32),(25,23),(31,54)], Color(rgb: 0xffdf96).opacity(0.32))
    }
    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.1), .init(color: .white, location: 0.54),
                                .init(color: .white, location: 0.9), .init(color: .clear, location: 1)],
                         startPoint: .leading, endPoint: .trailing))
    .clipped().allowsHitTesting(false).accessibilityHidden(true)
  }
}
