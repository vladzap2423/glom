import Foundation
import PingVela
import XCTest

@testable import PingVelaMac

final class AttachmentTransferTests: XCTestCase {
  func testInterruptedOrShortExportKeepsOriginalAndSuccessfulExportReplacesIt() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("пример.pdf")
    let original = Data("original".utf8)
    let replacement = Data("new".utf8)
    try original.write(to: file)
    for cancel in [true, false] {
      do {
        try await AttachmentTransfer.save(to: file) { handle in
          try handle.write(contentsOf: replacement)
          if cancel { throw CancellationError() }
          return 4
        }
        XCTFail("incomplete export succeeded")
      } catch is CancellationError { XCTAssertTrue(cancel) }
      catch let error as PingVelaError { XCTAssertEqual(error.code, "TRANSFER_INCOMPLETE") }
      XCTAssertEqual(try Data(contentsOf: file), original)
    }
    try await AttachmentTransfer.save(to: file) { handle in
      try handle.write(contentsOf: replacement)
      return 3
    }
    XCTAssertEqual(try Data(contentsOf: file), replacement)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["пример.pdf"])
  }

  @MainActor func testRecoveryDoesNotSendOrCrossAccounts() async throws {
    let fixture = TransferFixture()
    let direct = try GoBridgeTransport(provider: .max, slot: UUID(), client: fixture)
    let another = try GoBridgeTransport(provider: .max, slot: UUID(), client: TransferFixture())
    defer { try? direct.close(); try? another.close() }
    let shelf = TransferShelf()
    await shelf.open(direct)
    await shelf.open(direct)
    XCTAssertEqual(fixture.calls, ["transferList"])
    XCTAssertEqual(shelf.jobs.count, 2)
    let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: output) }
    let uncertain = try XCTUnwrap(shelf.jobs.first { $0.state == "uncertain" })
    do {
      try await shelf.act(uncertain, via: direct, url: output)
      XCTFail("attempted to repeat an uncertain send")
    } catch let error as PingVelaError { XCTAssertEqual(error.code, "TRANSFER_STATE") }
    do {
      try await shelf.act(uncertain, via: another, url: nil)
      XCTFail("cross-account recovery")
    } catch let error as PingVelaError { XCTAssertEqual(error.code, "TRANSFER_BUSY") }
    XCTAssertEqual(fixture.calls, ["transferList"])
    try await shelf.save(to: output, via: direct, key: "chat", id: "doc", index: 1)
    XCTAssertEqual(try Data(contentsOf: output), Data("abc".utf8))
    XCTAssertEqual(fixture.calls, ["transferList", "transferStatus", "transferResume", "downloadChunk", "transferClose"])
    XCTAssertEqual(shelf.jobs.map(\.state), ["uncertain"])
  }

  func testLargeFileUsesBoundedChunksAndPreservesCaptionAndReply() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
    let fixture = TransferFixture()
    let direct = try GoBridgeTransport(provider: .whatsapp, slot: UUID(), client: fixture)
    defer { try? direct.close() }
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: UInt64(fixture.length))
    try handle.close()
    try await AttachmentTransfer.send(file, via: direct, key: "chat", caption: "caption",
      reply: "reply", kind: .document)
    XCTAssertEqual(fixture.bytes, fixture.length)
    XCTAssertEqual(fixture.calls.filter { $0 == "uploadChunk" }.count, 97)
    XCTAssertEqual(fixture.calls.filter { $0 == "uploadFinish" }.count, 1)
    XCTAssertEqual(fixture.calls.last, "transferClose")
  }
}

private final class TransferFixture: MobileBridgeClient, @unchecked Sendable {
  let length = 24 * 1024 * 1024 + 1
  private(set) var calls: [String] = []
  private(set) var bytes = 0

  func call(_ operation: String, inputJSON: String) throws -> String {
    calls.append(operation)
    let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String:Any])
    let ready = #"{"transferId":"d","state":"ready","size":3,"bytes":3,"chunkSize":262144,"direction":"download","resumable":true,"key":"chat","id":"doc","index":1,"prefixSha256":"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"}"#
    let staging = #"{"transferId":"u","state":"staging","size":\#(length),"bytes":\#(bytes),"chunkSize":262144}"#
    switch operation {
    case "transferList":
      return #"[\#(ready),{"transferId":"q","state":"uncertain","size":3,"bytes":3,"chunkSize":262144,"direction":"upload","key":"chat","resumable":true}]"#
    case "transferStatus", "transferResume":
      XCTAssertEqual(input["transferId"] as? String, "d")
      return ready
    case "downloadChunk": return #"{"offset":0,"base64":"YWJj","eof":true}"#
    case "uploadStart":
      XCTAssertEqual(input["size"] as? Int, length)
      XCTAssertEqual(input["reply"] as? String, "reply")
      XCTAssertEqual(input["caption"] as? String, "caption")
      XCTAssertEqual(input["kind"] as? String, "document")
      return staging
    case "uploadChunk":
      XCTAssertEqual(input["offset"] as? Int, bytes)
      let count = try XCTUnwrap(Data(base64Encoded: input["base64"] as? String ?? "")).count
      XCTAssertLessThanOrEqual(count, 262144)
      bytes += count
      return #"{"transferId":"u","state":"staging","size":\#(length),"bytes":\#(bytes),"chunkSize":262144}"#
    case "uploadFinish":
      return #"{"transferId":"u","state":"sent","size":\#(length),"bytes":\#(bytes),"chunkSize":262144,"result":{"note":"accepted"}}"#
    case "transferClose": return #"{"ok":true}"#
    default:
      XCTFail("unexpected operation")
      throw PingVelaError("INVALID_INPUT")
    }
  }

  func close() {}
}
