import PingVela
import XCTest
@testable import PingVelaMac

final class HistoryPagingTests: XCTestCase {
  func testOnlyScrollingUpNearStartRequestsAnotherPage() {
    func shouldLoad(_ previous: Int?, _ current: Int?, loading: Bool = false, more: Bool = true) -> Bool {
      HistoryPaging.approachingStart(previous: previous, current: current, loading: loading, more: more)
    }
    XCTAssertFalse(shouldLoad(nil, 0))
    XCTAssertFalse(shouldLoad(15, 11))
    XCTAssertTrue(shouldLoad(9, 8))
    XCTAssertTrue(shouldLoad(32, 0))
    XCTAssertFalse(shouldLoad(0, 4))
    XCTAssertFalse(shouldLoad(2, 1, loading: true))
    XCTAssertFalse(shouldLoad(2, 1, more: false))
  }
}

extension HistoryPagingTests {
  func testOverlapAndReceipts() throws {
    func row(_ i: Int, _ status: String) throws -> Message {
      let value: [String: Any] = ["key": "test", "id": String(i), "time": 10, "body": "sample",
        "author": "Вы", "delivery": status, "files": [], "reactions": [], "cursor": ["t": 10, "row": i]]
      return try JSONDecoder().decode(Message.self, from: JSONSerialization.data(withJSONObject: value))
    }
    let merged = try HistoryPaging.merge([row(2, "read"), row(1, "delivered_some")],
                                         [row(3, "accepted"), row(2, "delivered")])
    XCTAssertEqual(merged.map(\.id), ["1","2","3"])
    XCTAssertEqual(merged[1].delivery, "read")
    XCTAssertNotEqual(HistoryPaging.delivery["read_some"], HistoryPaging.delivery["read"])
  }
}
