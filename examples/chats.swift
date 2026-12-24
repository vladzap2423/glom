import Foundation

struct Chat: Decodable {
    let key: String
    let source: String
    let title: String
    let unread: Int?
}

struct Response: Decodable {
    let data: [Chat]
}

func unreadChats(baseURL: URL, token: String) async throws -> [Chat] {
    guard baseURL.scheme == "https" ||
            (baseURL.scheme == "http" && baseURL.host == "127.0.0.1") else {
        throw URLError(.unsupportedURL)
    }
    var request = URLRequest(url: baseURL.appendingPathComponent("v1/chats"))
    request.httpMethod = "POST"
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(#"{"unread":true}"#.utf8)
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw URLError(.badServerResponse)
    }
    return try JSONDecoder().decode(Response.self, from: data).data
}

let env = ProcessInfo.processInfo.environment
guard let token = env["PINGVELA_TOKEN"],
      let url = URL(string: env["PINGVELA_URL"] ?? "http://127.0.0.1:8787") else {
    fatalError("Set PINGVELA_TOKEN and check PINGVELA_URL")
}
for chat in try await unreadChats(baseURL: url, token: token) {
    print(chat.source, chat.title, chat.unread ?? 0)
}
