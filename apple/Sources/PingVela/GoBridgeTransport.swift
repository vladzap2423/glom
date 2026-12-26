import Foundation

/// Boundary implemented by the optional gomobile binding.
public protocol MobileBridgeClient: Sendable {
    func call(_ operation: String, inputJSON: String) throws -> String
    func close() throws
}

public enum MobileProvider: String, Sendable {
    case max = "MAX"
    case whatsapp = "WhatsApp"
    case telegram = "Telegram"
}

/// One independent local profile. Keep the transport alive until all requests finish.
public final class GoBridgeTransport: PingVelaTransport, @unchecked Sendable {
    public let slot: UUID
    public let provider: MobileProvider
    private let client: any MobileBridgeClient
    private let condition = NSCondition()
    private var active = 0
    private var closed = false

    public init(provider: MobileProvider, slot: UUID, client: any MobileBridgeClient) throws {
        guard slot.uuidString != "00000000-0000-0000-0000-000000000000" else {
            throw PingVelaError("INVALID_CONFIG")
        }
        self.provider = provider
        self.slot = slot
        self.client = client
    }

    /// The factory opens the optional generated bridge and must copy the key during the call.
    public convenience init(provider: MobileProvider, directory: URL, slot: UUID, key: Data,
        open: (String, String, String, Data) throws -> any MobileBridgeClient) throws {
        guard provider != .telegram, directory.isFileURL, directory.path.hasPrefix("/"), key.count == 32,
              slot.uuidString != "00000000-0000-0000-0000-000000000000" else {
            throw PingVelaError("INVALID_CONFIG")
        }
        let client: any MobileBridgeClient
        do { client = try open(provider.rawValue, directory.path, slot.uuidString.lowercased(), key) }
        catch { throw PingVelaError("BRIDGE_ERROR") }
        try self.init(provider: provider, slot: slot, client: client)
    }

    private func acquire() throws {
        condition.lock()
        defer { condition.unlock() }
        guard !closed else { throw PingVelaError("BRIDGE_CLOSED") }
        active += 1
    }
    private func release() {
        condition.lock()
        active -= 1
        if active == 0 { condition.broadcast() }
        condition.unlock()
    }

    public static func bridgeFailure(operation: String, code: String) -> PingVelaError {
        if operation == "auth", ["TELEGRAM_AUTH_UNSUPPORTED", "TELEGRAM_PHONE_INVALID",
             "PHONE_NUMBER_INVALID", "TELEGRAM_SERVER_ERROR", "RATE_LIMITED", "OFFLINE",
             "API_ID_INVALID", "API_ID_PUBLISHED_FLOOD", "NOT_AUTHORIZED", "TRANSFER_BUSY"].contains(code) {
            return PingVelaError(code)
        }
        if ["transferList", "transferResume", "uploadStart", "uploadChunk", "uploadFinish", "downloadStart", "downloadChunk",
            "transferStatus", "transferCancel", "transferClose"].contains(operation),
           ["TRANSFER_RESUME_REQUIRED", "ATTACHMENT_CHANGED", "TRANSFER_STORAGE", "NOT_AUTHORIZED", "TRANSFER_BUSY", "TRANSFER_STATE", "TRANSFER_NOT_FOUND", "TRANSFER_INCOMPLETE",
            "TRANSFER_OFFSET", "TOO_LARGE", "INVALID_INPUT", "RESTORED_READ_ONLY", "UNSUPPORTED"].contains(code) {
            return PingVelaError(code)
        }
        // Forwarding failures are rendered per recipient. Only relay known
        // provider codes; never pass through arbitrary remote descriptions.
        if operation == "command" {
            switch code {
            case "MAX_FORWARD_DENIED", "MAX_FORWARD_SOURCE", "MAX_FORWARD_MISSING",
                 "MAX_FORWARD_TARGET", "MAX_FORWARD_FORMAT", "MAX_FORWARD_REJECTED",
                 "MAX_LIMIT", "UNSUPPORTED_MESSAGE", "SEND_UNCONFIRMED":
                return PingVelaError(code)
            default: break
            }
        }
        if operation == "markRead" {
            switch code {
            case "MAX_READ_CONNECTION", "MAX_READ_REJECTED", "MAX_READ_LIMIT", "MAX_READ_ID",
                 "MAX_READ_RESPONSE", "MAX_READ_STORAGE", "CHANGED_CHAT":
                return PingVelaError(code)
            default: break
            }
        }
        if ["enqueue", "cancelQueued", "resolveQueued", "outbox"].contains(operation) {
            switch code {
            case "OUTBOX_ID_CONFLICT", "OUTBOX_STATE_CONFLICT", "OUTBOX_NOT_FOUND",
                 "INVALID_INPUT", "RESTORED_READ_ONLY":
                return PingVelaError(code)
            default: break
            }
        }
        return PingVelaError("BRIDGE_ERROR")
    }

    private func perform(path: String, body: Data) throws -> Data {
        try acquire()
        defer { release() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == "v1" else { throw PingVelaError("INVALID_INPUT") }
        let operation: String
        if parts.count == 2 {
            operation = parts[1]
        } else if parts.count == 3 && parts[1] == "accounts" {
            operation = parts[2]
            if operation == "list" {
                return try JSONSerialization.data(withJSONObject: [
                    ["id": slot.uuidString.lowercased(), "source": provider.rawValue]
                ])
            }
            if operation == "create" { throw PingVelaError("UNSUPPORTED_OPERATION") }
        } else if parts.count == 4 && parts[1] == "accounts" {
            guard parts[2] == slot.uuidString.lowercased() else { throw PingVelaError("ACCOUNT_NOT_FOUND") }
            operation = parts[3]
        } else { throw PingVelaError("INVALID_INPUT") }
        guard operation.range(of: #"^[a-zA-Z]+$"#, options: .regularExpression) != nil,
              let json = String(data: body, encoding: .utf8) else { throw PingVelaError("INVALID_INPUT") }
        let result: String
        do { result = try client.call(operation, inputJSON: json) }
        catch let err as PingVelaError { throw Self.bridgeFailure(operation: operation, code: err.code) }
        catch { throw PingVelaError("BRIDGE_ERROR") }
        guard let bytes = result.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed])) != nil else {
            throw PingVelaError("INVALID_RESPONSE")
        }
        return bytes
    }

    public func request(path: String, body: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try self.perform(path: path, body: body)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Waits for active calls to finish, then closes the Go client. Call off the main thread.
    public func close() throws {
        condition.lock()
        if closed { condition.unlock(); return }
        closed = true
        while active != 0 { condition.wait() }
        condition.unlock()
        do { try client.close() }
        catch { throw PingVelaError("BRIDGE_ERROR") }
    }
}
