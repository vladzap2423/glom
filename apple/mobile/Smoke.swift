import Foundation
import UIKit
import PingVela

@main
struct MobileSmoke {
    static func main() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:path) }
        let tone = Data(repeating: 0, count: 96000)
        let opus = try VoiceCodec.encode(tone)
        let wave = try VoiceCodec.decode(opus)
        precondition(opus.starts(with: "OggS".utf8) && wave.starts(with: "RIFF".utf8) && wave.count == tone.count + 44)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let photo = image.jpegData(compressionQuality: 0.85)!
        let offline = PingVela(transport: LocalTransport { path, body in
            let input = try JSONSerialization.jsonObject(with: body) as! [String:Any]
            let voice = input["kind"] as? String == "voice"
            precondition(path.hasSuffix("upload") && input["key"] as? String == "test-chat")
            precondition(Data(base64Encoded: input["base64"] as! String) == (voice ? opus : photo))
            precondition(!voice || input["duration"] as? Int == 1)
            return Data(#"{"note":"ok"}"#.utf8)
        }).scoped(to: UUID())
        _ = try await offline.upload(key:"test-chat", name:"photo.jpg", data:photo, kind:.photo)
        _ = try await offline.upload(key:"test-chat", name:"voice.ogg", data:opus, kind:.voice, duration:1)
        print("Voice codec and offline uploads OK")
        var checked = Set<String>()
        var active: [GoBridgeTransport] = []
        defer { for client in active { try? client.close() } }
        for provider in [MobileProvider.max, .max, .whatsapp, .whatsapp] {
            let slot = UUID()
            let first = try GoBridgeTransport.openMobile(provider:provider,directory:path,slot:slot,key:Data(repeating:7,count:32))
            try first.close()
            let archive = path.appendingPathComponent(slot.uuidString + ".pvb")
            let restored = path.appendingPathComponent("restored")
            let recovery = Data(repeating:9,count:32)
            try MobileBackup.exportProfile(provider:provider, root:path, slot:slot, archive:archive,
                                           profileKey:Data(repeating:7,count:32), recoveryKey:recovery)
            let recovered = try MobileBackup.restore(provider:provider, root:restored, slot:slot,
                                                       archive:archive, recoveryKey:recovery)
            precondition(recovered == Data(repeating:7,count:32))
            let reader = try GoBridgeTransport.openMobile(provider:provider,directory:restored,slot:slot,key:recovered)
            let archived = try await PingVela(transport:reader).scoped(to:slot).chats()
            precondition(archived.isEmpty)
            try reader.close()
            print("Encrypted backup OK",provider.rawValue)
            if let wrong = try? GoBridgeTransport.openMobile(provider:provider,directory:path,slot:slot,key:Data(repeating:8,count:32)) {
                try wrong.close()
                fatalError("Wrong key accepted")
            }
            let transport = try GoBridgeTransport.openMobile(provider:provider,directory:path,slot:slot,key:Data(repeating:7,count:32))
            active.append(transport)
            let api = PingVela(transport:transport).scoped(to:slot)
            let chats = try await api.chats()
            let initial = try await api.changeBatch(waitMs: 0)
            precondition(initial.reset == true && initial.affectedChatKeys == nil)
            let next = try await api.changeBatch(since: initial.cursor, waitMs: 0)
            precondition(next.reset == false && next.affectedChatKeys == [])
            let key = #"["\#(provider.rawValue)","\#(slot.uuidString.lowercased())","fixture"]"#
            let targeted = try await api.chatsByKeys([key])
            precondition(targeted.isEmpty)
            let status = try await api.status()
            precondition(chats.isEmpty && status.first?.source == provider.rawValue)
            let form = try await api.auth(account: slot, op: .begin, fields: ["method":"phone"])
            precondition(form.step == "phone" && form.qr == nil && form.pairingCode == nil)
            print("Local profile OK",provider.rawValue)
            if CommandLine.arguments.contains("--qr") && checked.insert(provider.rawValue).inserted {
                var state = try await api.auth(account: slot, op: .begin)
                for _ in 0..<90 {
                    if state.qr?.hasPrefix("data:image/png;base64,") == true || state.error != nil { break }
                    try await Task.sleep(nanoseconds:500_000_000)
                    state = try await api.auth(account:slot,op:.poll)
                }
                guard state.qr?.hasPrefix("data:image/png;base64,") == true else {
                    throw PingVelaError("QR_NOT_AVAILABLE_" + provider.rawValue)
                }
                print("Fresh QR received",provider.rawValue)
            }
        }
    }
}
