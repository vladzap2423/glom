import SwiftUI
import PingVela

// Isolated UI smoke test. Never loads the profile index or opens a provider.
@MainActor func historyCheck(_ hub: Hub) {
  Task {
    do {
      try await Task.sleep(for: .milliseconds(500))
      guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.title == "PingVela" }) else { exit(2) }
      let profile = Profile(id: UUID(), service: .max, name: "Тест")
      let session = Session(profile, fresh: false)
      let chat = #"{"key":"fixture","id":"1","source":"MAX","account":"fixture","title":"Тест истории","hasGap":false,"unread":0,"lastId":"99","lastTime":99}"#
      session.chats = [try JSONDecoder().decode(Chat.self, from: Data(chat.utf8))]
      session.selected = "fixture"
      let rows: [[String:Any]] = (0..<100).map { i in
        ["key":"fixture","id":String(i),"time":i,"author":"Тест","body":"Строка \(i)",
         "cursor":["t":i,"row":i],"files":[],"reactions":[]]
      }
      let recent = try JSONSerialization.data(withJSONObject: Array(rows.suffix(50)))
      let older = try JSONSerialization.data(withJSONObject: Array(rows.prefix(51)))
      let api = PingVela(transport: LocalTransport { path, data in
        if path.hasSuffix("messages") {
          let input = try JSONSerialization.jsonObject(with: data) as? [String:Any]
          if let cursor = input?["before"] as? [String:Int] {
            guard cursor["row"] == 50 else { exit(5) }
            try await Task.sleep(for: .milliseconds(300))
            return older
          }
          return recent
        }
        if path.hasSuffix("raft") { return Data(#"{"text":""}"#.utf8) }
        if path.hasSuffix("markRead") || path.hasSuffix("send") { exit(6) }
        throw PingVelaError("FIXTURE")
      })
      final class Probe { var top = -1; var offset: CGFloat = 0 }
      let probe = Probe()
      hub.unified = false
      window.contentView = NSHostingView(rootView:
        Workspace(s: session, api: api).environmentObject(hub).background(Color.paper)
        .onPreferenceChange(TopMessage.self) { rows in
          if let id = rows.filter({ $0.value >= 0 }).min(by: { $0.value < $1.value })?.key {
            probe.top = Int(id) ?? -1
            probe.offset = rows[id] ?? 0
          }
        })
      try await Task.sleep(for: .milliseconds(1000))
      @MainActor func scroll(_ view: NSView) -> NSScrollView? {
        if let s = view as? NSScrollView, (s.documentView?.bounds.height ?? 0) > 1800 { return s }
        for child in view.subviews { if let found = scroll(child) { return found } }
        return nil
      }
      guard let view = window.contentView, let sv = scroll(view), let doc = sv.documentView else { exit(3) }
      let height = doc.bounds.height
      sv.contentView.scroll(to: NSPoint(x: 0, y: 300))
      sv.reflectScrolledClipView(sv.contentView)
      try await Task.sleep(for: .milliseconds(150))
      let before = probe.top
      let y = probe.offset
      session.revision += 1
      try await Task.sleep(for: .milliseconds(1300))
      let growth = doc.bounds.height - height
      print("history check", height, growth, before, probe.top, "delta", probe.offset - y)
      guard growth > height * 0.75, (50...59).contains(before), probe.top == before, abs(probe.offset - y) < 2 else { exit(4) }
      exit(0)
    } catch { exit(1) }
  }
}
