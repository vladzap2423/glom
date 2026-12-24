import XCTest
import PingVela

final class ContactTests: XCTestCase {
    func testScopedContactConfirmation() async throws {
        let slot = UUID(), phone = "+12025550100"
        let prefix = "v1/accounts/\(slot.uuidString.lowercased())/"
        let api = PingVela(transport: LocalTransport { path, body in
            let input = try JSONDecoder().decode([String: String].self, from: body)
            switch path {
            case prefix + "lookupContact":
                XCTAssertEqual(input, ["phone": phone])
                return Data(#"{"ok":true,"contactId":"ref","title":"Anna"}"#.utf8)
            case prefix + "addContact":
                XCTAssertEqual(input, ["phone": phone, "contactId": "ref", "name": "Аня"])
                return Data(#"{"ok":true,"key":"dialog","contactId":"ref","title":"Аня"}"#.utf8)
            default: throw PingVelaError("UNEXPECTED_OPERATION")
            }
        }).scoped(to: slot)
        let match = try await api.lookupContact(phone: phone)
        XCTAssertEqual(match.title, "Anna")
        let chat = try await api.addContact(phone: phone, contactId: match.contactId, name: "Аня")
        XCTAssertEqual(chat.key, "dialog")
        XCTAssertEqual(chat.title, "Аня")
    }

    func testContactErrorAllowlistAndIdentity() async throws {
        for (result, code) in [
            (#"{"ok":false,"error":"CONTACT_LIMIT"}"#, "CONTACT_LIMIT"),
            (#"{"ok":false,"error":"private response"}"#, "INVALID_RESPONSE"),
            (#"{"ok":true,"key":"k","contactId":"other","title":"A"}"#, "INVALID_RESPONSE"),
            (#"{"ok":true,"contactId":"ref","title":"A"}"#, "INVALID_RESPONSE")
        ] {
            let api = PingVela(transport: LocalTransport { _, _ in Data(result.utf8) })
            do {
                _ = try await api.addContact(phone: "+12025550100", contactId: "ref")
                XCTFail("Expected failure")
            } catch let error as PingVelaError { XCTAssertEqual(error.code, code) }
        }
    }
}
