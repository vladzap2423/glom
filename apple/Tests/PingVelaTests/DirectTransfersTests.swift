import XCTest
@testable import PingVela

private final class FakeTransferClient: MobileBridgeClient, @unchecked Sendable {
    var data = Data()
    var uncertain = false
    var corrupt = false
    var operations: [String] = []

    func close() throws {}
    func call(_ operation: String, inputJSON: String) throws -> String {
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any])
        operations.append(operation)
        if !operation.hasSuffix("Start") { XCTAssertEqual(input["transferId"] as? String, "job") }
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
        case "transferStatus": response["state"] = "ready"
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
}
