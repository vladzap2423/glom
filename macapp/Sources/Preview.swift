#if DEBUG
  import SwiftUI
  import PingVela

  @MainActor func renderPreview(_ dir: String, hub: Hub) {
    Task {
      do {
        try await Task.sleep(for: .milliseconds(800))
        guard
          let window = NSApp.windows.first(where: { $0.title == "PingVela" }) ?? NSApp.mainWindow,
          let view = window.contentView
        else { exit(1) }
        @MainActor func save(_ name: String) throws {
          guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
          view.cacheDisplay(in: view.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        try save("Login")
        let p = Profile(id: UUID(), service: .max, name: "Личный")
        let demo = Session(p, fresh: false)
        demo.auth = try JSONDecoder().decode(
          AuthState.self, from: Data(#"{"step":"max-password"}"#.utf8))
        hub.current = demo
        try await Task.sleep(for: .milliseconds(350))
        try save("Password")
        hub.current = nil
        hub.saved = Profile.assigningColors([p, Profile(id: UUID(), service: .wa, name: "Работа"),
          Profile(id: UUID(), service: .max, name: "Команда")])
        demo.voiceInbox.stop()
        let names = [
          "Анна Соколова", "Путешествия", "Денис Сергеев", "Семья", "Книжный клуб",
          "Ксения Лебедева",
        ]
        let hints = [
          "Голосовое сообщение", "Маршрут на выходные", "Спасибо!", "Отличная идея",
          "Встречаемся в четверг", "Фотография",
        ]
        let rows: [[String: Any]] = names.indices.map { i in
          [
            "key": "c\(i)", "id": "\(i)", "source": "MAX", "account": "a", "title": names[i],
            "hasGap": false, "preview": hints[i], "unread": i == 1 ? 3 : (i == 0 ? 1 : 0), "lastId": "4",
            "lastTime": Int(Date().timeIntervalSince1970 * 1000) - i * 1_360_000,
          ]
        }
        demo.chats = try JSONDecoder().decode(
          [Chat].self, from: JSONSerialization.data(withJSONObject: rows))
        demo.status = "Подключено"
        demo.selected = "c0"
        let lines = [
          "Привет! Ты уже выбрал место для прогулки?",
          "Да, давай встретимся у маяка. Там красивый вид на бухту.", "Во сколько тебе удобно?",
          "В пять. Захвачу с собой термос и фотоаппарат 📷", "［Голосовое сообщение］", "", "",
        ]
        let messages: [[String: Any]] = lines.indices.map { i in
          [
            "key": "c0", "id": "\(i)",
            "time": Int(Date().timeIntervalSince1970 * 1000) - 60000 * (6 - i),
            "author": i % 2 == 1 ? "Вы" : "Анна", "body": lines[i], "cursor": ["t": i, "row": i],
            "files": i == 4
              ? [["index": 0, "kind": "voice", "name": "voice.ogg", "duration": 12]]
              : i == 5 ? [["index": 0, "kind": "photo", "name": "", "duration": 0]]
              : i == 6 ? [["index": 0, "kind": "document", "name": "Прогулка по побережью.pdf", "duration": 0, "size": 282225]] : [],
            "reactions": [],
          ]
        }
        let payload = try JSONSerialization.data(withJSONObject: messages)
        let api = PingVela(
          transport: LocalTransport { path, body in
            if path.hasSuffix("markRead") {
              try body.write(to: URL(fileURLWithPath: dir + "/DemoRead.json"))
              return Data(#"{"ok":true}"#.utf8)
            }
            if path.hasSuffix("messages") { return payload }
            if path.hasSuffix("download") {
              let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/Coast.png"))
              return try JSONSerialization.data(withJSONObject: ["base64":data.base64EncodedString()])
            }
            if path.hasSuffix("raft") { return Data(#"{"text":""}"#.utf8) }
            throw PingVelaError("PREVIEW")
          })
        hub.unified = false
        window.setContentSize(NSSize(width: 1080, height: 900))
        window.contentView = NSHostingView(
          rootView: Workspace(s: demo, api: api).environment(\.scenePhase, .active).environmentObject(hub).background(Color.paper)
            .ignoresSafeArea())
        try await Task.sleep(for: .milliseconds(1200))
        if let content = window.contentView,
          let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
        {
          content.cacheDisplay(in: content.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir + "/Chat.png"))
        }
        let preferences = NSHostingView(rootView: Preferences().environmentObject(hub))
        window.contentView = preferences
        window.setContentSize(preferences.fittingSize)
        try await Task.sleep(for: .milliseconds(500))
        if let bitmap = preferences.bitmapImageRepForCachingDisplay(in: preferences.bounds) {
          preferences.cacheDisplay(in: preferences.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir + "/Settings.png"))
        }
        for (page, name) in [(PreferencesSection.agents, "Agents"), (.accounts, "Accounts"),
          (.voice, "Voice"), (.notifications, "Notifications")] {
          hub.preferencesSection = page
          try await Task.sleep(for: .milliseconds(350))
          if let bitmap = preferences.bitmapImageRepForCachingDisplay(in: preferences.bounds) {
            preferences.cacheDisplay(in: preferences.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(
              to: URL(fileURLWithPath: dir + "/" + name + ".png"))
          }
        }
        let picker = NSHostingView(rootView: AddAgentClient(access: hub.agent, allApp: true)
          .environmentObject(hub).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = picker
        window.setContentSize(picker.fittingSize)
        try await Task.sleep(for: .milliseconds(350))
        if let bitmap = picker.bitmapImageRepForCachingDisplay(in: picker.bounds) {
          picker.cacheDisplay(in: picker.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir + "/FullAccess.png"))
        }
        exit(0)
      } catch { exit(3) }
    }
  }
#endif
