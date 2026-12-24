#if canImport(Security)
import XCTest
@testable import PingVela

final class KeychainMasterKeyTests: XCTestCase {
    func testInvalidService() {
        XCTAssertThrowsError(try KeychainMasterKey(service: "  "))
    }

    func testKeychainRoundTripWhenEnabled() throws {
        guard ProcessInfo.processInfo.environment["PV_TEST_KEYCHAIN"] == "1" else {
            throw XCTSkip("Set PV_TEST_KEYCHAIN=1 to access the device Keychain")
        }
        let store = try KeychainMasterKey(service: "io.pingvela.tests." + UUID().uuidString)
        let profile = UUID(), other = UUID()
        defer { try? store.delete(profile); try? store.delete(other) }
        XCTAssertNil(try store.load(profile))
        let key = try store.loadOrCreate(profile)
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(try store.loadOrCreate(profile), key)
        XCTAssertNotEqual(try store.loadOrCreate(other), key)
        try store.delete(profile)
        XCTAssertNil(try store.load(profile))
    }
}
#endif
