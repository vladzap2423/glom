import Combine
import SwiftUI
import PingVela
import PingVelaDirect

struct InboxItem: Identifiable {
    let profile: Profile
    let chat: Chat
    let client: PingVela
    var id: String { profile.id.uuidString + "/" + chat.key }
    var title: String {
        for value in [chat.nickname, chat.title] {
            if let name = value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !name.isEmpty, !name.contains("@lid"), !name.contains("@s.whatsapp.net") { return name }
        }
        return "Контакт · " + chat.id.prefix(while: { $0 != "@" }).suffix(4)
    }
}

@MainActor
final class Inbox: ObservableObject {
    @Published private(set) var sessions = [ProfileSession]()
    @Published var login: ProfileSession?
    @Published var problem: String?
    @Published private(set) var loaded = false
    @Published private(set) var removing = false
    private var bindings = [UUID: AnyCancellable]()
    private var active = false
    private var profiles: [Profile] { sessions.map(\.profile) }
    var rows: [InboxItem] {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--preview") { return PreviewInbox.rows }
        #endif
        return sessions.flatMap { s -> [InboxItem] in
            guard let api = s.client else { return [] }
            return s.chats.map { InboxItem(profile: s.profile, chat: $0, client: api) }
        }.sorted {
            let l = $0.chat.lastTime ?? 0, r = $1.chat.lastTime ?? 0
            return l == r ? $0.id < $1.id : l > r
        }
    }
    private func attach(_ profile: Profile) -> ProfileSession {
        let s = ProfileSession(profile: profile)
        bindings[s.id] = s.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        sessions.append(s)
        s.setActive(active)
        return s
    }

    func load() {
        guard !loaded else { return }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--preview") { loaded = true; return }
        #endif
        do {
            let saved = try ProfileStorage.load()
            guard Set(saved.map(\.id)).count == saved.count else { throw PingVelaError("PROFILE_DUPLICATE") }
            for p in saved { _ = attach(p) }
            loaded = true
            problem = nil
        } catch {
            problem = "Не удалось открыть список аккаунтов. Разблокируйте iPhone и повторите попытку."
        }
    }

    // iOS may dispose of a sheet while handing off to another app. Keep the
    // request on its existing session, including when the sheet must reopen.
    private static let handoffKey = "login.handoff.profile"
    private var pending: ProfileSession?

    func prepareHandoff() {
        guard let login, login.inProgress else { return }
        pending = login
        UserDefaults.standard.set(login.id.uuidString, forKey: Self.handoffKey)
        login.leavingApp()
    }

    func endLogin() {
        login?.finishHandoff()
        pending = nil
        UserDefaults.standard.removeObject(forKey: Self.handoffKey)
        login = nil
    }

    private func resumeHandoff() {
        let store = UserDefaults.standard
        defer {
            pending?.finishHandoff()
            pending = nil
            store.removeObject(forKey: Self.handoffKey)
        }
        guard let id = store.string(forKey: Self.handoffKey),
              let s = sessions.first(where: { $0.id.uuidString == id }),
              login == nil || login?.id == s.id else { return }
        if pending == nil && !s.authorized { s.interruptedLogin = true }
        if login == nil { login = s }
    }

    func foreground(_ value: Bool) {
        active = value
        if value { load() }
        for s in sessions { s.setActive(value) }
        if value && loaded { resumeHandoff() }
    }

    func add(_ service: Service) {
        guard loaded, !removing else { return }
        let n = (profiles.filter { $0.service == service }.map(\.number).max() ?? 0) + 1
        let p = Profile(id: UUID(), service: service, number: n)
        do {
            let keys = try KeychainMasterKey()
            _ = try keys.loadOrCreate(p.id)
            do { try ProfileStorage.save(profiles + [p]) }
            catch { try? keys.delete(p.id); throw error }
            login = attach(p)
        } catch { problem = "Не удалось сохранить аккаунт. Проверьте доступ к Связке ключей." }
    }

    func rename(_ session: ProfileSession, _ text: String) {
        guard !removing else { return }
        var edited = session.profile
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        edited.alias = name.isEmpty ? nil : name
        do {
            try ProfileStorage.save(profiles.map { $0.id == edited.id ? edited : $0 })
            session.rename(edited)
        } catch { problem = "Не удалось сохранить название." }
    }

    func remove(_ s: ProfileSession, beacon: BeaconStore) async {
        guard !removing, sessions.contains(where: { $0.id == s.id }) else { return }
        removing = true
        defer { removing = false }
        await s.close()
        do {
            let folder = try ProfileStorage.directory().appendingPathComponent(s.id.uuidString.lowercased(), isDirectory: true)
            do { try FileManager.default.removeItem(at: folder) }
            catch let e as CocoaError where e.code == .fileNoSuchFile { }
            try KeychainMasterKey().delete(s.id)
            try ProfileStorage.save(profiles.filter { $0.id != s.id })
            beacon.forget(s.id)
            bindings[s.id] = nil
            sessions.removeAll { $0.id == s.id }
            ChatPortrait.cache.removeAllObjects()
        } catch { problem = "Удаление не завершено. Повторите удаление в настройках." }
    }

    func refresh() async {
        let tasks = sessions.map { session in Task { await session.refresh() } }
        for task in tasks { await task.value }
    }
}
