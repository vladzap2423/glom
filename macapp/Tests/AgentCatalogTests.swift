import Foundation
import PingVela
import XCTest

@testable import PingVelaMac

private final class CatalogFixture: @unchecked Sendable {
  private let chats: [[String: Any]]
  init(count: Int) {
    chats = (0..<count).map { index in
      [
        "key": "chat-\(index)", "source": "MAX", "account": "fixture", "id": String(index),
        "title": "Fixture \(index)", "hasGap": false,
      ]
    }
  }
  func request(path: String, body: Data) async throws -> Data {
    guard path == "v1/chats",
      let input = try JSONSerialization.jsonObject(with: body) as? [String: Int]
    else { throw PingVelaError("UNEXPECTED_OPERATION") }
    let offset = input["offset"] ?? 0
    let take = input["take"] ?? 100
    return try JSONSerialization.data(withJSONObject: Array(chats.dropFirst(offset).prefix(take)))
  }
}

@MainActor final class AgentCatalogTests: XCTestCase {
  func testRefreshReadsBeyondOneHundredAndUsesProfileScopedAliases() async throws {
    let fixture = CatalogFixture(count: 205)
    let api = PingVela(
      transport: LocalTransport { path, body in
        try await fixture.request(path: path, body: body)
      })
    let profile = UUID()
    let grants = try await AgentCatalog().refresh(
      profile: profile, api: api, service: .max, send: true, valid: { true })
    XCTAssertEqual(grants.count, 205)
    XCTAssertEqual(Set(grants.map(\.key)).count, 205)
    XCTAssertTrue(grants.allSatisfy { AgentAccess.validAlias($0.alias) && $0.send })
    let anotherChat = try JSONDecoder().decode(
      Chat.self,
      from: JSONSerialization.data(
        withJSONObject: [
          "key": grants[0].key, "source": "MAX", "account": "fixture", "id": "0",
          "title": grants[0].title, "hasGap": false,
        ]))
    let another = AgentCatalog.grant(profile: UUID(), chat: anotherChat, service: .max, send: true)
    XCTAssertNotEqual(grants[0].alias, another.alias)
  }

  func testRevocationAfterNetworkReadThrowsRevoked() async throws {
    let fixture = CatalogFixture(count: 1)
    let api = PingVela(
      transport: LocalTransport { path, body in
        try await fixture.request(path: path, body: body)
      })
    var checks = 0
    do {
      _ = try await AgentCatalog().refresh(
        profile: UUID(), api: api, service: .wa, send: false,
        valid: {
          checks += 1
          return checks == 1
        })
      XCTFail("Expected revocation after the page read")
    } catch let fault as AgentFault {
      guard case .revoked = fault else {
        XCTFail("Expected revoked fault")
        return
      }
    }
  }

  func testGroupDetectionForWhatsAppAndNegativeProviderIDs() throws {
    let wa = try JSONDecoder().decode(
      Chat.self,
      from: JSONSerialization.data(
        withJSONObject: [
          "key": "room@g.us", "source": "WhatsApp", "account": "fixture",
          "id": "1", "title": "Group", "hasGap": false,
        ]))
    let max = try JSONDecoder().decode(
      Chat.self,
      from: JSONSerialization.data(
        withJSONObject: [
          "key": "max-room", "source": "MAX", "account": "fixture",
          "id": "-42", "title": "Group", "hasGap": false,
        ]))
    XCTAssertTrue(AgentCatalog.grant(profile: UUID(), chat: wa, service: .wa, send: false).group)
    XCTAssertTrue(AgentCatalog.grant(profile: UUID(), chat: max, service: .max, send: false).group)
  }
}
