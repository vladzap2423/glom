#if DEBUG
  import SwiftUI
  import PingVela

  @MainActor func renderPreview(_ dir: String, hub: Hub) {
    Task {
      do {
        try await Task.sleep(for: .milliseconds(800))
        guard
          let window = NSApp.windows.first(where: { $0.title == "PingVela" }) ?? NSApp.mainWindow,
          window.contentView != nil
        else { exit(1) }
        @MainActor func save(_ name: String) throws {
          guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
          view.cacheDisplay(in: view.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        let run = ProcessInfo.processInfo.environment["PV_PREVIEW_RESTART"].flatMap(UUID.init(uuidString:))
        let suite = "io.pingvela.preview." + (run ?? UUID()).uuidString
        guard let preferencesStore = UserDefaults(suiteName: suite) else { exit(4) }
        hub.beacon = BeaconStore(defaults: preferencesStore)
        hub.folders = FolderStore(defaults: preferencesStore)
        hub.chatPreferences = ChatPreferences(defaults: preferencesStore)
        try save("Login")
        let p = Profile(id: UUID(), service: .max, name: "Личный", tintID: "ocean")
        let demo = Session(p, fresh: false)
        demo.auth = try JSONDecoder().decode(
          AuthState.self, from: Data(#"{"step":"max-password"}"#.utf8))
        hub.current = demo
        try await Task.sleep(for: .milliseconds(350))
        try save("Password")
        hub.current = nil
        let work = Session(Profile(id: UUID(), service: .wa, name: "Работа", tintID: "green"), fresh: false)
        let team = Session(Profile(id: UUID(), service: .max, name: "Команда", tintID: "violet"), fresh: false)
        demo.voiceInbox.stop()
        let names = [
          "Анна Соколова", "Путешествия", "Денис Сергеев", "Семья", "Книжный клуб",
          "Ксения Лебедева", "Проекты", "Роман Миронов", "Алексей", "Дом", "Вера", "Поездка",
        ]
        let hints = [
          "Голосовое сообщение", "Какой маршрут выберем на выходные?", "Спасибо!", "Заберёшь билеты сегодня?",
          "Встречаемся в четверг", "Фотография", "Встреча в пятницу в 11:00", "До завтра!", "Поездка в выходные", "Кто заедет в магазин?", "На связи", "План готов",
        ]
        let rows: [[String: Any]] = names.indices.map { i in
          [
            "key": "c\(i)", "id": "\(i)", "source": "MAX", "account": "a", "title": names[i],
            "hasGap": false, "preview": hints[i], "unread": [1: 12, 3: 1, 6: 103][i] ?? 0, "lastId": "4",
            "lastTime": Int(Date().timeIntervalSince1970 * 1000) - i * 1_360_000,
          ]
        }
        demo.chats = try JSONDecoder().decode(
          [Chat].self, from: JSONSerialization.data(withJSONObject: rows))
        work.chats = Array(demo.chats[3...5])
        team.chats = Array(demo.chats[6...])
        demo.chats = Array(demo.chats[0...2])
        demo.status = "Подключено"
        demo.selected = "c0"
        let lines = [
          "Привет! Ты уже выбрал место для прогулки?",
          "Да, давай встретимся у маяка. Там красивый вид на бухту.", "Во сколько тебе удобно?",
          "В пять. Захвачу с собой термос и фотоаппарат 📷", "［Голосовое сообщение］", "[Фото]", "",
        ]
        let messages: [[String: Any]] = lines.indices.map { i in
          [
            "key": "c0", "id": "\(i)",
            "time": Int(Date().timeIntervalSince1970 * 1000) - 60000 * (6 - i),
            "author": i % 2 == 1 ? "Вы" : "Анна", "body": lines[i], "forwarded": i == 3, "cursor": ["t": i, "row": i],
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
            if path.hasSuffix("markRead") || path.hasSuffix("send") {
              try body.write(to: URL(fileURLWithPath: dir + "/DemoRead.json"))
              return Data(#"{"ok":true}"#.utf8)
            }
            if path.hasSuffix("messages") {
              if let input = try JSONSerialization.jsonObject(with: body) as? [String:Any],
                 input["key"] as? String == "c1", input["localOnly"] as? Bool == true {
                let conversation = [
                  ("Мария", "Смотрела прогноз. В субботу на берегу солнечно, а в горах дождь."),
                  ("Вы", "Можем пройти по тропе вдоль бухты и встретить закат у маяка."),
                  ("Денис", "Какой маршрут выберем на выходные?"),
                ]
                return try JSONSerialization.data(withJSONObject: conversation.enumerated().map { i, line -> [String:Any] in
                  ["key": "c1", "id": String(i + 2), "author": line.0, "body": line.1, "files": [], "reactions": [],
                   "time": Int(Date().timeIntervalSince1970 * 1000) - 1_360_000 - (2 - i) * 90_000, "cursor": ["t": i, "row": i]]
                })
              }
              return payload
            }
            if path.hasSuffix("download") {
              let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/Coast.png"))
              return try JSONSerialization.data(withJSONObject: ["base64":data.base64EncodedString()])
            }
            if path.hasSuffix("saveDraft") {
              let input = try JSONSerialization.jsonObject(with: body) as? [String:Any]
              guard input?["text"] as? String == "Увидимся завтра!" else { exit(22) }
            }
            if path.hasSuffix("raft") { return Data(#"{"text":"Увидимся завтра!"}"#.utf8) }
            throw PingVelaError("PREVIEW")
          })
        for (index, item) in [demo, work, team].enumerated() {
          try item.preparePreview(api: api, number: "+1202555010\(index)")
        }
        hub.previewSessions([demo, work, team])
        hub.current = demo
        hub.unified = true
        hub.unifiedSelection = .init(profile: p.id, key: "c0")
        let folder = ChatFolder(profile: p.id, name: "Работа", symbol: "briefcase", transparent: true,
          members: Set(["c0", "c1"].map { UnifiedChatID(profile: p.id, key: $0).notificationID }))
        hub.folders.save(folder)
        hub.folders.save(ChatFolder(profile: p.id, name: "Друзья", symbol: "person.2", tint: .violet,
          members: [UnifiedChatID(profile: p.id, key: "c1").notificationID]))
        preferencesStore.set(2, forKey: "theme")
        let restarting = run != nil && preferencesStore.string(forKey: "chatWidth") != nil
        if !restarting { preferencesStore.set("min", forKey: "chatWidth") }
        window.setContentSize(NSSize(width: 1200, height: 800))
        window.contentView = NSHostingView(
          rootView: Workspace(s: demo, api: api).environment(\.scenePhase, .active).environmentObject(hub)
            .defaultAppStorage(preferencesStore).environment(\.colorScheme, .dark).ignoresSafeArea())
        try await Task.sleep(for: .milliseconds(850))
        if restarting {
          guard preferencesStore.string(forKey: "chatWidth") == "max" else { exit(21) }
          try save("Restored")
          preferencesStore.removePersistentDomain(forName: suite)
          print("PASS restored wide mode after process restart")
          exit(0)
        }
        try save("Chat")
        if ProcessInfo.processInfo.environment["PV_INPUT_CHECK"] == "1" {
          try await checkInput(window, defaults: preferencesStore)
          guard demo.selected == "c0" else { exit(20) }
        }
        for scope in ["Unified", "Account", "Folder"] {
          if scope == "Account" { hub.select(p) }
          if scope == "Folder" { hub.selectFolder(folder) }
          for width in ChatWidth.allCases {
            preferencesStore.set(width.rawValue, forKey: "chatWidth")
            try await Task.sleep(for: .milliseconds(550))
            try save("\(scope)-\(width.rawValue)")
          }
        }
        if FileManager.default.fileExists(atPath: dir + "/DemoRead.json") { exit(7) }
        window.appearance = NSAppearance(named: .darkAqua)
        hub.beacon.remind(UnifiedChat(profile: team.profile, chat: team.chats[1]), at: .now.addingTimeInterval(3600))
        window.contentView = NSHostingView(rootView: BeaconPanel().environmentObject(hub)
          .defaultAppStorage(preferencesStore).environment(\.colorScheme, .dark))
        window.setContentSize(NSSize(width: 840, height: 540))
        try await Task.sleep(for: .milliseconds(500))
        try save("Beacon")
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: BeaconPanel().environmentObject(hub)
          .defaultAppStorage(preferencesStore).environment(\.colorScheme, .light))
        try await Task.sleep(for: .milliseconds(300))
        try save("Beacon-day")
        window.appearance = NSAppearance(named: .darkAqua)
        if FileManager.default.fileExists(atPath: dir + "/DemoRead.json") { exit(7) }
        let editor = NSHostingView(rootView: FolderEditor(folder: folder, session: demo)
          .environmentObject(hub).frame(maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark))
        window.contentView = editor
        window.setContentSize(NSSize(width: 448, height: 600))
        try await Task.sleep(for: .milliseconds(300))
        try save("FolderEditor")
        if ProcessInfo.processInfo.environment["PV_VIEWER_CHECK"] == "1" {
          try await checkViewer(window, dir: dir)
        }
        window.appearance = nil
        let preferences = NSHostingView(rootView: Preferences().environmentObject(hub))
        window.contentView = preferences
        window.setContentSize(preferences.fittingSize)
        try await Task.sleep(for: .milliseconds(500))
        if let bitmap = preferences.bitmapImageRepForCachingDisplay(in: preferences.bounds) {
          preferences.cacheDisplay(in: preferences.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir + "/Settings.png"))
        }
        for (page, name) in [(PreferencesSection.appearance, "Appearance"), (.agents, "Agents"), (.accounts, "Accounts"),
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
        if run == nil { preferencesStore.removePersistentDomain(forName: suite) }
        else { preferencesStore.synchronize() }
        exit(0)
      } catch { print("Preview failed",error); exit(3) }
    }
  }

  // Post events only into this fixture window. Never activate a real chat.
  @MainActor private func checkInput(_ window: NSWindow, defaults: UserDefaults) async throws {
    func post(_ kind: NSEvent.EventType, x: CGFloat, y: CGFloat) {
      let event = NSEvent.mouseEvent(with: kind, location: CGPoint(x: x, y: y),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
      window.sendEvent(event)
    }
    func drag(_ x: CGFloat, to end: CGFloat, y: CGFloat) async throws {
      post(.leftMouseDown, x: x, y: y)
      if end != x {
        for step in 1...8 {
          try await Task.sleep(for: .milliseconds(32))
          post(.leftMouseDragged, x: x + (end - x) * CGFloat(step) / 8, y: y)
        }
        try await Task.sleep(for: .milliseconds(60))
      }
      post(.leftMouseUp, x: end, y: y)
      try await Task.sleep(for: .milliseconds(500))
    }
    window.makeKeyAndOrderFront(nil)
    let size = window.contentView!.bounds.size
    let x = 76 + ChatWidth.min.points(window: size.width)
    try await drag(x, to: x, y: size.height / 2)
    guard defaults.string(forKey: "chatWidth") == "max" else { print("FAIL divider click"); exit(15) }
    func arrow(_ key: UInt16, _ character: String) async throws {
      for kind: NSEvent.EventType in [.keyDown, .keyUp] {
        let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [.numericPad, .function],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, characters: character, charactersIgnoringModifiers: character,
          isARepeat: false, keyCode: key)!
        NSApp.postEvent(event, atStart: false)
      }
      try await Task.sleep(for: .milliseconds(430))
    }
    try await arrow(123, "\u{f702}")
    guard defaults.string(forKey: "chatWidth") == "min" else { print("FAIL left arrow"); exit(18) }
    try await arrow(124, "\u{f703}")
    guard defaults.string(forKey: "chatWidth") == "max" else { print("FAIL right arrow"); exit(19) }
    let wide = 76 + ChatWidth.max.points(window: size.width)
    try await drag(wide, to: wide - 310, y: size.height / 2)
    guard defaults.string(forKey: "chatWidth") == "icons" else { print("FAIL divider drag", wide, defaults.string(forKey: "chatWidth") ?? ""); exit(16) }
    try await drag(116, to: 116, y: size.height - 42)
    guard defaults.string(forKey: "chatWidth") == "min", window.firstResponder is NSTextView else {
      print("FAIL search focus", defaults.string(forKey: "chatWidth") ?? "", String(describing: window.firstResponder.map { type(of: $0) }))
      exit(17)
    }
    print("PASS divider click, keyboard arrows, drag, search expansion and focus")
  }

  @MainActor private func checkViewer(_ main: NSWindow, dir: String) async throws {
    let frame = main.frame
    guard let photo = NSImage(contentsOfFile: "Resources/Coast.png") else { exit(8) }
    MediaViewer.showImage(photo, title: "TestPhoto", load: { nil })
    try await Task.sleep(for: .milliseconds(350))
    guard let viewer = NSApp.windows.first(where: { $0.title == "TestPhoto" }), viewer !== main else { exit(9) }
    viewer.toggleFullScreen(nil)
    try await Task.sleep(for: .milliseconds(1600))
    guard viewer.styleMask.contains(.fullScreen) else { exit(10) }
    viewer.toggleFullScreen(nil)
    try await Task.sleep(for: .milliseconds(1500))
    viewer.close()
    guard main.frame == frame else { exit(11) }
    print("PASS fullscreen and main window bounds")
    if let file = ProcessInfo.processInfo.environment["PV_VIDEO_FIXTURE"] {
      let clip = MemoryVideo(data: try Data(contentsOf: URL(fileURLWithPath: file)),
                             mimeType: "video/mp4", name: "fixture.mp4")
      let thumbnail = try await clip.thumbnail()
      let size = CGSize(width: thumbnail.width, height: thumbnail.height)
      guard thumbnail.width > 0 else { exit(12) }
      MediaViewer.play(clip, title: "TestVideo", size: size)
      try await Task.sleep(for: .milliseconds(900))
      guard MediaViewer.previewTime > 0, let video = NSApp.windows.first(where: { $0.title == "TestVideo" }) else { exit(13) }
      video.close()
      guard main.frame == frame else { exit(14) }
      print("PASS in-memory video thumbnail and playback")
    }
  }
#endif
