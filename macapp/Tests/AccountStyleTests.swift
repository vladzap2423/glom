import XCTest

@testable import PingVelaMac

final class AccountStyleTests: XCTestCase {
  func testOlderProfilesAndSavedColors() throws {
    let source = """
      [{"service":"MAX","name":"MAX 1","id":"\(UUID())"},
       {"service":"MAX","name":"MAX 2","id":"\(UUID())"},
       {"service":"WhatsApp","name":"WA","id":"\(UUID())"}]
      """
    let legacy = try JSONDecoder().decode([Profile].self, from: Data(source.utf8))
    var items = Profile.assigningColors(legacy)
    XCTAssertEqual(items.map(\.tint), [.ocean, .coral, .green])
    XCTAssertEqual(items.map(\.id), legacy.map(\.id))
    items[1].tintID = AccountTint.violet.rawValue
    let restored = try JSONDecoder().decode([Profile].self, from: JSONEncoder().encode(items))
    XCTAssertEqual(Profile.assigningColors(restored), items)
    XCTAssertNotEqual(AccountTint.next(.max, among: items), .violet)
    items[0].tintID = "future-tint"
    XCTAssertEqual(Profile.assigningColors(items)[0].tint, .ocean)
  }

  func testLabels() {
    var p = Profile(id: UUID(), service: .max, name: "MAX 2")
    XCTAssertEqual(p.attribution(phone: "+79000001234", multiple: true), "MAX · •• 1234")
    XCTAssertEqual(p.attribution(phone: nil, multiple: true), "MAX · Синий")
    XCTAssertEqual(p.tooltip(phone: "+79000001234"), "MAX · +7 900 000-12-34")
    p.name = "Работа"
    XCTAssertEqual(p.attribution(phone: "+79000001234", multiple: true), "MAX · Работа · •• 1234")
    XCTAssertEqual(p.attribution(phone: "+79000001234", multiple: false), "MAX · Работа")
  }

  func testAutomaticTitlesAndExplicitRenames() throws {
    for service in Service.allCases {
      let name = service.rawValue + " 2"
      var p = Profile(id: UUID(), service: service, name: name)
      XCTAssertEqual(p.displayTitle, service.rawValue)
      XCTAssertEqual(p.attribution(phone: nil, multiple: false), service.rawValue)
      XCTAssertEqual(p.name, name)
      p.userNamed = true
      let restored = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p))
      XCTAssertEqual(restored.displayTitle, name)
      XCTAssertEqual(restored.sourceLabel, name)
    }
  }

  @MainActor func testVectorMarksLoadOffline() {
    for service in Service.allCases {
      XCTAssertNotNil(MessengerGlyph.image(for: service)?.tiffRepresentation)
    }
  }
}
