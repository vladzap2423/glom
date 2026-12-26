import CryptoKit
import XCTest
@testable import PingVela

private final class FakeTransferClient: MobileBridgeClient, @unchecked Sendable {
    var data = Data()
    var uncertain = false
    var corrupt = false
    var recoveryState = "ready"
    var operations: [String] = []

    func close() throws {}
    func call(_ operation: String, inputJSON: String) throws -> String {
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any])
        operations.append(operation)
        if !operation.hasSuffix("Start") && operation != "transferList" { XCTAssertEqual(input["transferId"] as? String, "job") }
        var response: [String: Any] = ["transferId": "job", "size": 3, "chunkSize": 2,
                                       "state": "staging", "bytes": 0]
        switch operation {
        case "uploadStart": data.removeAll()
        case "uploadChunk":
            XCTAssertEqual(input["offset"] as? Int, data.count)
            let encoded = try XCTUnwrap(input["base64"] as? String)
            data.append(try XCTUnwrap(Data(base64Encoded: encoded)))
            response["bytes"] = data.count
        case "uploadFinish":
            response["state"] = uncertain ? "uncertain" : "sent"
            if !uncertain { response["result"] = ["note": "ok"] }
        case "downloadStart": response["state"] = "downloading"
        case "transferList", "transferStatus", "transferResume":
            let upload = ["staging", "uncertain"].contains(recoveryState)
            response["direction"] = upload ? "upload" : "download"
            response["state"] = recoveryState
            response["bytes"] = data.count
            response["key"] = "k"
            response["expiresAt"] = 1800000000000
            if operation == "transferList" {
                XCTAssertTrue(input.isEmpty)
                return String(decoding: try JSONSerialization.data(withJSONObject: [response]), as: UTF8.self)
            }
            if operation == "transferResume" {
                if recoveryState == "paused" {
                    response["state"] = "downloading"
                    recoveryState = "ready"
                } else {
                    let count = upload ? data.count : try XCTUnwrap(input["offset"] as? Int)
                    response["prefixSha256"] = SHA256.hash(data: data.prefix(count)).map { String(format: "%02x", $0) }.joined()
                }
            }
        case "downloadChunk":
            let offset = try XCTUnwrap(input["offset"] as? Int)
            let end = min(offset + 2, data.count)
            response = ["offset": offset, "base64": data[offset..<end].base64EncodedString(),
                        "eof": corrupt || end == data.count]
        case "transferCancel": response["state"] = "cancelled"
        case "transferClose": return "{}"
        default: throw PingVelaError("UNEXPECTED_CALL")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self)
    }
}

final class DirectTransfersTests: XCTestCase {
    func testStreamAndCleanup() async throws {
        let client = FakeTransferClient()
        let bridge = try GoBridgeTransport(provider: .telegram, slot: UUID(), client: client)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bytes = Data([1, 2, 3])
        try bytes.write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let file = try FileHandle(forUpdating: path)
        defer { try? file.close() }
        let receipt = try await bridge.uploadStream(key: "k", name: "f", source: file, size: 3) {
            XCTAssertEqual($0.total, 3)
        }
        XCTAssertEqual(receipt.note, "ok")
        XCTAssertEqual(client.data, bytes)
        try file.truncate(atOffset: 0)
        let count = try await bridge.downloadStream(key: "k", id: "m", destination: file)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(try Data(contentsOf: path), bytes)
        client.corrupt = true
        do {
            _ = try await bridge.downloadStream(key: "k", id: "m", destination: file)
            XCTFail("Malformed EOF accepted")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("TRANSFER_OFFSET")) }
        XCTAssertEqual(try file.offset(), 3)
        client.uncertain = true
        try file.seek(toOffset: 0)
        do {
            _ = try await bridge.uploadStream(key: "k", name: "f", source: file, size: 3)
            XCTFail("Unknown delivery reported as sent")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("SEND_UNCONFIRMED")) }
        try file.seek(toOffset: 0)
        let upload = Task {
            try await bridge.uploadStream(key: "k", name: "f", source: file, size: 3) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { _ = try await upload.value; XCTFail("Cancellation ignored") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(client.operations.filter { $0 == "transferClose" }.count, 5)
        XCTAssertEqual(client.operations.filter { $0 == "uploadFinish" }.count, 2)
        XCTAssertEqual(client.operations.suffix(2), ["transferCancel", "transferClose"])
    }

    func testUploadRecoveryAndUncertainOutcome() async throws {
        let client = FakeTransferClient()
        let bridge = try GoBridgeTransport(provider: .telegram, slot: UUID(), client: client)
        client.recoveryState = "staging"
        client.data = Data([1])
        let jobs = try await bridge.listTransfers()
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(job.bytes, 1)
        XCTAssertEqual(job.direction, "upload")
        XCTAssertEqual(job.key, "k")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1, 2, 3]).write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let file = try FileHandle(forReadingFrom: path)
        defer { try? file.close() }
        client.data = Data([9])
        do {
            _ = try await bridge.resumeUpload(transferId: job.transferId, source: file)
            XCTFail("Unrelated prefix accepted")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("TRANSFER_PREFIX_MISMATCH")) }
        XCTAssertEqual(client.operations, ["transferList", "transferStatus", "transferResume"])
        client.data = Data([1])
        let result = try await bridge.resumeUpload(transferId: job.transferId, source: file)
        XCTAssertEqual(result.note, "ok")
        XCTAssertEqual(client.data, Data([1, 2, 3]))
        client.recoveryState = "uncertain"
        client.operations.removeAll()
        do {
            _ = try await bridge.resumeUpload(transferId: job.transferId, source: file)
            XCTFail("Unknown delivery retried")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("SEND_UNCONFIRMED")) }
        XCTAssertEqual(client.operations, ["transferStatus"])
        try await bridge.discardTransfer(transferId: job.transferId)
        XCTAssertEqual(client.operations.suffix(2), ["transferCancel", "transferClose"])
    }

    func testPausedDownloadRecovery() async throws {
        let client = FakeTransferClient()
        let bridge = try GoBridgeTransport(provider: .telegram, slot: UUID(), client: client)
        client.recoveryState = "paused"
        client.data = Data([1, 2, 3])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([9]).write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let file = try FileHandle(forUpdating: path)
        defer { try? file.close() }
        do {
            _ = try await bridge.resumeDownload(transferId: "job", destination: file)
            XCTFail("Mismatched output accepted")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("TRANSFER_PREFIX_MISMATCH")) }
        XCTAssertEqual(client.operations, ["transferStatus", "transferResume", "transferStatus", "transferResume"])
        XCTAssertEqual(try Data(contentsOf: path), Data([9]))
        try file.seek(toOffset: 0)
        try file.write(contentsOf: Data([1]))
        let count = try await bridge.resumeDownload(transferId: "job", destination: file)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(try Data(contentsOf: path), client.data)
        XCTAssertEqual(client.operations.suffix(2), ["downloadChunk", "transferClose"])
    }
}
