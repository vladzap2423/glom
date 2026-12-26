import PingVela
import SwiftUI

@MainActor
final class ThreadHistory: ObservableObject {
    @Published private(set) var rows = [Message]()
    @Published private(set) var refreshing = false
    @Published private(set) var paging = false
    @Published private(set) var reachedStart = false
    @Published private(set) var historyHint: String?
    @Published private(set) var syncError: String?

    private let size = 50
    private var refreshPending = false

    private func merge(_ batch: [Message], key: String, isTail: Bool = false) {
        let scoped = batch.filter { $0.key == key }
        guard !scoped.isEmpty else { return }
        var ids = Set<String>()
        // The refreshed page replaces its previous range, including deleted messages.
        let first = scoped.map(\.cursor).min { ($0.t, $0.row) < ($1.t, $1.row) }!
        let retained = isTail ? rows.filter { ($0.cursor.t, $0.cursor.row) < (first.t, first.row) } : rows
        let updated = (scoped + retained).filter { ids.insert($0.id).inserted }.sorted {
            ($0.cursor.t, $0.cursor.row) < ($1.cursor.t, $1.cursor.row)
        }
        if updated != rows { rows = updated }
    }

    func observe(_ chat: Chat, client: PingVela) async {
        if rows.isEmpty, let cached = try? await client.messages(key: chat.key, take: size, localOnly: true) {
            guard !Task.isCancelled else { return }
            merge(cached, key: chat.key)
        }
        var cursor: String?
        while !Task.isCancelled {
            do {
                let event = try await client.changes(since: cursor, waitMs: cursor == nil ? 0 : 8_000)
                try Task.checkCancellation()
                if cursor == nil || event.changed || syncError != nil {
                    await refresh(chat, client: client)
                }
                cursor = event.cursor
                // Older bridges can return immediately even when nothing changed.
                try await Task.sleep(for: .milliseconds(450))
            } catch {
                if Task.isCancelled { return }
                if cursor == nil { await refresh(chat, client: client) }
                syncError = "Обновления приостановлены. Повторяем подключение…"
                cursor = nil
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func refresh(_ chat: Chat, client: PingVela) async {
        if refreshing {
            refreshPending = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        repeat {
            refreshPending = false
            do {
                let previous = rows.last
                var page = try await client.messages(key: chat.key, take: size)
                try Task.checkCancellation()
                var batch = page
                // On reconnect, bridge the gap before replacing the visible tail.
                if let previous {
                    while page.count == size, !page.contains(where: { $0.id == previous.id }),
                          let edge = page.min(by: { ($0.cursor.t, $0.cursor.row) < ($1.cursor.t, $1.cursor.row) }),
                          (edge.cursor.t, edge.cursor.row) > (previous.cursor.t, previous.cursor.row) {
                        page = try await client.messages(key: chat.key, before: edge.cursor, take: size, localOnly: true)
                        try Task.checkCancellation()
                        guard page.contains(where: { ($0.cursor.t, $0.cursor.row) < (edge.cursor.t, edge.cursor.row) }) else { break }
                        batch.append(contentsOf: page)
                    }
                }
                merge(batch, key: chat.key, isTail: true)
                syncError = nil
            } catch {
                if !Task.isCancelled { syncError = "Не удалось обновить переписку." }
            }
        } while refreshPending && !Task.isCancelled
    }

    func earlier(_ chat: Chat, client: PingVela) async {
        guard !paging, !reachedStart, let first = rows.first else { return }
        paging = true
        historyHint = nil
        defer { paging = false }
        do {
            func page(local: Bool) async throws -> [Message] {
                try Task.checkCancellation()
                let items = try await client.messages(key: chat.key, before: first.cursor, take: size,
                                                      localOnly: local ? true : nil)
                try Task.checkCancellation()
                return items.filter {
                    $0.key == chat.key && ($0.cursor.t, $0.cursor.row) < (first.cursor.t, first.cursor.row)
                }
            }
            var batch = try await page(local: true)
            if batch.isEmpty { batch = try await page(local: false) }
            if batch.isEmpty && chat.source == "WhatsApp" {
                historyHint = "Запрашиваем историю с телефона…"
                do { try await client.requestHistory(key: chat.key, lastId: first.id) }
                catch let error as PingVelaError where error.code == "cooldown" { }
                for _ in 0..<10 {
                    try await Task.sleep(for: .seconds(1))
                    batch = try await page(local: true)
                    if !batch.isEmpty { break }
                }
                if batch.isEmpty {
                    historyHint = "Телефон пока не передал историю. Проверьте связь и повторите позже."
                    return
                }
            }
            historyHint = nil
            reachedStart = batch.isEmpty
            merge(batch, key: chat.key)
        } catch {
            if !Task.isCancelled { historyHint = "Не удалось загрузить историю." }
        }
    }
}
