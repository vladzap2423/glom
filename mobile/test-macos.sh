#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${1:-$root/releases/PingVelaMacSDK}"
if [[ ! -f "$sdk/Package.swift" ]]; then
  echo "Build the local SDK with mobile/build-macos.sh first." >&2
  exit 1
fi

sdk="$(cd "$sdk" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ln -s "$sdk" "$work/PingVelaMacSDK"
mkdir -p "$work/Sources/Smoke"
cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PingVelaMacSmoke",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "PingVelaMacSDK")],
    targets: [
        .executableTarget(name: "Smoke", dependencies: [
            .product(name: "PingVela", package: "PingVelaMacSDK"),
            .product(name: "PingVelaDirect", package: "PingVelaMacSDK")
        ])
    ]
)
SWIFT
cat > "$work/Sources/Smoke/main.swift" <<'SWIFT'
import Foundation
import PingVela
import PingVelaDirect

enum SmokeError: Error {
    case keychain
    case phoneForm(String)
    case readStatus
    case voice
}

@main struct Smoke {
    static func main() async throws {
        for provider in [MobileProvider.max, .whatsapp] {
            try await testProfile(provider)
            print("PASS \(provider.rawValue) offline phone form and Keychain")
        }
        try testVoice()
        print("PASS voice codec PCM → Ogg Opus → WAV")
    }

    static func testProfile(_ provider: MobileProvider) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let slot = UUID()
        let keys = try KeychainMasterKey(service: "io.pingvela.macos-smoke-test.\(slot.uuidString)")
        defer {
            try? keys.delete(slot)
            try? FileManager.default.removeItem(at: root)
        }
        guard try keys.load(slot) == nil else { throw SmokeError.keychain }
        let key = try keys.loadOrCreate(slot)
        guard key.count == 32, try keys.load(slot) == key,
              try keys.loadOrCreate(slot) == key else { throw SmokeError.keychain }

        let transport = try GoBridgeTransport.openMobile(provider: provider, directory: root, slot: slot, key: key)
        defer { try? transport.close() }
        let api = PingVela(transport: transport)
        let form = try await api.auth(account: slot, op: .begin, fields: ["method": "phone"])
        let polled = try await api.auth(account: slot, op: .poll)
        guard form.step == "phone", polled.step == "phone",
              form.qr == nil, polled.qr == nil,
              form.pairingCode == nil, polled.pairingCode == nil else {
            throw SmokeError.phoneForm(provider.rawValue)
        }

        if provider == .max {
            guard try await api.status().first?.connected == false else { throw SmokeError.readStatus }
            do {
                _ = try await api.markRead(key: "offline", lastId: "1", remote: true)
                throw SmokeError.readStatus
            } catch let error as PingVelaError where error.code == "MAX_READ_CONNECTION" {
                print("PASS MAX offline read status through native bridge")
            }
        }
        try transport.close()
        try keys.delete(slot)
        guard try keys.load(slot) == nil else { throw SmokeError.keychain }
        try keys.importKey(slot, key: key)
        guard try keys.load(slot) == key else { throw SmokeError.keychain }
        try keys.delete(slot)
        guard try keys.load(slot) == nil else { throw SmokeError.keychain }
    }

    static func testVoice() throws {
        var pcm = Data()
        for index in 0..<4800 {
            let wave = sin(2 * Double.pi * 440 * Double(index) / 48000)
            var sample = Int16(wave * 8192).littleEndian
            withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
        }
        let opus = try VoiceCodec.encode(pcm)
        let wav = try VoiceCodec.decode(opus)
        guard opus.starts(with: Data("OggS".utf8)),
              wav.count == 44 + pcm.count,
              wav.starts(with: Data("RIFF".utf8)),
              wav[8..<12] == Data("WAVE".utf8),
              wav[22..<28] == Data([1, 0, 0x80, 0xbb, 0, 0]),
              wav.dropFirst(44).contains(where: { $0 != 0 }) else {
            throw SmokeError.voice
        }
    }
}
SWIFT
swift run --package-path "$work" Smoke
