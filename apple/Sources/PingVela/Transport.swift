import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct PingVelaError: Error, Equatable, Sendable {
    public let code: String
    public let status: Int
    public init(_ code: String, status: Int = 0) { self.code = code; self.status = status }
}

/// Requests and results are JSON values. Results contain the unwrapped data field.
public protocol PingVelaTransport: Sendable {
    func request(path: String, body: Data) async throws -> Data
}

public struct LocalTransport: PingVelaTransport {
    private let handler: @Sendable (String, Data) async throws -> Data
    public init(_ handler: @escaping @Sendable (String, Data) async throws -> Data) {
        self.handler = handler
    }
    public func request(path: String, body: Data) async throws -> Data {
        try await handler(path, body)
    }
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public final class HTTPTransport: PingVelaTransport, @unchecked Sendable {
    private let base: URL
    private let token: String
    private let session: URLSession

    public init(baseURL: URL, token: String, timeout: TimeInterval = 30,
                configuration: URLSessionConfiguration = .ephemeral) throws {
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(baseURL.host?.lowercased() ?? "")
        guard let scheme = baseURL.scheme?.lowercased(), baseURL.host != nil,
              scheme == "https" || (scheme == "http" && local),
              baseURL.user == nil, baseURL.password == nil, baseURL.query == nil,
              baseURL.fragment == nil, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !token.contains("\r"), !token.contains("\n"), timeout.isFinite, timeout > 0 else {
            throw PingVelaError("INVALID_CONFIG")
        }
        base = baseURL
        self.token = token
        let config = configuration.copy() as! URLSessionConfiguration
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: RedirectGuard(), delegateQueue: nil)
    }

    public func request(path: String, body: Data) async throws -> Data {
        // Paths originate in the client. Reject traversal and URL syntax for direct callers.
        guard path.range(of: #"^v1/(?:accounts/(?:[A-Fa-f0-9-]+/)?)?[a-zA-Z]+$"#,
                         options: .regularExpression) != nil else {
            throw PingVelaError("INVALID_INPUT")
        }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (bytes, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw PingVelaError("INVALID_RESPONSE") }
            let json = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
            guard (200..<300).contains(http.statusCode) else {
                throw PingVelaError(json?["error"] as? String ?? "HTTP_ERROR", status: http.statusCode)
            }
            guard let data = json?["data"], !(data is NSNull),
                  let result = try? JSONSerialization.data(withJSONObject: data, options: [.fragmentsAllowed]) else {
                throw PingVelaError("INVALID_RESPONSE", status: http.statusCode)
            }
            return result
        } catch let error as PingVelaError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw PingVelaError("TIMEOUT")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw PingVelaError("NETWORK_ERROR")
        }
    }
}
