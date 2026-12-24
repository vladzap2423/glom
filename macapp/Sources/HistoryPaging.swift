import PingVela
import SwiftUI
import Foundation

enum HistoryPaging {
  static let size = 50
  static let delivery = [
    "accepted": "Принято сервисом", "delivered": "Доставлено", "read": "Прочитано",
    "delivered_some": "Доставлено части группы", "read_some": "Прочитано частью группы"
  ]

  static func merge(_ new: [Message], _ current: [Message]) -> [Message] {
    var ids = Set<String>()
    return (new + current).filter { ids.insert($0.id).inserted }.sorted {
      ($0.cursor.t, $0.cursor.row) < ($1.cursor.t, $1.cursor.row)
    }
  }

  // A layout pass, a jump to the bottom, or a prepend must not request history.
  static func approachingStart(previous: Int?, current: Int?, loading: Bool, more: Bool) -> Bool {
    guard !loading, more, let previous, let current else { return false }
    return current < previous && current < 9
  }
}


struct TopMessage: PreferenceKey {
  static let defaultValue: [String: CGFloat] = [:]
  static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
    value.merge(nextValue()) { _, new in new }
  }
}

// Geometry uses the scroll viewport's coordinates. The same row can start
// well below the top when the preceding bubble is taller than the viewport.
@MainActor final class HistoryViewport: ObservableObject {
  weak var marker: NSView?
  var positions = [String: CGFloat]()
  var first: (id: String, y: CGFloat)? {
    guard let row = positions.filter({ $0.value >= 0 }).min(by: { $0.value < $1.value })
      ?? positions.max(by: { $0.value < $1.value }) else { return nil }
    return (row.key, row.value)
  }
  func restore(_ id: String, y: CGFloat) async {
    guard let scroll = marker?.enclosingScrollView else { return }
    // LazyVStack revises its estimates as it lays out the inserted rows.
    // Correct the remainder after scrollTo, yielding to a new user gesture.
    let started = ProcessInfo.processInfo.systemUptime
    for _ in 0..<7 {
      do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
      guard scroll.verticalScroller?.isHighlighted != true else { return }
      if let event = NSApp.currentEvent, event.type == .scrollWheel, event.timestamp > started { return }
      guard let actual = positions[id] else { continue }
      let delta = actual - y
      if abs(delta) < 0.75 { continue }
      let clip = scroll.contentView
      var point = clip.bounds.origin
      point.y += scroll.documentView?.isFlipped == false ? -delta : delta
      clip.scroll(to: point)
      scroll.reflectScrolledClipView(clip)
    }
  }
}

struct HistoryMarker: NSViewRepresentable {
  let viewport: HistoryViewport
  func makeNSView(context: Context) -> NSView {
    let v = NSView()
    viewport.marker = v
    return v
  }
  func updateNSView(_ view: NSView, context: Context) {}
}
