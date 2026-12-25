import Foundation

public struct TransferProgress: Sendable {
    public let state: String
    public let bytes: Int64
    public let total: Int64?
}

private let maxMedia: Int64 = 256 << 20
private let maxChunk = 256 << 10

private struct Transfer: Decodable {
    let transferId: String
    let state: String
    let size: Int64
    let bytes: Int64
    let chunkSize: Int
    let error: String?
    let result: Note?
}

private struct Chunk: Decodable {
    let offset: Int64
    let base64: String
    let eof: Bool
}

extension GoBridgeTransport {
    private func transferCall<T: Decodable>(_ op: String, _ input: [String: Any]) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: input)
        let response = try await request(path: "v1/" + op, body: body)
        guard let decoded = try? JSONDecoder().decode(T.self, from: response) else {
            throw PingVelaError("INVALID_RESPONSE")
        }
        return decoded
    }

    private func poll(_ id: String) async throws -> Transfer {
        try await Task.sleep(nanoseconds: 200_000_000)
        return try await transferCall("transferStatus", ["transferId": id])
    }

    // The worker can still own its scratch file after cancellation. Cleanup must
    // run independently of cancellation of the caller's task.
    private func releaseTransfer(_ id: String, cancel: Bool) async -> Transfer? {
        await Task.detached {
            let input = ["transferId": id]
            var status: Transfer?
            if cancel {
                status = try? await self.transferCall("transferCancel", input)
                for _ in 0..<5 {
                    guard status?.state == "sending" || status?.state == "downloading" else { break }
                    status = try? await self.poll(id)
                }
            }
            _ = try? await self.request(path: "v1/transferClose", body: JSONEncoder().encode(input))
            return status
        }.value
    }

    /// Reads exactly size bytes from the current position. The caller owns the handle.
    /// A SEND_UNCONFIRMED error must never trigger an automatic retry.
    public func uploadStream(key: String, name: String, source: FileHandle, size: Int64,
                             caption: String? = nil, reply: String? = nil, kind: UploadKind? = nil,
                             duration: Double? = nil,
                             progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> Note {
        guard size > 0, !name.isEmpty, duration.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw PingVelaError("INVALID_INPUT") }
        guard size <= maxMedia else { throw PingVelaError("TOO_LARGE") }
        try Task.checkCancellation()
        var input: [String: Any] = ["key": key, "name": name, "size": size]
        input["caption"] = caption
        input["reply"] = reply
        input["kind"] = kind?.rawValue
        input["duration"] = duration
        let start: Transfer = try await transferCall("uploadStart", input)
        let id = start.transferId
        var finishing = false
        do {
            guard start.state == "staging", (1...maxChunk).contains(start.chunkSize) else {
                throw PingVelaError("INVALID_RESPONSE")
            }
            var offset: Int64 = 0
            while offset < size {
                try Task.checkCancellation()
                let count = min(start.chunkSize, Int(size - offset))
                guard let data = try source.read(upToCount: count), !data.isEmpty else {
                    throw PingVelaError("TRANSFER_INCOMPLETE")
                }
                let ack: Transfer = try await transferCall("uploadChunk", [
                    "transferId": id, "offset": offset, "base64": data.base64EncodedString()
                ])
                offset += Int64(data.count)
                guard ack.state == "staging", ack.bytes == offset else { throw PingVelaError("TRANSFER_OFFSET") }
                progress?(.init(state: "staging", bytes: offset, total: size))
            }
            try Task.checkCancellation()
            finishing = true
            var status: Transfer = try await transferCall("uploadFinish", ["transferId": id])
            while status.state == "sending" {
                progress?(.init(state: "sending", bytes: status.bytes, total: size))
                status = try await poll(id)
            }
            guard status.state == "sent", let result = status.result else { throw PingVelaError("SEND_UNCONFIRMED") }
            _ = await releaseTransfer(id, cancel: false)
            return result
        } catch {
            let final = await releaseTransfer(id, cancel: true)
            if !finishing || final?.state == "cancelled" { throw error }
            if final?.state == "sent", let result = final?.result { return result }
            throw PingVelaError("SEND_UNCONFIRMED")
        }
    }

    /// Writes at the current position. The caller owns the handle and any partial output on failure.
    public func downloadStream(key: String, id: String, destination: FileHandle, index: Int = 0,
                               progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> Int64 {
        guard index >= 0 else { throw PingVelaError("INVALID_INPUT") }
        try Task.checkCancellation()
        var status: Transfer = try await transferCall("downloadStart", ["key": key, "id": id, "index": index])
        let handle = status.transferId
        do {
            while status.state == "downloading" {
                progress?(.init(state: "downloading", bytes: status.bytes, total: nil))
                status = try await poll(handle)
            }
            guard status.state == "ready" else {
                switch status.error {
                case "TOO_LARGE": throw PingVelaError("TOO_LARGE")
                case "DOWNLOAD_FAILED": throw PingVelaError("DOWNLOAD_FAILED")
                default: throw PingVelaError(status.state == "cancelled" ? "DOWNLOAD_CANCELLED" : "DOWNLOAD_FAILED")
                }
            }
            guard (1...maxMedia).contains(status.size), (1...maxChunk).contains(status.chunkSize) else {
                throw PingVelaError("INVALID_RESPONSE")
            }
            var offset: Int64 = 0
            while offset < status.size {
                try Task.checkCancellation()
                let chunk: Chunk = try await transferCall("downloadChunk", ["transferId": handle, "offset": offset])
                let count = min(status.chunkSize, Int(status.size - offset))
                guard chunk.offset == offset, chunk.base64.utf8.count == (count + 2) / 3 * 4,
                      let bytes = Data(base64Encoded: chunk.base64), bytes.count == count,
                      chunk.eof == (offset + Int64(count) == status.size) else { throw PingVelaError("TRANSFER_OFFSET") }
                try Task.checkCancellation()
                try destination.write(contentsOf: bytes)
                offset += Int64(count)
                progress?(.init(state: "copying", bytes: offset, total: status.size))
            }
            _ = await releaseTransfer(handle, cancel: false)
            return offset
        } catch {
            _ = await releaseTransfer(handle, cancel: true)
            throw error
        }
    }
}
