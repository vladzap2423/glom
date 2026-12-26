import PingVela
import Foundation

#if DEBUG && targetEnvironment(simulator)
enum PreviewInbox {
    private static func local(_ chat: Chat) -> PingVela {
        let now = chat.lastTime ?? 0
        return PingVela(transport: LocalTransport { path, body in
            switch path {
            case "v1/messages":
                let request = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                guard request?["key"] as? String == chat.key else { throw PingVelaError("ACCOUNT") }
                if request?["take"] as? Int == 6 && request?["localOnly"] as? Bool != true {
                    throw PingVelaError("REMOTE_PREVIEW")
                }
                if request?["before"] != nil { return Data("[]".utf8) }
                let messages: [[String:Any]] = (0..<4).map { n in
                    let t = now - Int64((3 - n) * 90_000)
                    let text = ["Билеты у меня", "Отлично, спасибо!", "[Голосовое сообщение]", chat.preview ?? ""][n]
                    let files: [[String:Any]] = n == 2 ? [["index":0, "kind":"voice", "duration":12, "name":""]] : []
                    return ["id":"\(n)", "key":chat.key, "time":t, "cursor":["t":t,"row":Int64(n)],
                            "body":text, "files":files, "reactions":[], "author":n == 1 ? "Вы" : chat.title]
                }
                return try JSONSerialization.data(withJSONObject: messages)
            case "v1/changes":
                try await Task.sleep(for: .milliseconds(500))
                return Data(#"{"cursor":"1","changed":false}"#.utf8)
            case "v1/chats": return try JSONEncoder().encode([chat])
            default: throw PingVelaError("PREVIEW_READ_ONLY")
            }
        })
    }

    static let rows: [InboxItem] = {
        let profiles = [Profile(id: UUID(), service: .max, number: 1, alias: "Команда"),
                        Profile(id: UUID(), service: .whatsapp, number: 1, alias: "Личное")]
        return ["Алиса Белова", "Вечерняя регата", "Дизайн • Студия", "Алексей Миронов", "Семья", "Книжный клуб", "Лера Волкова", "Роман Соколов"].enumerated().compactMap { i, title in
            let profile = profiles[i % 2]
            let values: [String: Any] = ["key":"demo\(i)", "id":"\(i)", "source":profile.service.rawValue,
                  "account":profile.id.uuidString, "title":title, "hasGap":false, "unread":[2,0,4,1,0,0,0,0][i],
                  "lastTime":Int64(Date().timeIntervalSince1970 - Double(60 + i * i * 370)) * 1000,
                  "preview":["Встретимся у причала в семь?", "Виктор: Прогноз отличный, выходим!", "Макеты готовы. Посмотришь сегодня?", "Голосовое сообщение", "Фотография", "Начинаем новую главу", "На выходных едем за город", "Спасибо!"][i]]
            guard let data = try? JSONSerialization.data(withJSONObject: values),
                  let chat = try? JSONDecoder().decode(Chat.self, from: data) else { return nil }
            let api = local(chat)
            return InboxItem(profile: profile, chat: chat, client: api)
        }
    }()
}
#endif
