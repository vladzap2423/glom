import XCTest
@testable import PingVela

private final class FakeBridge: MobileBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var closes = 0
    func call(_ operation: String, inputJSON: String) throws -> String {
        lock.lock(); defer { lock.unlock() }
        calls += 1
        guard operation == "send",
              let input = try JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: String],
              input["text"] == "hello" else { throw PingVelaError("BAD_TEST_INPUT") }
        return #"{"note":"ok","id":"m","receipt":"submitted"}"#
    }
    func close() throws { lock.lock(); closes += 1; lock.unlock() }
    func counts() -> (Int, Int) { lock.lock(); defer { lock.unlock() }; return (calls, closes) }
}

final class GoBridgeTransportTests: XCTestCase {
    func testOutboxReceiptAndSafeErrors() throws {
        let data = Data(#"{"requestId":"r","key":"k","text":"ok","state":"sent","messageId":"m","createdAt":1,"updatedAt":2}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(QueuedMessage.self, from: data).messageId, "m")
        XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "enqueue", code: "OUTBOX_ID_CONFLICT").code, "OUTBOX_ID_CONFLICT")
        XCTAssertEqual(GoBridgeTransport.bridgeFailure(operation: "enqueue", code: "private detail").code, "BRIDGE_ERROR")
    }

    func testScopedBridgeAndClose() async throws {
        let slot = UUID(), fake = FakeBridge()
        let transport = try GoBridgeTransport(provider: .max, slot: slot, client: fake)
        let api = PingVela(transport: transport)
        let accounts = try await api.accounts()
        XCTAssertEqual(accounts.first?.id, slot.uuidString.lowercased())
        let note = try await api.scoped(to: slot).send(key: "k", text: "hello")
        XCTAssertEqual(note.receipt, .submitted)
        do {
            _ = try await api.scoped(to: UUID()).send(key: "k", text: "hello")
            XCTFail("Expected slot rejection")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("ACCOUNT_NOT_FOUND")) }
        try transport.close()
        try transport.close()
        do {
            _ = try await api.send(key: "k", text: "hello")
            XCTFail("Expected closed bridge")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("BRIDGE_CLOSED")) }
        XCTAssertEqual(fake.counts().0, 1)
        XCTAssertEqual(fake.counts().1, 1)
    }
}
