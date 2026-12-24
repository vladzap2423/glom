import Foundation
import PingVela
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// One TDLib JSON client per account. Only the transport may call receive.
public protocol TDJSONClient: Sendable {
    func send(_ json: Data) async throws
    func receive() async throws -> Data?
    func close() async
}

public enum TDValue: Codable, Sendable, Equatable {
    case object([String: TDValue]), array([TDValue]), string(String), integer(Int64), number(Double), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let x = try? c.decode(Bool.self) { self = .bool(x) }
        else if let x = try? c.decode(Int64.self) { self = .integer(x) }
        else if let x = try? c.decode(Double.self) { self = .number(x) }
        else if let x = try? c.decode(String.self) { self = .string(x) }
        else if let x = try? c.decode([String: TDValue].self) { self = .object(x) }
        else { self = .array(try c.decode([TDValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let x): try c.encode(x)
        case .array(let x): try c.encode(x)
        case .string(let x): try c.encode(x)
        case .integer(let x): try c.encode(x)
        case .number(let x): try c.encode(x)
        case .bool(let x): try c.encode(x)
        case .null: try c.encodeNil()
        }
    }
    public subscript(_ key: String) -> TDValue {
        if case .object(let x) = self { return x[key] ?? .null }
        return .null
    }
    public var stringValue: String { if case .string(let x) = self { return x }; return "" }
    var int: Int64 { if case .integer(let x) = self { return x }; return Int64(stringValue) ?? 0 }
    var array: [TDValue] { if case .array(let x) = self { return x }; return [] }
}

/// Loads an already packaged TDLib library. On iOS pass nil for symbols linked into the app.
public final class NativeTDJSONClient: TDJSONClient, @unchecked Sendable {
    private typealias Create = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias Send = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    private typealias Receive = @convention(c) (UnsafeMutableRawPointer?, Double) -> UnsafePointer<CChar>?
    private typealias Destroy = @convention(c) (UnsafeMutableRawPointer?) -> Void
    private let library: UnsafeMutableRawPointer
    private let client: UnsafeMutableRawPointer
    private let sendFn: Send
    private let receiveFn: Receive
    private let destroyFn: Destroy
    private let lock = NSCondition()
    private var closed = false
    private var activeReceives = 0

    public init(libraryPath: String? = nil) throws {
        guard let lib = dlopen(libraryPath, RTLD_NOW | RTLD_LOCAL) else { throw PingVelaError("TDLIB_UNAVAILABLE") }
        typealias Execute = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> UnsafePointer<CChar>?
        if let execute = dlsym(lib, "td_json_client_execute") {
            _ = #"{"@type":"setLogVerbosityLevel","new_verbosity_level":0}"#.withCString {
                unsafeBitCast(execute, to: Execute.self)(nil, $0)
            }
        }
        guard let c = dlsym(lib, "td_json_client_create"), let s = dlsym(lib, "td_json_client_send"),
              let r = dlsym(lib, "td_json_client_receive"), let d = dlsym(lib, "td_json_client_destroy"),
              let ptr = unsafeBitCast(c, to: Create.self)() else {
            dlclose(lib); throw PingVelaError("TDLIB_UNAVAILABLE")
        }
        library = lib; client = ptr
        sendFn = unsafeBitCast(s, to: Send.self)
        receiveFn = unsafeBitCast(r, to: Receive.self)
        destroyFn = unsafeBitCast(d, to: Destroy.self)
    }
    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try body()
    }
    public func send(_ json: Data) async throws {
        try withLock {
            guard !closed, let str = String(data: json, encoding: .utf8) else { throw PingVelaError("CLOSED") }
            str.withCString { sendFn(client, $0) }
        }
    }
    public func receive() async throws -> Data? {
        let allowed = withLock {
            if closed { return false }
            activeReceives += 1
            return true
        }
        guard allowed else { return nil }
        let result = receiveFn(client, 0.1).map { Data(String(cString: $0).utf8) }
        withLock { activeReceives -= 1; lock.signal() }
        return result
    }
    private func dispose() {
        withLock {
            if !closed {
                closed = true
                while activeReceives > 0 { lock.wait() }
                destroyFn(client)
            }
        }
    }
    public func close() async { dispose() }
    deinit { dispose(); dlclose(library) }
}
