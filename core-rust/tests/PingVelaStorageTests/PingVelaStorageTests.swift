import Foundation
import PingVelaStorage
import XCTest

final class PingVelaStorageTests: XCTestCase {
    func testStoreAndSearchThroughSwift() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let database = directory.appendingPathComponent("history.db")
        let key = Data(repeating: 42, count: 32)
        let account = try PingVelaStorage(database: database, account: "max:1", key: key)
        let other = try PingVelaStorage(database: database, account: "max:2", key: key)
        XCTAssertEqual(
            try account.put(chat: "abc", messages: [
                StorageMessageInput(id: "x", t: 1, author: "Аня", body: "История", meta: ["reply": "7"])
            ]),
            1
        )
        let page: StoragePage<[String: String]> = try account.search("история")
        XCTAssertEqual(page.messages.first?.id, "x")
        XCTAssertEqual(page.messages.first?.meta, ["reply": "7"])
        let empty: StoragePage<[String: String]> = try other.history(chat: "abc")
        XCTAssertTrue(empty.messages.isEmpty)
        XCTAssertTrue(try account.markRead(chat: "abc", id: "x"))
        XCTAssertEqual(try account.readState(chat: "abc"), page.messages.first?.cursor)
        XCTAssertThrowsError(
            try PingVelaStorage(database: database, account: "max:1", key: Data(repeating: 21, count: 32))
        )
    }
}
