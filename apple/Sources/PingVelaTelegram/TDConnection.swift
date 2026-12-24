import Foundation
import PingVela

public actor TDConnection {
    private let client: any TDJSONClient
    private var pending: [String: CheckedContinuation<TDValue, Error>] = [:]
    private var pump: Task<Void, Never>?
    private var closed = false
    private(set) var networkState = ""

    // Never propagate opaque provider text (which can contain personal data).
    private func failure(_ result: TDValue) -> PingVelaError {
        let status = Int(result["code"].int)
        let code: String
        switch result["message"].stringValue {
        case "API_ID_INVALID", "API_ID_PUBLISHED_FLOOD": code = "TELEGRAM_API_INVALID"
        case "PHONE_NUMBER_INVALID": code = "TELEGRAM_PHONE_INVALID"
        case "PHONE_CODE_INVALID", "PHONE_CODE_EXPIRED", "EMAIL_VERIFY_EXPIRED", "CODE_INVALID":
            code = "TELEGRAM_CODE_INVALID"
        case "PASSWORD_HASH_INVALID": code = "TELEGRAM_PASSWORD_INVALID"
        default: code = status == 429 ? "TELEGRAM_LIMIT" : "TD_ERROR"
        }
        return PingVelaError(code, status: status)
    }
    private var revision = UUID().uuidString
    private var observers: [UUID: CheckedContinuation<String, Error>] = [:]

    func notifyChange() {
        revision = UUID().uuidString
        let waiting = observers.values
        observers.removeAll()
        for observer in waiting { observer.resume(returning: revision) }
    }
    private func finishObservation(_ id: UUID, cancelled: Bool) {
        guard let observer = observers.removeValue(forKey: id) else { return }
        if cancelled { observer.resume(throwing: CancellationError()) }
        else { observer.resume(returning: revision) }
    }
    func changes(since: String, wait: Int64) async throws -> String {
        guard !closed else { throw PingVelaError("CLOSED") }
        guard (0...20000).contains(wait) else { throw PingVelaError("INVALID_INPUT") }
        try Task.checkCancellation()
        start()
        guard since == revision && wait > 0 else { return revision }
        let id = UUID()
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(wait))) { [weak self] in
            Task { await self?.finishObservation(id, cancelled: false) }
        }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { observers[id] = $0 }
        }, onCancel: { Task { await self.finishObservation(id, cancelled: true) } })
    }
    private var sent: [Int64: Bool] = [:]
    private var sendWaiters: [Int64: CheckedContinuation<Bool?, Never>] = [:]

    public init(client: any TDJSONClient) { self.client = client }

    private func start() {
        guard pump == nil, !closed else { return }
        pump = Task { [weak self] in await self?.receiveLoop() }
    }
    private func receiveLoop() async {
        while !closed && !Task.isCancelled {
            do {
                if let data = try await client.receive(),
                   case .object(var obj) = try JSONDecoder().decode(TDValue.self, from: data) {
                    let result = TDValue.object(obj)
                    let type = result["@type"].stringValue
                    if type == "updateConnectionState" { networkState = result["state"]["@type"].stringValue }
                    if type.hasPrefix("updateChat") || type.hasPrefix("updateMessage") ||
                        ["updateNewMessage", "updateDeleteMessages", "updateNewChat", "updateUser",
                         "updateConnectionState", "updateAuthorizationState"].contains(type) {
                        notifyChange()
                    }
                    if type == "updateMessageSendSucceeded" || type == "updateMessageSendFailed" {
                        let id = result["old_message_id"].int
                        let success = type == "updateMessageSendSucceeded"
                        if let waiter = sendWaiters.removeValue(forKey: id) { waiter.resume(returning: success) }
                        else {
                            if sent.count >= 256 { sent.removeAll() }
                            sent[id] = success
                        }
                    }
                    if let id = obj.removeValue(forKey: "@extra")?.stringValue,
                       let continuation = pending.removeValue(forKey: id) {
                        if type == "error" {
                            continuation.resume(throwing: failure(result))
                        } else { continuation.resume(returning: TDValue.object(obj)) }
                    }
                }
                await Task.yield()
            } catch {
                if closed { break }
                let waiting = pending.values
                pending.removeAll()
                for continuation in waiting { continuation.resume(throwing: PingVelaError("TD_CONNECTION_ERROR")) }
                await close()
            }
        }
    }
    private func expire(_ id: String) {
        pending.removeValue(forKey: id)?.resume(throwing: PingVelaError("TIMEOUT"))
    }
    private func cancel(_ id: String) {
        pending.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
    public func call(_ method: String, _ fields: [String: TDValue] = [:]) async throws -> TDValue {
        guard !closed else { throw PingVelaError("CLOSED") }
        try Task.checkCancellation()
        start()
        let id = UUID().uuidString
        var obj = fields
        obj["@type"] = .string(method)
        obj["@extra"] = .string(id)
        let data = try JSONEncoder().encode(TDValue.object(obj))
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                Task {
                    guard pending[id] != nil else { return }
                    do { try await client.send(data) }
                    catch { pending.removeValue(forKey: id)?.resume(throwing: error) }
                }
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    await self?.expire(id)
                }
                if Task.isCancelled { cancel(id) }
            }
        }, onCancel: { Task { await self.cancel(id) } })
    }
    /// Wait for TDLib to finish consuming a local upload. False includes connection shutdown or timeout.
    public func waitForSend(_ id: Int64) async -> Bool? {
        if let result = sent.removeValue(forKey: id) { return result }
        guard !closed else { return nil }
        return await withCheckedContinuation { continuation in
            sendWaiters[id] = continuation
            Task {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                self.expireSend(id)
            }
        }
    }
    private func expireSend(_ id: Int64) {
        sendWaiters.removeValue(forKey: id)?.resume(returning: nil)
    }
    public func close() async {
        guard !closed else { return }
        closed = true
        pump?.cancel()
        for observer in observers.values { observer.resume(throwing: PingVelaError("CLOSED")) }
        observers.removeAll()
        for waiter in sendWaiters.values { waiter.resume(returning: nil) }
        sendWaiters.removeAll()
        let waiting = pending.values
        pending.removeAll()
        for continuation in waiting { continuation.resume(throwing: PingVelaError("CLOSED")) }
        await client.close()
    }
}
