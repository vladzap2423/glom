import CryptoKit
import Foundation

public struct TransferProgress: Sendable {
    public let state: String
    public let bytes: Int64
    public let total: Int64?
}

private let maxMedia: Int64 = 256 << 20
private let maxChunk = 256 << 10

public struct TransferStatus: Decodable, Sendable {
    public let transferId: String
    public let state: String
    public let size: Int64
    public let bytes: Int64
    public let chunkSize: Int
    public let error: String?
    public let result: Note?
    public let direction: String?
    public let key: String?
    public let name: String?
    public let id: String?
    public let index: Int?
    public let kind: String?
    public let resumable: Bool?
    /// Unix milliseconds. Older bridge versions omit recovery metadata.
    public let expiresAt: Int64?
    fileprivate let prefixSha256: String?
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

    private func poll(_ id: String) async throws -> TransferStatus {
        try await Task.sleep(nanoseconds: 200_000_000)
        return try await transferCall("transferStatus", ["transferId": id])
    }

    // The worker can still own its scratch file after cancellation. Cleanup must
    // run independently of cancellation of the caller's task.
    private func releaseTransfer(_ id: String, cancel: Bool) async -> TransferStatus? {
        await Task.detached {
            let input = ["transferId": id]
            var status: TransferStatus?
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

    /// Includes terminal outcomes so the caller can reconcile interrupted sends.
    public func listTransfers() async throws -> [TransferStatus] {
        try await transferCall("transferList", [:])
    }

    /// Explicitly cancel and remove the local job, including any saved receipt.
    public func discardTransfer(transferId: String) async throws {
        let input = ["transferId": transferId]
        let _: TransferStatus = try await transferCall("transferCancel", input)
        _ = try await request(path: "v1/transferClose", body: JSONEncoder().encode(input))
    }

    private func checkedStatus(_ id: String, direction: String) async throws -> TransferStatus {
        try Task.checkCancellation()
        let status: TransferStatus = try await transferCall("transferStatus", ["transferId": id])
        guard status.transferId == id, status.direction == direction else { throw PingVelaError("TRANSFER_STATE") }
        return status
    }

    private func verifyPrefix(_ file: FileHandle, count: Int64, digest: String?) throws {
        guard (0...maxMedia).contains(count), let digest else { throw PingVelaError("INVALID_RESPONSE") }
        try file.seek(toOffset: 0)
        var hash = SHA256()
        var remaining = Int(count)
        while remaining > 0 {
            try Task.checkCancellation()
            guard let part = try file.read(upToCount: min(maxChunk, remaining)), !part.isEmpty else {
                throw PingVelaError("TRANSFER_INCOMPLETE")
            }
            hash.update(data: part)
            remaining -= part.count
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
            throw PingVelaError("TRANSFER_PREFIX_MISMATCH")
        }
    }

    /// Supply the entire original seekable file. Failed recovery leaves the job available for inspection.
    public func resumeUpload(transferId: String, source: FileHandle,
                             progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> Note {
        let status = try await checkedStatus(transferId, direction: "upload")
        switch status.state {
        case "sending", "sent":
            return try await receipt(status, id: transferId, size: status.size, progress: progress)
        case "uncertain": throw PingVelaError("SEND_UNCONFIRMED")
        case "staging":
            guard (1...maxMedia).contains(status.size), try source.seekToEnd() == UInt64(status.size) else {
                throw PingVelaError("TRANSFER_INCOMPLETE")
            }
        default: throw PingVelaError("TRANSFER_STATE")
        }
        let start: TransferStatus = try await transferCall("transferResume", ["transferId": transferId])
        guard start.transferId == transferId, start.direction == "upload", start.state == "staging",
              start.size == status.size, (0...start.size).contains(start.bytes) else {
            throw PingVelaError(start.state == "uncertain" ? "SEND_UNCONFIRMED" : "TRANSFER_STATE")
        }
        try verifyPrefix(source, count: start.bytes, digest: start.prefixSha256)
        return try await sendStream(start, source: source, size: start.size, recovering: true, progress: progress)
    }

    private func receipt(_ initial: TransferStatus, id: String, size: Int64,
                              progress: (@Sendable (TransferProgress) -> Void)?) async throws -> Note {
        var status = initial
        while status.transferId == id && status.state == "sending" {
            progress?(.init(state: "sending", bytes: status.bytes, total: size))
            status = try await poll(id)
        }
        guard status.transferId == id, status.state == "sent", let result = status.result else { throw PingVelaError("SEND_UNCONFIRMED") }
        _ = await releaseTransfer(id, cancel: false)
        return result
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
        let start: TransferStatus = try await transferCall("uploadStart", input)
        return try await sendStream(start, source: source, size: size, recovering: false, progress: progress)
    }

    private func sendStream(_ start: TransferStatus, source: FileHandle, size: Int64, recovering: Bool,
                            progress: (@Sendable (TransferProgress) -> Void)?) async throws -> Note {
        let id = start.transferId
        var finishing = false
        do {
            guard start.state == "staging", (1...maxChunk).contains(start.chunkSize) else {
                throw PingVelaError("INVALID_RESPONSE")
            }
            var offset = recovering ? start.bytes : 0
            while offset < size {
                try Task.checkCancellation()
                let count = min(start.chunkSize, Int(size - offset))
                guard let data = try source.read(upToCount: count), !data.isEmpty else {
                    throw PingVelaError("TRANSFER_INCOMPLETE")
                }
                let ack: TransferStatus = try await transferCall("uploadChunk", [
                    "transferId": id, "offset": offset, "base64": data.base64EncodedString()
                ])
                offset += Int64(data.count)
                guard ack.state == "staging", ack.bytes == offset else { throw PingVelaError("TRANSFER_OFFSET") }
                progress?(.init(state: "staging", bytes: offset, total: size))
            }
            try Task.checkCancellation()
            finishing = true
            let status: TransferStatus = try await transferCall("uploadFinish", ["transferId": id])
            return try await receipt(status, id: id, size: size, progress: progress)
        } catch {
            if recovering {
                if finishing { throw PingVelaError("SEND_UNCONFIRMED") }
                throw error
            }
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
        let status: TransferStatus = try await transferCall("downloadStart", ["key": key, "id": id, "index": index])
        do {
            return try await copyStream(status, destination: destination, progress: progress)
        } catch let error as PingVelaError where error.code == "DOWNLOAD_INTERRUPTED" {
            throw error // Retain the checkpoint for listTransfers/resumeDownload.
        } catch {
            _ = await releaseTransfer(status.transferId, cancel: true)
            throw error
        }
    }

    /// The destination must be a readable, writable seekable file containing just the saved prefix.
    public func resumeDownload(transferId: String, destination: FileHandle,
                               progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> Int64 {
        let status = try await checkedStatus(transferId, direction: "download")
        guard ["paused", "downloading", "ready"].contains(status.state) else { throw PingVelaError("TRANSFER_STATE") }
        let length = try destination.seekToEnd()
        guard length <= maxMedia else { throw PingVelaError("TOO_LARGE") }
        let input: [String: Any] = ["transferId": transferId, "offset": length]
        let start: TransferStatus = try await transferCall("transferResume", input)
        guard start.transferId == transferId, start.direction == "download" else { throw PingVelaError("INVALID_RESPONSE") }
        return try await copyStream(start, destination: destination, prefix: Int64(length), progress: progress)
    }

    private func copyStream(_ start: TransferStatus, destination: FileHandle, prefix: Int64? = nil,
                            progress: (@Sendable (TransferProgress) -> Void)?) async throws -> Int64 {
        let handle = start.transferId
        var status = start
        while status.state == "downloading" {
            progress?(.init(state: "downloading", bytes: status.bytes, total: nil))
            status = try await poll(handle)
        }
        if let prefix, start.state == "downloading", status.state == "ready" {
            status = try await transferCall("transferResume", ["transferId": handle, "offset": prefix])
        }
        guard status.state == "ready" else {
            if status.state == "paused" { throw PingVelaError("DOWNLOAD_INTERRUPTED") }
            switch status.error {
            case "TOO_LARGE": throw PingVelaError("TOO_LARGE")
            case "DOWNLOAD_FAILED": throw PingVelaError("DOWNLOAD_FAILED")
            default: throw PingVelaError(status.state == "cancelled" ? "DOWNLOAD_CANCELLED" : "DOWNLOAD_FAILED")
            }
        }
        guard (1...maxMedia).contains(status.size), (1...maxChunk).contains(status.chunkSize) else {
            throw PingVelaError("INVALID_RESPONSE")
        }
        if let prefix {
            guard status.transferId == handle, status.direction == "download", prefix <= status.size else {
                throw PingVelaError("TRANSFER_OFFSET")
            }
            try verifyPrefix(destination, count: prefix, digest: status.prefixSha256)
        }
        var offset = prefix ?? 0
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
    }
}
