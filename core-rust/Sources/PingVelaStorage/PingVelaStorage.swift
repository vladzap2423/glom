import CPingVelaCore
import Foundation

public enum PingVelaStorageError: Error, Equatable {
    case incompatibleABI
    case invalidArguments
    case openFailed(Int32)
    case callFailed
    case rejected(String)
}

public struct StorageCursor: Codable, Equatable, Sendable {
    public let t: Int64
    public let row: Int64
}

public struct StorageMessage<Metadata: Codable>: Decodable {
    public let chat: String
    public let id: String
    public let t: Int64
    public let row: Int64
    public let author: String
    public let body: String
    public let meta: Metadata?

    public var cursor: StorageCursor { StorageCursor(t: t, row: row) }
}

public struct StorageMessageInput<Metadata: Codable>: Encodable {
    public let id: String
    public let t: Int64
    public let author: String
    public let body: String
    public let meta: Metadata?

    public init(id: String, t: Int64, author: String, body: String, meta: Metadata? = nil) {
        self.id = id
        self.t = t
        self.author = author
        self.body = body
        self.meta = meta
    }
}

public struct StoragePage<Metadata: Codable>: Decodable {
    public let messages: [StorageMessage<Metadata>]
    public let next: StorageCursor?
}

public final class PingVelaStorage {
    private let handle: OpaquePointer

    public init(database: URL, account: String, key: Data) throws {
        guard pv_core_abi_version() == 1 else { throw PingVelaStorageError.incompatibleABI }
        guard database.isFileURL, !database.path.utf8.contains(0),
              !account.utf8.contains(0), key.count == 32 else {
            throw PingVelaStorageError.invalidArguments
        }

        var handle: OpaquePointer?
        let status = key.withUnsafeBytes { bytes in
            pv_core_open(database.path, account, bytes.bindMemory(to: UInt8.self).baseAddress, &handle)
        }
        guard status == 0, let handle else { throw PingVelaStorageError.openFailed(status) }
        self.handle = handle
    }

    deinit { pv_core_close(handle) }

    @discardableResult
    public func put<Metadata: Codable>(
        chat: String, messages: [StorageMessageInput<Metadata>]
    ) throws -> Int {
        let response: WriteResult = try call(WriteRequest(chat: chat, messages: messages))
        return response.written
    }

    public func history<Metadata: Codable>(
        chat: String, before: StorageCursor? = nil, take: UInt16? = nil
    ) throws -> StoragePage<Metadata> {
        try call(PageRequest(op: "history", chat: chat, query: nil, before: before, take: take))
    }

    public func search<Metadata: Codable>(
        _ query: String, chat: String? = nil, before: StorageCursor? = nil, take: UInt16? = nil
    ) throws -> StoragePage<Metadata> {
        try call(PageRequest(op: "search", chat: chat, query: query, before: before, take: take))
    }

    @discardableResult
    public func markRead(chat: String, id: String) throws -> Bool {
        let response: MarkResult = try call(ChatRequest(op: "mark_read", chat: chat, id: id))
        return response.advanced
    }

    public func readState(chat: String) throws -> StorageCursor? {
        let response: ReadResult = try call(ChatRequest(op: "read_state", chat: chat, id: nil))
        return response.cursor
    }

    private func call<Request: Encodable, Response: Decodable>(_ request: Request) throws -> Response {
        let encoded = try JSONEncoder().encode(request)
        let json = String(decoding: encoded, as: UTF8.self)
        guard let result = pv_core_call(handle, json) else { throw PingVelaStorageError.callFailed }
        defer { pv_core_free(result) }

        let bytes = Data(String(cString: result).utf8)
        let response = try JSONDecoder().decode(Envelope<Response>.self, from: bytes)
        guard response.ok, let data = response.data else {
            throw PingVelaStorageError.rejected(response.error ?? "unknown_error")
        }
        return data
    }
}

private struct Envelope<Response: Decodable>: Decodable {
    let ok: Bool
    var data: Response?
    var error: String?
}

private struct WriteRequest<Metadata: Codable>: Encodable {
    var op = "put"
    let chat: String
    let messages: [StorageMessageInput<Metadata>]
}

private struct PageRequest: Encodable {
    let op: String
    let chat: String?
    let query: String?
    let before: StorageCursor?
    let take: UInt16?
}

private struct ChatRequest: Encodable {
    let op: String
    let chat: String
    let id: String?
}

private struct WriteResult: Decodable { let written: Int }
private struct MarkResult: Decodable { let advanced: Bool }
private struct ReadResult: Decodable { let cursor: StorageCursor? }
