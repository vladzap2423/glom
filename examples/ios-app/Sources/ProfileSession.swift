import Foundation
import UIKit
import PingVela
import PingVelaDirect

enum Service: String, Codable, CaseIterable, Identifiable, Sendable {
    case max = "MAX"
    case whatsapp = "WhatsApp"

    var id: String { rawValue }
    var provider: MobileProvider { self == .max ? .max : .whatsapp }
    var symbol: String { self == .max ? "ellipsis.message.fill" : "phone.bubble.fill" }
}

struct Profile: Codable, Identifiable, Sendable {
    let id: UUID
    let service: Service
    let number: Int

    var title: String { "\(service.rawValue) · Профиль \(number)" }
}

enum ProfileStorage {
    static func directory() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        var directory = support.appendingPathComponent("PingVelaProfiles", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }

    static func load() throws -> [Profile] {
        let file = try directory().appendingPathComponent("profiles.json")
        do {
            return try JSONDecoder().decode([Profile].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    static func save(_ profiles: [Profile]) throws {
        let file = try directory().appendingPathComponent("profiles.json")
        try JSONEncoder().encode(profiles).write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func open(_ profile: Profile) throws -> GoBridgeTransport {
        let keys = try KeychainMasterKey()
        guard let key = try keys.load(profile.id) else { throw PingVelaError("KEY_MISSING") }
        let folder = try directory().appendingPathComponent(profile.id.uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return try GoBridgeTransport.openMobile(provider: profile.service.provider, directory: try directory(),
                                                slot: profile.id, key: key)
    }
}

@MainActor
final class ProfileSession: ObservableObject {
    @Published private(set) var auth: AuthState?
    @Published private(set) var busy = false
    @Published private(set) var waiting = false
    @Published private(set) var error: String?
    private var transport: GoBridgeTransport?
    private var running: Task<Void, Never>?
    private var closing = false
    private var handoff: UIBackgroundTaskIdentifier = .invalid

    // Keep an in-flight pairing exchange alive while the user switches to
    // the official app. iOS determines how much time it can grant.
    func leavingApp() {
        guard !closing, handoff == .invalid,
              busy || waiting || auth?.step == "max-code" || auth?.step == "max-password"
        else { return }
        handoff = UIApplication.shared.beginBackgroundTask(withName: "PingVela pairing") { [weak self] in
            self?.finishHandoff()
        }
    }

    func finishHandoff() {
        guard handoff != .invalid else { return }
        let task = handoff
        handoff = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    let profile: Profile

    init(profile: Profile) { self.profile = profile }

    var client: PingVela? {
        transport.map { PingVela(transport: $0).scoped(to: profile.id) }
    }

    // Lab diagnostics: a single fixed status per service in a purgeable
    // file. Never serialize account IDs, user input, raw errors or responses.
    private func recordLogin(_ status: String) {
        let known: Set<String> = [
            "request", "max-verify", "max-code", "max-password", "wa-link", "ready", "timeout",
            "MAX_NUMBER", "MAX_STORAGE", "MAX_CONNECT", "MAX_INTERRUPTED", "MAX_LIMIT",
            "MAX_PASSWORD_SETUP", "MAX_UPDATE", "MAX_VERIFY", "MAX_UNAVAILABLE", "MAX_REJECTED", "MAX_RESPONSE", "WA_CONNECT", "WA_LIMIT",
            "WA_REQUEST", "WA_REJECTED", "WA_UNAVAILABLE", "WA_OUTDATED", "WA_RESPONSE",
            "WA_PAIRING", "PAIRING_EXPIRED", "PROFILE_OPEN", "BRIDGE_ERROR", "ANSWER_ERROR"
        ]
        guard known.contains(status),
              let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let target = folder.appendingPathComponent("lab-login-\(profile.service.rawValue).txt")
        try? Data(status.utf8).write(to: target, options: [.atomic, .completeFileProtection])
    }

    func start() {
        // SwiftUI can run the view task again when the app returns to the
        // foreground. Starting the phone form would cancel a live challenge.
        guard transport == nil, running == nil else { return }
        submit(.begin, fields: ["method": "phone"])
    }

    func requestPhone(_ phone: String) {
        recordLogin("request")
        submit(.begin, fields: ["method": "phone", "phone": phone], failure: "Не удалось запросить код. Попробуйте вход по QR-коду. (PHONE_REQUEST)")
    }

    func startQR() {
        submit(.begin, fields: ["method": "qr"])
    }

    func cancelChallenge() {
        submit(.begin, fields: ["method": "cancel"])
    }

    func verified(_ proof: String, challenge: String) {
        guard auth?.step == "max-verify", auth?.verificationUrl == challenge else { return }
        submit(.answer, fields: ["captchaToken": proof], failure: "Не удалось подтвердить проверку MAX. Начните вход заново.")
    }

    func answer(code: String) {
        submit(.answer, fields: ["code": code], failure: "Не удалось подтвердить код. Проверьте его и повторите попытку.")
    }

    func answer(password: String) {
        submit(.answer, fields: ["password": password],
               failure: "Не удалось подтвердить пароль MAX. Проверьте пароль и повторите попытку.")
    }

    private func submit(_ operation: AuthOperation, fields: [String: String], failure: String? = nil) {
        guard !closing, !busy else { return }
        let previous = running
        previous?.cancel()
        let challenge = operation == .answer ? auth : nil
        auth = challenge
        self.error = nil
        waiting = false
        busy = true

        running = Task {
            await previous?.value
            defer {
                if !Task.isCancelled {
                    busy = false
                    waiting = false
                    running = nil
                    finishHandoff()
                }
            }

            do {
                try Task.checkCancellation()
                if transport == nil {
                    let profile = self.profile
                    transport = try await Task.detached { try ProfileStorage.open(profile) }.value
                }
                try Task.checkCancellation()
                guard let client else { return }

                var state = try await client.auth(account: profile.id, op: operation, fields: fields)
                try Task.checkCancellation()
                for _ in 0..<240 {
                    if let problem = state.error {
                        recordLogin(problem)
                        auth = challenge
                        if let reason = state.error,
                           reason.hasPrefix("MAX_") || reason.hasPrefix("WA_") || reason == "PAIRING_EXPIRED",
                           let note = state.note {
                            auth = state
                            self.error = "\(note) (\(reason))"
                        } else {
                            self.error = failure ?? "Не удалось подключиться. Попробуйте ещё раз."
                        }
                        return
                    }

                    if let step = state.step, step != auth?.step { recordLogin(step) }
                    auth = state
                    if ["ready", "phone", "max-verify", "max-code", "max-password"].contains(state.step ?? "") {
                        return
                    }

                    busy = false
                    waiting = true
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    state = try await client.auth(account: profile.id, op: .poll)
                    try Task.checkCancellation()
                }
                auth = nil
                recordLogin("timeout")
                self.error = "Время ожидания истекло. Начните вход заново."
            } catch {
                guard !Task.isCancelled else { return }
                auth = challenge
                recordLogin(transport == nil ? "PROFILE_OPEN" : operation == .answer ? "ANSWER_ERROR" : "BRIDGE_ERROR")
                if transport == nil {
                    self.error = "Не удалось открыть локальный профиль. Разблокируйте iPhone и откройте профиль снова. (PROFILE_OPEN)"
                } else {
                    self.error = failure ?? "Не удалось продолжить вход. Откройте профиль снова. (AUTH_SESSION)"
                }
            }
        }
    }

    func close() async {
        guard !closing else { return }
        closing = true
        finishHandoff()
        running?.cancel()
        await running?.value
        if let transport {
            self.transport = nil
            await Task.detached { try? transport.close() }.value
        }
    }
}
