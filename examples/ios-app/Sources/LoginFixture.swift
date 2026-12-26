#if DEBUG && targetEnvironment(simulator)
import Foundation
import PingVela

/// Drives the same login sheet and SDK transport as production, with no
/// network or real credentials. Never included in a signed device build.
actor LoginFixture {
    private let profile: Profile
    private var active = false
    private var polls = 0
    private var attempts = 0

    private init(profile: Profile) { self.profile = profile }

    static func client(for profile: Profile) -> PingVela? {
        guard ProcessInfo.processInfo.arguments.contains("--login-fixtures") else { return nil }
        let fixture = LoginFixture(profile: profile)
        return PingVela(transport: LocalTransport { path, input in
            try await fixture.reply(path, input: input)
        }).scoped(to: profile.id)
    }

    private func reply(_ path: String, input: Data) throws -> Data {
        switch path.split(separator: "/").last {
        case "changes": return Data(#"{"cursor":"a","changed":false}"#.utf8)
        case "chats", "status": return Data("[]".utf8)
        case "auth": break
        default: throw PingVelaError("TEST_READ_ONLY")
        }
        let request = try JSONSerialization.jsonObject(with: input) as? [String:Any]
        let fields = request?["fields"] as? [String:String]
        if request?["op"] as? String == "begin" {
            if fields?["method"] == "cancel" { active = false }
            else if fields?["phone"] != nil {
                guard !active else { throw PingVelaError("DUPLICATE_REQUEST") }
                active = true
                attempts += 1
            }
        } else if request?["op"] as? String == "poll" {
            polls += 1
            if polls == 2 { throw PingVelaError("TRANSIENT") }
            if polls >= 3 && ProcessInfo.processInfo.arguments.contains("--finish-pairing") {
                return Data(#"{"step":"ready"}"#.utf8)
            }
        }
        guard active else { return Data(#"{"step":"phone","canQr":true}"#.utf8) }
        if profile.service == .max {
            if attempts > 1 {
                return Data(#"{"step":"phone","error":"MAX_LIMIT","note":"Лимит повторной проверки"}"#.utf8)
            }
            return Data(#"{"step":"max-code"}"#.utf8)
        }
        return Data(#"{"step":"wa-link","wait":true,"pairingCode":"DEMO-7X9A"}"#.utf8)
    }
}
#endif
