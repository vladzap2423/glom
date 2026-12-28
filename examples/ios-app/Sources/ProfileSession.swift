import Foundation
import UIKit
import Glom
import GlomDirect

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

    var alias: String? = nil

    var title: String { alias ?? (number == 1 ? service.rawValue : "\(service.rawValue) · \(number)") }
}

enum ProfileStorage {
    static func directory() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let previous = support.appendingPathComponent("PingVelaProfiles", isDirectory: true)
        var directory = FileManager.default.fileExists(atPath: previous.path)
            ? previous : support.appendingPathComponent("GlomProfiles", isDirectory: true)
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
        guard let key = try keys.load(profile.id) else { throw GlomError("KEY_MISSING") }
        let folder = try directory().appendingPathComponent(profile.id.uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return try GoBridgeTransport.openMobile(provider: profile.service.provider, directory: try directory(),
                                                slot: profile.id, key: key)
    }
}

@MainActor
final class ProfileSession: ObservableObject, Identifiable {
    nonisolated let id: UUID
    @Published private(set) var profile: Profile
    @Published private(set) var chats = [Chat]()
    @Published private(set) var online = false
    @Published private(set) var phone: String?
    @Published private(set) var syncIssue = false
    private var active = false
    private var watcher: Task<Void, Never>?
    private var revision = 0
    var authorized: Bool { auth?.step == "ready" || online }
    func rename(_ profile: Profile) { self.profile = profile }

    @Published private(set) var auth: AuthState?
    @Published private(set) var busy = false
    @Published private(set) var waiting = false
    @Published private(set) var error: String?
    // Only the profile ID can survive a cold start. Never persist login
    // input, a pairing code, a verification URL or a pending request.
    private(set) var numberSuffix: String?
    private(set) var retryAt: Date?
    private(set) var interactiveLogin = false
    @Published var interruptedLogin = false
    var inProgress: Bool {
        interactiveLogin && (busy || waiting || ["max-verify", "max-code", "max-password", "wa-link", "qr"].contains(auth?.step))
    }
    private var transport: GoBridgeTransport?
    #if DEBUG && targetEnvironment(simulator)
    private lazy var fixture: Glom? = LoginFixture.client(for: profile)
    #endif
    private var running: Task<Void, Never>?
    private var closing = false
    private var handoff: UIBackgroundTaskIdentifier = .invalid

    // Keep an in-flight pairing exchange alive while the user switches to
    // the official app. iOS determines how much time it can grant.
    func leavingApp() {
        guard !closing, handoff == .invalid,
              inProgress
        else { return }
        handoff = UIApplication.shared.beginBackgroundTask(withName: "Glom pairing") { [weak self] in
            self?.finishHandoff()
        }
    }

    func finishHandoff() {
        guard handoff != .invalid else { return }
        let task = handoff
        handoff = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    init(profile: Profile) { self.profile = profile; id = profile.id }

    var client: Glom? {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture { return fixture }
        #endif
        return transport.map { Glom(transport: $0).scoped(to: profile.id) }
    }

    func start() {
        // SwiftUI can run the view task again when the app returns to the
        // foreground. Starting the phone form would cancel a live challenge.
        guard running == nil, auth == nil, error == nil, !closing else { return }
        submit(.begin, fields: ["method": profile.service == .whatsapp ? "restore" : "phone"])
    }

    func requestPhone(_ phone: String) {
        guard !busy, !closing else { return }
        interactiveLogin = true
        interruptedLogin = false
        numberSuffix = profile.service == .max ? String(phone.suffix(4)) : nil
        submit(.begin, fields: ["method": "phone", "phone": phone], failure: "Не удалось запросить код. Попробуйте вход по QR-коду. (PHONE_REQUEST)")
    }

    func requestAnotherCode() {
        guard !closing, !busy, profile.service == .max, auth?.step == "max-code",
              auth?.requestCountLeft != 0, let retryAt, Date() >= retryAt else { return }
        submit(.answer, fields: ["resend": "true"],
               failure: "Ответ на повторный запрос не получен. Проверьте сообщения MAX.")
    }

    func startQR() {
        guard !busy, !closing else { return }
        interactiveLogin = true
        interruptedLogin = false
        numberSuffix = nil
        retryAt = nil
        submit(.begin, fields: ["method": "qr"])
    }

    func cancelChallenge() {
        guard !busy, !closing else { return }
        interactiveLogin = false
        interruptedLogin = false
        numberSuffix = nil
        retryAt = nil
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
                if client == nil {
                    let profile = self.profile
                    transport = try await Task.detached { try ProfileStorage.open(profile) }.value
                }
                try Task.checkCancellation()
                guard let client else { return }
                observeIfNeeded()

                var state: AuthState
                do {
                    state = try await client.auth(account: id, op: operation, fields: fields)
                } catch {
                    try Task.checkCancellation()
                    // One status read can resolve a lost bridge response. Never replay
                    // a verification proof or an uncertain request for another code.
                    guard fields["captchaToken"] != nil || fields["resend"] != nil,
                          let actual = try? await client.auth(account: id, op: .poll),
                          actual.step != "max-verify", actual.step != nil else { throw error }
                    state = actual
                    if fields["resend"] != nil { self.error = failure }
                }
                try Task.checkCancellation()
                for tick in 0..<240 {
                    if state.step == "ready" || state.step == "phone" || state.step == "max-password" {
                        numberSuffix = nil
                        retryAt = nil
                    } else if state.step == "max-code" {
                        if state.requestCountLeft == 0 {
                            retryAt = nil
                        } else if let ms = state.retryAfterMs {
                            retryAt = Date().addingTimeInterval(Double(min(max(ms, 0), 86_400_000)) / 1000)
                        } else {
                            retryAt = nil
                        }
                    }
                    if let reason = state.error {
                        if reason.hasPrefix("MAX_") || reason.hasPrefix("WA_") || reason == "PAIRING_EXPIRED" {
                            auth = state
                            let detail = state.note ?? failure ?? "Сервис не подтвердил запрос. Повторите вход."
                            self.error = "\(detail) (\(reason))"
                        } else {
                            auth = challenge?.step == "max-verify" ? nil : challenge
                            self.error = failure ?? "Не удалось подключиться. Попробуйте ещё раз."
                        }
                        return
                    }
                    if auth != state { auth = state }
                    if ["ready", "phone", "max-verify", "max-code", "max-password"].contains(state.step ?? "") {
                        return
                    }

                    busy = false
                    waiting = true
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    if fields["method"] == "restore", ["offline", "disconnected"].contains(state.step ?? "") {
                        if online { state = try await client.auth(account: profile.id, op: .poll) }
                        else if !active || tick % 12 != 11 { continue }
                        else { state = try await client.auth(account: profile.id, op: .begin, fields: fields) }
                    } else {
                        do {
                            state = try await client.auth(account: profile.id, op: .poll)
                            self.error = nil
                        } catch {
                            try Task.checkCancellation()
                            // A temporary transport failure during handoff does not
                            // cancel a code. Retry only the read-only status poll.
                            guard state.step == "wa-link" || state.qr != nil else { throw error }
                            if self.error == nil { self.error = "Восстанавливаем связь. Пожалуйста, подождите…" }
                            continue
                        }
                    }
                    try Task.checkCancellation()
                }
                auth = nil
                numberSuffix = nil
                retryAt = nil
                self.error = "Время ожидания истекло. Начните вход заново."
            } catch {
                guard !Task.isCancelled else { return }
                // A completed verification web view is single use. Never
                // restore that stopped page as the next interactive challenge.
                auth = challenge?.step == "max-verify" ? nil : challenge
                if auth == nil { numberSuffix = nil; retryAt = nil }
                if fields["resend"] != nil { retryAt = Date().addingTimeInterval(60) }
                if client == nil {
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
        numberSuffix = nil
        retryAt = nil
        setActive(false)
        revision += 1
        finishHandoff()
        running?.cancel()
        await running?.value
        chats = []
        if let transport {
            self.transport = nil
            await Task.detached { try? transport.close() }.value
        }
    }
}

extension ProfileSession {
    func setActive(_ value: Bool) {
        active = value
        if value {
            if auth == nil { start() }
            observeIfNeeded()
        } else {
            watcher?.cancel()
            watcher = nil
        }
    }

    private func observeIfNeeded() {
        guard active, watcher == nil, let client, !closing else { return }
        watcher = Task { [weak self] in
            var cursor: String?
            var check = Date.distantPast
            var full = Date.distantPast
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    // Establish the cursor before the initial snapshot, so an
                    // event arriving during pagination cannot fall into a gap.
                    let batch = try await client.changeBatch(since: cursor, waitMs: cursor == nil ? 0 : 2500)
                    try Task.checkCancellation()
                    if cursor == nil || Date() >= full || batch.affectedChatKeys == nil {
                        await self.refresh()
                        full = Date().addingTimeInterval(60)
                    } else if let keys = batch.affectedChatKeys, !keys.isEmpty {
                        await self.refresh(keys: keys)
                    }
                    if Date() >= check || batch.changed {
                        await self.connection(client)
                        check = Date().addingTimeInterval(12)
                    }
                    cursor = batch.cursor
                    try await Task.sleep(nanoseconds: 150_000_000)
                } catch {
                    guard !Task.isCancelled else { return }
                    cursor = nil
                    await self.refresh()
                    await self.connection(client)
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                }
            }
        }
    }

    private func connection(_ api: Glom) async {
        let linked = (try? await api.status().first?.connected) == true
        guard !closing, !Task.isCancelled else { return }
        if online != linked { online = linked }
        if linked && phone == nil, let number = try? await api.accountPhone(), !number.isEmpty {
            phone = number
        }
    }

    func refresh(keys: [String]? = nil) async {
        guard let client, !closing else { return }
        revision += 1
        let ticket = revision
        do {
            var index = [String: Chat]()
            if let keys, keys.count <= 64, !syncIssue, !chats.isEmpty {
                index = Dictionary(uniqueKeysWithValues: chats.map { ($0.key, $0) })
                for key in keys { index.removeValue(forKey: key) }
                for row in try await client.chatsByKeys(keys) { index[row.key] = row }
            } else {
                var offset = 0
                repeat {
                    let page = try await client.chats(.init(take: 100, offset: offset))
                    guard !Task.isCancelled, revision == ticket else { return }
                    let previous = index.count
                    for chat in page { index[chat.key] = chat }
                    guard page.count == 100, index.count > previous else { break }
                    offset += page.count
                } while true
            }
            guard !Task.isCancelled, revision == ticket else { return }
            let next = index.values.sorted { $0.key < $1.key }
            if chats != next { chats = next }
            if syncIssue { syncIssue = false }
        } catch {
            guard !Task.isCancelled, revision == ticket else { return }
            if keys != nil { await refresh() }
            else if !syncIssue { syncIssue = true }
        }
    }
}
