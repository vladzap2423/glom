#if DEBUG && targetEnvironment(simulator)
import Foundation
import PingVela

/// Drives the same login sheet and SDK transport as production, with no
/// network or real credentials. Never included in a signed device build.
actor LoginFixture {
    private let profile: Profile
    private var active = false
    private var polls = 0
    private var verified = false
    private var resent = false
    private var needsPassword = false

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
                verified = false
                resent = false
                needsPassword = false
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
            if fields?["captchaToken"] == "local-fixture" {
                guard !verified else { throw PingVelaError("DUPLICATE_VERIFICATION") }
                if ProcessInfo.processInfo.arguments.contains("--verification-rejected") {
                    active = false
                    return Data(#"{"step":"phone","error":"MAX_VERIFY"}"#.utf8)
                }
                verified = true
                // The provider accepted the request but the bridge response was lost.
                // One status check must recover it without issuing a second request.
                throw PingVelaError("RESPONSE_LOST")
            }
            guard verified else {
                return Data(#"{"step":"max-verify","verificationUrl":"fixture://max-login"}"#.utf8)
            }
            if fields?["resend"] == "true" {
                guard !resent, fields?.count == 1 else { throw PingVelaError("DUPLICATE_REQUEST") }
                resent = true
            }
            if resent && fields?["code"] == "023456" { needsPassword = true }
            if needsPassword {
                if fields?["password"] == "offline" { return Data(#"{"step":"ready"}"#.utf8) }
                return Data(#"{"step":"max-password"}"#.utf8)
            }
            if resent {
                return Data(#"{"step":"max-code","requestCountLeft":0,"codeLength":6,"resent":true}"#.utf8)
            }
            return Data(#"{"step":"max-code","requestCountLeft":1,"retryAfterMs":1000,"codeLength":6}"#.utf8)
        }
        return Data(#"{"step":"wa-link","wait":true,"pairingCode":"DEMO-7X9A"}"#.utf8)
    }
}
#endif
