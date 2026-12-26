import Foundation
import PingVela
import XCTest

final class ChangeBatchTests: XCTestCase {
    func testScopedDetailsAndSelectiveRead() async throws {
        let slot = UUID()
        let api = PingVela(transport: LocalTransport { path, body in
            let input = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String:Any])
            let prefix = "v1/accounts/\(slot.uuidString.lowercased())/"
            if path == prefix + "changes" {
                XCTAssertEqual(input["details"] as? Bool, true)
                XCTAssertEqual(input["since"] as? String, "first")
                XCTAssertEqual(input["waitMs"] as? Int, 2200)
                return Data(#"{"cursor":"second","changed":true,"reset":false,"events":[{"kind":"messages","key":"a"},{"kind":"read","key":"b"},{"kind":"draft","key":"a"}]}"#.utf8)
            }
            XCTAssertEqual(path, prefix + "chats")
            XCTAssertEqual(input["keys"] as? [String], ["a","b"])
            XCTAssertEqual(input["take"] as? Int, 2)
            return Data(#"[{"id":"id","key":"b","title":"B","source":"MAX","account":"s","hasGap":false}]"#.utf8)
        }).scoped(to: slot)
        let batch = try await api.changeBatch(since: "first", waitMs: 2200)
        let keys = try XCTUnwrap(batch.affectedChatKeys)
        XCTAssertEqual(keys, ["a", "b"])
        let rows = try await api.chatsByKeys(keys)
        XCTAssertEqual(rows.map(\.key), ["b"])
    }

    func testSafeFallbackAndLimits() async throws {
        func keys(_ json: String) throws -> [String]? {
            try JSONDecoder().decode(ChangeBatch.self, from: Data(json.utf8)).affectedChatKeys
        }
        XCTAssertEqual(try keys(#"{"cursor":"a","changed":false}"#), [])
        for tail in ["", #","reset":true"#, #","reset":false,"events":[]"#,
                     #","reset":false,"events":[{"kind":"names"}]"#,
                     #","reset":false,"events":[{"kind":"unexpected","key":"a"}]"#,
                     #","reset":false,"events":[{"kind":"read"}]"#] {
            XCTAssertNil(try keys(#"{"cursor":"a","changed":true"# + tail + "}"))
        }
        let many = (1...65).map { #"{"kind":"chat","key":"\#($0)"}"# }.joined(separator: ",")
        XCTAssertNil(try keys(#"{"cursor":"c","changed":true,"reset":false,"events":[\#(many)]}"#))
        let api = PingVela(transport: LocalTransport { _, _ in
            XCTFail("Invalid key sets must not reach transport")
            throw PingVelaError("TEST")
        })
        for input in [[], [""], ["a", "a"], (1...65).map(String.init)] {
            do {
                _ = try await api.chatsByKeys(input)
                XCTFail("accepted bad keys")
            } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("INVALID_INPUT")) }
        }
        let legacy = PingVela(transport: LocalTransport { _, _ in
            Data(#"[{"id":"x","key":"unrelated","title":"B","source":"MAX","account":"s","hasGap":false}]"#.utf8)
        })
        do {
            _ = try await legacy.chatsByKeys(["a"])
            XCTFail("Unexpected key accepted")
        } catch { XCTAssertEqual(error as? PingVelaError, PingVelaError("BAD_RESPONSE")) }
    }
}
