import Foundation
import MCPWire
import PingVela
import XCTest

@testable import PingVelaMac

private actor AgentReadGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var released = false
  func wait() async {
    if released { return }
    await withCheckedContinuation { continuation = $0 }
  }
  func release() {
    released = true
    continuation?.resume()
    continuation = nil
  }
}

private final class AgentFixture: @unchecked Sendable {
  private let lock = NSLock()
  private var sent: [[String: Any]] = []
  private var readCalls = 0
  private var markReads = 0
  private let gate: AgentReadGate?
  private var blockNextRead = false

  init(gate: AgentReadGate? = nil) { self.gate = gate }
  func armReadGate() {
    lock.lock()
    blockNextRead = true
    lock.unlock()
  }
  func counts() -> (sent: Int, reads: Int, markReads: Int) {
    lock.lock()
    defer { lock.unlock() }
    return (sent.count, readCalls, markReads)
  }
  private func beginRead() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    readCalls += 1
    let result = blockNextRead
    blockNextRead = false
    return result
  }
  private func recordSend(_ input: [String: Any]) {
    lock.lock()
    sent.append(input)
    lock.unlock()
  }
  private func recordMarkRead() {
    lock.lock()
    markReads += 1
    lock.unlock()
  }
  func request(path: String, body: Data) async throws -> Data {
    let input = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    switch path {
    case "v1/chats":
      return try JSONSerialization.data(withJSONObject: [Self.chat])
    case "v1/messages":
      let shouldBlock = beginRead()
      if shouldBlock, let gate { await gate.wait() }
      let after = input["after"] as? [String: Any]
      let before = input["before"] as? [String: Any]
      let rows = Self.messages
      if let after {
        let t = (after["t"] as? NSNumber)?.int64Value ?? 0
        let row = (after["row"] as? NSNumber)?.int64Value ?? 0
        return try JSONSerialization.data(
          withJSONObject: rows.filter {
            let c = $0["cursor"] as! [String: Any]
            let ct = (c["t"] as! NSNumber).int64Value
            let cr = (c["row"] as! NSNumber).int64Value
            return (ct, cr) > (t, row)
          }.sorted { a, b in
            let ac = a["cursor"] as! [String: Any]
            let bc = b["cursor"] as! [String: Any]
            return ((ac["t"] as! NSNumber).int64Value, (ac["row"] as! NSNumber).int64Value) < (
              (bc["t"] as! NSNumber).int64Value, (bc["row"] as! NSNumber).int64Value
            )
          })
      }
      if let before {
        let t = (before["t"] as? NSNumber)?.int64Value ?? Int64.max
        let row = (before["row"] as? NSNumber)?.int64Value ?? Int64.max
        return try JSONSerialization.data(
          withJSONObject: rows.filter {
            let c = $0["cursor"] as! [String: Any]
            let ct = (c["t"] as! NSNumber).int64Value
            let cr = (c["row"] as! NSNumber).int64Value
            return (ct, cr) < (t, row)
          }.sorted { a, b in
            let ac = a["cursor"] as! [String: Any]
            let bc = b["cursor"] as! [String: Any]
            return ((ac["t"] as! NSNumber).int64Value, (ac["row"] as! NSNumber).int64Value) > (
              (bc["t"] as! NSNumber).int64Value, (bc["row"] as! NSNumber).int64Value
            )
          })
      }
      return try JSONSerialization.data(
        withJSONObject: rows.sorted { a, b in
          let ac = a["cursor"] as! [String: Any]
          let bc = b["cursor"] as! [String: Any]
          return ((ac["t"] as! NSNumber).int64Value, (ac["row"] as! NSNumber).int64Value) > (
            (bc["t"] as! NSNumber).int64Value, (bc["row"] as! NSNumber).int64Value
          )
        })
    case "v1/send":
      recordSend(input)
      return Data(#"{"note":"sent","id":"sent-1","receipt":"accepted"}"#.utf8)
    case "v1/markRead":
      recordMarkRead()
      return Data(#"{"ok":true}"#.utf8)
    default: throw PingVelaError("UNEXPECTED_OPERATION")
    }
  }

  static let chat: [String: Any] = [
    "key": "room", "source": "MAX", "account": "test", "id": "room-id",
    "title": "Fixture room", "nickname": NSNull(), "unread": 3, "hasGap": false, "lastId": "m3",
    "lastTime": 11, "preview": "fixture",
  ]
  static let messages: [[String: Any]] = [
    [
      "key": "room", "id": "m1", "time": 10, "author": "Ada", "body": "ordinary note",
      "cursor": ["t": 10, "row": 1], "files": [], "reply": NSNull(), "reactions": [],
      "quote": NSNull(), "delivery": NSNull(),
    ],
    [
      "key": "room", "id": "m2", "time": 10, "author": "Ada", "body": "urgent follow up",
      "cursor": ["t": 10, "row": 2], "files": [], "reply": NSNull(), "reactions": [],
      "quote": NSNull(), "delivery": NSNull(),
    ],
    [
      "key": "room", "id": "m3", "time": 11, "author": "Вы", "body": "urgent sent",
      "cursor": ["t": 11, "row": 3], "files": [], "reply": NSNull(), "reactions": [],
      "quote": NSNull(), "delivery": NSNull(),
    ],
  ]
}

@MainActor final class AgentAccessTests: XCTestCase {
  private let profile = UUID(uuidString: "6B6797F3-4282-46B6-AB4C-BEC49B38A823")!
  private let grant = AgentGrant(
    profile: UUID(uuidString: "6B6797F3-4282-46B6-AB4C-BEC49B38A823")!,
    key: "room", title: "Fixture room", alias: "fixture", group: false, send: true)

  private func setup(
    gate: AgentReadGate? = nil, group: Bool = false,
    authenticate: @escaping (String) async -> Bool = { _ in true }
  ) async throws -> (AgentAccess, AgentFixture, String) {
    let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent(
      "pv-agent-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let socket = directory.appendingPathComponent("sock").path
    let fixture = AgentFixture(gate: gate)
    let api = PingVela(
      transport: LocalTransport { path, data in try await fixture.request(path: path, body: data) })
    let access = AgentAccess(path: socket, persist: { _ in }, authenticate: authenticate)
    let profileID = profile
    access.knownProfiles = { [profileID] }
    access.account = { id in id == profileID ? (api, .max) : nil }
    access.resolve = { item in
      guard item.profile == profileID, item.key == "room" else { return nil }
      let chat = try? JSONDecoder().decode(
        Chat.self, from: JSONSerialization.data(withJSONObject: AgentFixture.chat))
      return AgentRoute(api: api, service: .max, chat: chat, online: true)
    }
    await access.setEnabled(true)
    var selected = grant
    selected.group = group
    let id = await access.addClient(
      name: "Fixture", profiles: [], grants: [selected], allowSend: true)
    XCTAssertNotNil(id)
    return (access, fixture, directory.path)
  }

  private func call(_ access: AgentAccess, _ name: String, _ arguments: [String: Any] = [:])
    async throws -> Any
  {
    let data = try JSONSerialization.data(withJSONObject: [
      "jsonrpc": "2.0", "id": 1, "method": "tools/call",
      "params": ["name": name, "arguments": arguments],
    ])
    let bytes = await access.rpc(data, client: try XCTUnwrap(access.policy.clients.first))
    let decoded = try JSONSerialization.jsonObject(with: bytes)
    let response = try XCTUnwrap(decoded as? [String: Any])
    let result = try XCTUnwrap(response["result"] as? [String: Any])
    let content = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
    if result["isError"] as? Bool == true { return ["isError": true] }
    return try JSONSerialization.jsonObject(with: Data(content.utf8))
  }
  private func object(_ access: AgentAccess, _ name: String, _ arguments: [String: Any] = [:])
    async throws -> [String: Any]
  {
    let value = try await call(access, name, arguments)
    return try XCTUnwrap(value as? [String: Any])
  }
  private func array(_ access: AgentAccess, _ name: String, _ arguments: [String: Any] = [:])
    async throws -> [[String: Any]]
  {
    let value = try await call(access, name, arguments)
    return try XCTUnwrap(value as? [[String: Any]])
  }

  func testTelegramMCPQueriesAlwaysRequestOnlyLocalHistory() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let api = PingVela(transport: LocalTransport { path, data in
      guard path == "v1/messages",
        let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
        fields["localOnly"] as? Bool == true
      else { throw AgentFault.invalid }
      return try await fixture.request(path: path, body: data)
    })
    access.resolve = { _ in AgentRoute(api: api, service: .tg, chat: nil, online: true) }
    for query in ["", "urgent"] {
      let result = try await array(access, "read_messages", ["alias": "fixture", "query": query])
      XCTAssertFalse(result.isEmpty)
    }
    XCTAssertEqual(fixture.counts().markReads, 0)
    XCTAssertEqual(fixture.counts().sent, 0)
  }

  func testToolsReadAndStatsNeverMarkMessagesRead() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let chats = try await array(access, "list_chats")
    XCTAssertEqual(chats.count, 1)
    XCTAssertEqual(chats[0]["alias"] as? String, "fixture")
    XCTAssertEqual(chats[0]["unread"] as? Int, 3)
    let groups = try await array(access, "list_groups")
    XCTAssertTrue(groups.isEmpty)

    let read = try await array(access, "read_messages", ["alias": "fixture", "take": 10])
    XCTAssertEqual(read.count, 3)
    XCTAssertEqual(read[0]["id"] as? String, "m3")

    let incremental = try await object(
      access, "check_new_messages",
      [
        "alias": "fixture",
        "after": ["t": 10, "row": 1], "take": 10,
      ])
    let newRows = try XCTUnwrap(incremental["messages"] as? [[String: Any]])
    XCTAssertEqual(newRows.map { $0["id"] as? String }, ["m2", "m3"])
    XCTAssertEqual(newRows[0]["cursor"] as? [String: Int64], ["t": 10, "row": 2])

    let important = try await object(
      access, "find_important",
      [
        "alias": "fixture", "terms": ["URGENT"],
        "after": ["t": 10, "row": 1],
      ])
    let matches = try XCTUnwrap(important["messages"] as? [[String: Any]])
    XCTAssertEqual(matches.map { $0["id"] as? String }, ["m2"])
    XCTAssertEqual(matches[0]["author"] as? String, "Ada")

    let stats = try await object(access, "chat_stats", ["alias": "fixture"])
    XCTAssertEqual(stats["messages"] as? Int, 3)
    XCTAssertEqual(stats["incoming"] as? Int, 2)
    XCTAssertEqual(stats["outgoing"] as? Int, 1)
    XCTAssertEqual(fixture.counts().markReads, 0)
  }

  func testRevocationDuringReadWithholdsResult() async throws {
    let gate = AgentReadGate()
    let (access, fixture, directory) = try await setup(gate: gate)
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    fixture.armReadGate()
    let request = Task { try await call(access, "read_messages", ["alias": "fixture"]) }
    for _ in 0..<100 where fixture.counts().reads == 0 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertGreaterThan(fixture.counts().reads, 0)
    access.revokeClient(try XCTUnwrap(access.policy.clients.first?.id))
    await gate.release()
    let result = try await request.value
    XCTAssertTrue((result as? [String: Any])?["isError"] as? Bool == true)
    XCTAssertEqual(fixture.counts().markReads, 0)
  }

  func testSendProposalRequiresOwnerDecisionIsOneShotAndRevocable() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let denied = try await object(
      access, "send_message", ["alias": "fixture", "text": "No automatic send"])
    let deniedID = try XCTUnwrap(denied["id"] as? String)
    XCTAssertEqual(fixture.counts().sent, 0)
    await access.decide(UUID(uuidString: deniedID)!, approve: false)
    let declined = try await object(
      access, "proposal_status", ["alias": "fixture", "id": deniedID])
    XCTAssertEqual(declined["state"] as? String, "declined")
    XCTAssertEqual(fixture.counts().sent, 0)

    let approved = try await object(
      access, "send_message", ["alias": "fixture", "text": "Owner approved"])
    let approvedID = try XCTUnwrap(approved["id"] as? String)
    XCTAssertEqual(fixture.counts().sent, 0)
    let id = try XCTUnwrap(UUID(uuidString: approvedID))
    await access.decide(id, approve: true)
    await access.decide(id, approve: true)
    XCTAssertEqual(fixture.counts().sent, 1)
    let accepted = try await object(
      access, "proposal_status", ["alias": "fixture", "id": approvedID])
    XCTAssertEqual(accepted["state"] as? String, "accepted")

    let revoked = try await object(
      access, "send_message", ["alias": "fixture", "text": "Revoked before approval"])
    let revokedID = try XCTUnwrap(UUID(uuidString: revoked["id"] as! String))
    access.revokeClient(try XCTUnwrap(access.policy.clients.first?.id))
    await access.decide(revokedID, approve: true)
    XCTAssertEqual(fixture.counts().sent, 1)
  }

  func testDirectSendRequiresOwnerUnlockAndAdvertisesMode() async throws {
    var allowed = true
    let (access, fixture, directory) = try await setup(authenticate: { _ in allowed })
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let clientID = try XCTUnwrap(access.policy.clients.first?.id)
    let initial = try await array(access, "list_chats")
    XCTAssertEqual(initial.first?["sendMode"] as? String, "review")
    XCTAssertFalse(try XCTUnwrap(access.policy.clients.first).directSend)

    allowed = false
    await access.setDirectSend(id: clientID, enabled: true)
    XCTAssertFalse(try XCTUnwrap(access.policy.clients.first).directSend)
    XCTAssertEqual(fixture.counts().sent, 0)

    allowed = true
    await access.setDirectSend(id: clientID, enabled: true)
    XCTAssertTrue(try XCTUnwrap(access.policy.clients.first).directSend)
    let chats = try await array(access, "list_chats")
    XCTAssertEqual(chats.first?["sendMode"] as? String, "direct")

    allowed = false  // No further owner interaction on send.
    let sent = try await object(
      access, "send_message", ["alias": "fixture", "text": "Direct fixture send"])
    let id = try XCTUnwrap(sent["id"] as? String)
    XCTAssertEqual(sent["state"] as? String, "accepted")
    XCTAssertEqual(fixture.counts().sent, 1)
    XCTAssertTrue(access.proposals.isEmpty)
    let status = try await object(access, "proposal_status", ["alias": "fixture", "id": id])
    XCTAssertEqual(status["state"] as? String, "accepted")
  }

  func testDirectSendRejectsReadOnlyUnknownAndOfflineChats() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let owner = try XCTUnwrap(access.policy.clients.first)
    let readOnlyResult = await access.addClient(
      name: "Read only", profiles: [], grants: [grant], allowSend: false)
    let readOnlyID = try XCTUnwrap(readOnlyResult)
    await access.setDirectSend(id: readOnlyID, enabled: true)
    let readOnly = try XCTUnwrap(access.policy.clients.first { $0.id == readOnlyID })
    XCTAssertFalse(readOnly.directSend)
    let rows = try await arrayForClient(access, readOnly, "list_chats")
    XCTAssertEqual(rows.first?["sendMode"] as? String, "disabled")
    await access.setDirectSend(id: owner.id, enabled: true)

    let unknown = try await call(access, "send_message", ["alias": "unknown", "text": "x"])
    XCTAssertTrue((unknown as? [String: Any])?["isError"] as? Bool == true)
    XCTAssertEqual(fixture.counts().sent, 0)

    let onlineResolve = access.resolve
    access.resolve = { item in
      guard let route = onlineResolve(item) else { return nil }
      return AgentRoute(api: route.api, service: route.service, chat: route.chat, online: false)
    }
    let denied = try await call(access, "send_message", ["alias": "fixture", "text": "offline"])
    XCTAssertTrue((denied as? [String: Any])?["isError"] as? Bool == true)
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertTrue(access.proposals.isEmpty)
    XCTAssertTrue(access.policy.clients.first?.directSend == true)
  }

  func testDisablingDirectSendNeedsNoAuthenticationAndDoesNotAutoSendOldProposal() async throws {
    var authCalls = 0
    let (access, fixture, directory) = try await setup(authenticate: { _ in
      authCalls += 1
      return true
    })
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let clientID = try XCTUnwrap(access.policy.clients.first?.id)
    let queued = try await object(
      access, "send_message", ["alias": "fixture", "text": "Wait for review"])
    XCTAssertEqual(queued["state"] as? String, "awaiting_owner")
    let authBeforeEnable = authCalls
    await access.setDirectSend(id: clientID, enabled: true)
    XCTAssertEqual(authCalls, authBeforeEnable + 1)
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertTrue(access.proposals.isEmpty)
    let oldID = try XCTUnwrap(UUID(uuidString: queued["id"] as! String))
    await access.decide(oldID, approve: true)

    let authBeforeDisable = authCalls
    await access.setDirectSend(id: clientID, enabled: false)
    XCTAssertEqual(authCalls, authBeforeDisable)
    XCTAssertFalse(try XCTUnwrap(access.policy.clients.first).directSend)
    XCTAssertEqual(fixture.counts().sent, 0)
    let chats = try await array(access, "list_chats")
    XCTAssertEqual(chats.first?["sendMode"] as? String, "review")
  }

  func testDirectSendIsIsolatedPerClientAndOldClientFormatDefaultsToReview() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let firstID = try XCTUnwrap(access.policy.clients.first?.id)
    let secondResult = await access.addClient(
      name: "Second", profiles: [], grants: [grant], allowSend: true)
    let secondID = try XCTUnwrap(secondResult)
    await access.setDirectSend(id: firstID, enabled: true)
    let clients = access.policy.clients
    XCTAssertTrue(try XCTUnwrap(clients.first { $0.id == firstID }).directSend)
    XCTAssertFalse(try XCTUnwrap(clients.first { $0.id == secondID }).directSend)

    let direct = try await call(access, "send_message", ["alias": "fixture", "text": "private"])
    XCTAssertEqual((direct as? [String: Any])?["state"] as? String, "accepted")
    let second = try XCTUnwrap(clients.first { $0.id == secondID })
    let secondChats = try await arrayForClient(access, second, "list_chats")
    XCTAssertEqual(secondChats.first?["sendMode"] as? String, "review")
    XCTAssertEqual(fixture.counts().sent, 1)

    var encoded = try XCTUnwrap(
      JSONSerialization.jsonObject(
        with: JSONEncoder().encode(clients[0])) as? [String: Any])
    XCTAssertEqual(encoded.removeValue(forKey: "directSend") as? Bool, true)
    let old = try JSONDecoder().decode(
      AgentClient.self, from: JSONSerialization.data(withJSONObject: encoded))
    XCTAssertFalse(old.directSend)
  }

  private func arrayForClient(_ access: AgentAccess, _ client: AgentClient, _ name: String)
    async throws -> [[String: Any]]
  {
    let data = try JSONSerialization.data(withJSONObject: [
      "jsonrpc": "2.0", "id": 1, "method": "tools/call",
      "params": ["name": name, "arguments": [:]] as [String: Any],
    ])
    let reply = await access.rpc(data, client: client)
    let response = try JSONSerialization.jsonObject(with: reply) as! [String: Any]
    let result = response["result"] as! [String: Any]
    let content = result["content"] as! [[String: Any]]
    return try JSONSerialization.jsonObject(with: Data((content[0]["text"] as! String).utf8))
      as! [[String: Any]]
  }
}

extension AgentAccessTests {
  func testSignedHelperWithMCPClient() async throws {
    guard let command = ProcessInfo.processInfo.environment["PV_MCP_TEST_COMMAND"] else {
      throw XCTSkip("Set PV_MCP_TEST_COMMAND to the signed PingVelaMCP executable.")
    }
    let (access, fixture, directory) = try await setup(group: true)
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let id = try XCTUnwrap(access.policy.clients.first?.id)
    let exported = await access.export(id: id)
    let secret = try XCTUnwrap(exported)
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    func runHelper(direct: Bool) async throws {
      let proc = Process()
      proc.currentDirectoryURL = root
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      proc.arguments = ["node", "scripts/check-mcp-mac.mjs"]
      proc.environment = [
        "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin",
        "PV_MCP_TEST_COMMAND": command,
        "PV_TEST_SOCKET": MCPWire.endpoint(token: secret, base: directory + "/sock"),
        "PV_TEST_SECRET": secret.base64EncodedString(),
        "PV_TEST_DIRECT": direct ? "1" : "0",
      ]
      try proc.run()
      for _ in 0..<500 where proc.isRunning { try await Task.sleep(for: .milliseconds(50)) }
      if proc.isRunning {
        proc.terminate()
        XCTFail("Helper did not finish")
        return
      }
      XCTAssertEqual(proc.terminationStatus, 0)
    }
    try await runHelper(direct: false)
    XCTAssertEqual(fixture.counts().markReads, 0)
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertEqual(access.proposals.count, 1)

    await access.setDirectSend(id: id, enabled: true)
    XCTAssertTrue(try XCTUnwrap(access.policy.clients.first).directSend)
    try await runHelper(direct: true)
    XCTAssertEqual(fixture.counts().markReads, 0)
    XCTAssertEqual(fixture.counts().sent, 1)
    XCTAssertTrue(access.proposals.isEmpty)
  }
}

extension AgentAccessTests {
  func testSwitchAloneHasNoClientsAndOwnerCanDenyUnlock() async throws {
    let path = "/tmp/pv-agent-\(UUID().uuidString)/sock"
    var granted = false
    let access = AgentAccess(path: path, persist: { _ in }, authenticate: { _ in granted })
    await access.setEnabled(true)
    XCTAssertFalse(access.enabled)
    granted = true
    await access.setEnabled(true)
    XCTAssertTrue(access.enabled)
    XCTAssertTrue(access.policy.clients.isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    let invalid = await access.addClient(
      name: "Unknown", profiles: [UUID()], grants: [], allowSend: true)
    XCTAssertNil(invalid)
    access.stop()
  }

  func testOwnerAuthenticationRequiredOnGrantExportRotationAndApproval() async throws {
    var allowed = true
    let (access, fixture, dir) = try await setup(authenticate: { _ in allowed })
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: dir)
    }
    let id = try XCTUnwrap(access.policy.clients.first?.id)
    let original = await access.export(id: id)
    allowed = false
    let denied = await access.addClient(
      name: "Full", profiles: [profile], grants: [], allowSend: true)
    XCTAssertNil(denied)
    let key = await access.export(id: id)
    XCTAssertNil(key)
    await access.rotate(id: id)
    let pending = try await object(
      access, "send_message", ["alias": "fixture", "text": "Check approval"])
    let proposal = try XCTUnwrap(UUID(uuidString: pending["id"] as! String))
    await access.decide(proposal, approve: true)
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertEqual(access.proposals.count, 1)
    allowed = true
    let current = await access.export(id: id)
    XCTAssertTrue(original != nil && original == current)
    await access.rotate(id: id)
    XCTAssertTrue(access.proposals.isEmpty)
    await access.decide(proposal, approve: true)
    XCTAssertEqual(fixture.counts().sent, 0)
  }

  func testFullAccessUsesCatalogAndDoesNotInheritWriteOrOtherAgents() async throws {
    let (access, fixture, dir) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: dir)
    }
    let first = try XCTUnwrap(access.policy.clients.first)
    let requested = await access.addClient(
      name: "Observer", profiles: [profile], grants: [], allowSend: false)
    let id = try XCTUnwrap(requested)
    let second = try XCTUnwrap(access.policy.clients.first { $0.id == id })
    let request = try await object(
      access, "send_message", ["alias": "fixture", "text": "Should stay private"])
    let proposal = try XCTUnwrap(request["id"] as? String)
    func rpc(_ client: AgentClient, _ name: String, _ args: [String: Any]) async throws -> Any {
      let input = try JSONSerialization.data(withJSONObject: [
        "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": ["name": name, "arguments": args] as [String: Any],
      ])
      let reply = await access.rpc(input, client: client)
      let response = try JSONSerialization.jsonObject(with: reply) as! [String: Any]
      let result = response["result"] as! [String: Any]
      if result["isError"] as? Bool == true { return "denied" }
      let content = result["content"] as! [[String: Any]]
      return try JSONSerialization.jsonObject(with: Data((content[0]["text"] as! String).utf8))
    }
    let all = try await rpc(second, "list_chats", ["take": 1]) as! [[String: Any]]
    XCTAssertEqual(all.count, 1)
    XCTAssertEqual(all[0]["canSend"] as? Bool, false)
    let alias = try XCTUnwrap(all[0]["alias"] as? String)
    let empty = try await rpc(second, "list_chats", ["offset": 1]) as! [[String: Any]]
    XCTAssertTrue(empty.isEmpty)
    let read = try await rpc(second, "read_messages", ["alias": alias]) as! [[String: Any]]
    XCTAssertEqual(read.count, 3)
    let foreign = try await rpc(first, "read_messages", ["alias": alias])
    XCTAssertEqual(foreign as? String, "denied")
    let send = try await rpc(second, "send_message", ["alias": alias, "text": "not allowed"])
    XCTAssertEqual(send as? String, "denied")
    let status = try await rpc(second, "proposal_status", ["alias": alias, "id": proposal])
    XCTAssertEqual(status as? String, "denied")
    access.revoke(profile: profile)
    XCTAssertTrue(access.policy.clients.isEmpty)
    XCTAssertTrue(access.proposals.isEmpty)
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertEqual(fixture.counts().markReads, 0)
  }

  func testSeparateAuthenticatedSocketsRotationRevocationAndDisable() async throws {
    let (access, _, dir) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: dir)
    }
    let id = try XCTUnwrap(access.policy.clients.first?.id)
    let added = await access.addClient(
      name: "Other", profiles: [], grants: [grant], allowSend: false)
    let second = try XCTUnwrap(added)
    let a = await access.export(id: id)
    let b = await access.export(id: second)
    let firstKey = try XCTUnwrap(a)
    let secondKey = try XCTUnwrap(b)
    XCTAssertFalse(firstKey == secondKey)
    func accepts(_ key: Data, with credential: Data? = nil) async -> Bool {
      let endpoint = MCPWire.endpoint(token: key, base: dir + "/sock")
      return await Task.detached {
        let data = Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8)
        return (try? MCPWire.call(data, token: credential ?? key, path: endpoint))?.isEmpty == false
      }.value
    }
    let correct = await accepts(firstKey)
    let wrong = await accepts(firstKey, with: secondKey)
    XCTAssertTrue(correct)
    XCTAssertFalse(wrong)
    await access.rotate(id: id)
    let old = await accepts(firstKey)
    XCTAssertFalse(old)
    let updated = await access.export(id: id)
    let newKey = try XCTUnwrap(updated)
    let valid = await accepts(newKey)
    XCTAssertTrue(valid)
    access.revokeClient(id)
    let removed = await accepts(newKey)
    let untouched = await accepts(secondKey)
    XCTAssertFalse(removed)
    XCTAssertTrue(untouched)
    await access.setEnabled(false)
    await access.setEnabled(true)
    let stale = await accepts(secondKey)
    XCTAssertFalse(stale)
    let refreshed = await access.export(id: second)
    XCTAssertTrue(refreshed != nil && refreshed != secondKey)
  }

  func testMigrationKeepsOnlySelectedChatsAndDiscardsOldSecret() throws {
    let legacyToken = AgentPolicy.newToken()
    let grants = try JSONSerialization.jsonObject(with: JSONEncoder().encode([grant]))
    let legacy = try JSONSerialization.data(withJSONObject: [
      "grants": grants, "token": legacyToken.base64EncodedString(),
    ])
    let policy = try JSONDecoder().decode(AgentPolicy.self, from: legacy)
    let client = try XCTUnwrap(policy.clients.first)
    XCTAssertTrue(client.profiles.isEmpty)
    XCTAssertEqual(client.grants, [grant])
    let saved = try JSONEncoder().encode(policy)
    XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("token"))
  }
}

extension AgentAccessTests {
  func testRelaunchIsLockedAndDoesNotEnrollNewProfiles() async throws {
    let (access, _, dir) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: dir)
    }
    let full = await access.addClient(
      name: "Full", profiles: [profile], grants: [], allowSend: false)
    let id = try XCTUnwrap(full)
    let first = await access.export(id: id)
    let token = try XCTUnwrap(first)
    let endpoint = MCPWire.endpoint(token: token, base: dir + "/sock")
    let state = try JSONDecoder().decode(
      AgentPolicy.self, from: JSONEncoder().encode(access.policy))
    let existing = profile
    let extra = UUID()
    access.knownProfiles = { [existing, extra] }
    access.restorePolicy(state)
    XCTAssertFalse(access.enabled)
    XCTAssertFalse(FileManager.default.fileExists(atPath: endpoint))
    let unavailable = await access.export(id: id)
    XCTAssertNil(unavailable)
    await access.setEnabled(true)
    let renewed = await access.export(id: id)
    XCTAssertTrue(renewed == token)
    let client = try XCTUnwrap(access.policy.clients.first { $0.id == id })
    XCTAssertEqual(client.profiles, [existing])
    var unrelated = AgentGrant(
      profile: extra, key: "room", title: "Room", alias: "fixture", group: true, send: false)
    XCTAssertFalse(client.permits(unrelated))
    unrelated.send = true
    XCTAssertFalse(client.permits(unrelated))
    access.revoke(profile: existing)
    XCTAssertTrue(access.policy.clients.isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: endpoint))
  }

  func testStorageFailureStopsGrantedListeners() async throws {
    var fail = false
    let folder = "/tmp/pv-agent-\(UUID().uuidString)"
    let access = AgentAccess(
      path: folder + "/sock",
      persist: { _ in
        if fail { throw AgentFault.unavailable }
      }, authenticate: { _ in true })
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: folder)
    }
    let existing = profile
    access.knownProfiles = { [existing] }
    await access.setEnabled(true)
    let created = await access.addClient(
      name: "Fixture", profiles: [], grants: [grant], allowSend: false)
    let id = try XCTUnwrap(created)
    let exported = await access.export(id: id)
    let key = try XCTUnwrap(exported)
    let endpoint = MCPWire.endpoint(token: key, base: folder + "/sock")
    XCTAssertTrue(FileManager.default.fileExists(atPath: endpoint))
    fail = true
    access.revokeClient(id)
    XCTAssertFalse(access.enabled)
    XCTAssertFalse(FileManager.default.fileExists(atPath: endpoint))
    XCTAssertTrue(access.policy.clients.isEmpty)
    XCTAssertNotNil(access.problem)
  }
}

extension AgentAccessTests {
  func testResumeAndDirectSendUsesOneOwnerCheckAndPreservesPairing() async throws {
    var auth = 0
    var granted = true
    let (access, fixture, directory) = try await setup(authenticate: { _ in
      auth += 1
      return granted
    })
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let client = try XCTUnwrap(access.policy.clients.first)
    let key = await access.export(id: client.id)
    access.restorePolicy(access.policy)
    XCTAssertTrue(access.canResumeWithDirectSend(client))
    granted = false
    await access.setDirectSend(id: client.id, enabled: true)
    XCTAssertFalse(access.enabled)
    XCTAssertFalse(try XCTUnwrap(access.policy.clients.first).directSend)
    granted = true
    let before = auth
    await access.setDirectSend(id: client.id, enabled: true)
    XCTAssertEqual(auth, before + 1)
    XCTAssertTrue(access.enabled)
    let sameKey = await access.export(id: client.id)
    XCTAssertNotNil(key)
    XCTAssertEqual(key, sameKey)
    let persisted = try JSONDecoder().decode(
      AgentPolicy.self, from: JSONEncoder().encode(access.policy))
    access.restorePolicy(persisted)
    XCTAssertFalse(access.enabled)
    XCTAssertTrue(try XCTUnwrap(access.policy.clients.first).directSend)
    await access.setEnabled(true)
    let result = try await object(access, "send_message", ["alias": "fixture", "text": "Test"])
    XCTAssertEqual(result["state"] as? String, "accepted")
    XCTAssertEqual(fixture.counts().sent, 1)
    await access.setDirectSend(id: client.id, enabled: false)
    await access.setEnabled(false)
    XCTAssertFalse(access.canResumeWithDirectSend(try XCTUnwrap(access.policy.clients.first)))
    await access.setDirectSend(id: client.id, enabled: true)
    XCTAssertFalse(access.enabled)
  }

  func testCannotEnableOtherClientsByResumingOrSwappingModeViaRPC() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let client = try XCTUnwrap(access.policy.clients.first)
    let result = try await object(
      access, "send_message",
      [
        "alias": "fixture", "text": "Test", "directSend": true,
      ])
    XCTAssertEqual(result["isError"] as? Bool, true)
    _ = await access.addClient(name: "Other", profiles: [profile], grants: [], allowSend: false)
    access.restorePolicy(access.policy)
    await access.setDirectSend(id: client.id, enabled: true)
    XCTAssertFalse(access.enabled)
    XCTAssertFalse(access.policy.clients.contains(where: \.directSend))
    XCTAssertEqual(fixture.counts().sent, 0)
  }

  func testUncertainSendReturnsQueryableResultAndNeverRetries() async throws {
    let (access, _, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let id = try XCTUnwrap(access.policy.clients.first?.id)
    await access.setDirectSend(id: id, enabled: true)
    let calls = AgentSendCounter()
    let api = PingVela(
      transport: LocalTransport { _, _ in
        await calls.add()
        throw PingVelaError("NETWORK")
      })
    access.resolve = { _ in AgentRoute(api: api, service: .max, chat: nil, online: true) }
    let requestID = UUID().uuidString
    let params = ["alias": "fixture", "text": "Test", "requestId": requestID]
    for _ in 0..<2 {
      let result = try await object(access, "send_message", params)
      XCTAssertEqual(result["state"] as? String, "uncertain")
    }
    let count = await calls.count
    XCTAssertEqual(count, 1)
    let status = try await object(access, "proposal_status", ["alias": "fixture", "id": requestID])
    XCTAssertEqual(status["state"] as? String, "uncertain")
    XCTAssertTrue(access.proposals.isEmpty)
  }
}

private actor AgentSendCounter {
  private(set) var count = 0
  func add() { count += 1 }
}

extension AgentAccessTests {
  func testAutomaticStartupIsOwnerControlledAndDoesNotReissueCredentials() async throws {
    var authenticated = true
    let (access, _, directory) = try await setup(authenticate: { _ in authenticated })
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let id = try XCTUnwrap(access.policy.clients.first?.id)
    let before = await access.export(id: id)
    authenticated = false
    await access.setAutoStart(true)
    XCTAssertFalse(access.policy.autoStart)
    authenticated = true
    await access.setAutoStart(true)
    let saved = try JSONDecoder().decode(AgentPolicy.self, from: JSONEncoder().encode(access.policy))
    XCTAssertTrue(saved.autoStart)
    authenticated = false
    access.restorePolicy(saved)
    XCTAssertTrue(access.enabled)
    XCTAssertTrue(access.active(try XCTUnwrap(access.policy.clients.first)))
    authenticated = true
    let after = await access.export(id: id)
    XCTAssertEqual(before, after)
    authenticated = false
    await access.setAutoStart(false)
    XCTAssertTrue(access.enabled)
    access.restorePolicy(access.policy)
    XCTAssertFalse(access.enabled)
    access.restorePolicy(saved)
    access.revokeClient(id)
    access.restorePolicy(access.policy)
    XCTAssertFalse(access.enabled)
    XCTAssertTrue(access.policy.clients.isEmpty)
    access.restorePolicy(saved)
    await access.setEnabled(false)
    XCTAssertFalse(access.policy.autoStart)
    access.restorePolicy(access.policy)
    XCTAssertFalse(access.enabled)
    XCTAssertFalse(access.canResumeWithDirectSend(try XCTUnwrap(access.policy.clients.first)))
  }

  func testLegacyPolicyWithoutStartupFlagNeverLaunchesEvenForDirectClient() async throws {
    let (access, _, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let id = try XCTUnwrap(access.policy.clients.first?.id)
    await access.setDirectSend(id: id, enabled: true)
    let clients = try JSONSerialization.jsonObject(with: JSONEncoder().encode(access.policy.clients))
    let bytes = try JSONSerialization.data(withJSONObject: ["clients": clients])
    let previous = try JSONDecoder().decode(AgentPolicy.self, from: bytes)
    access.restorePolicy(previous)
    XCTAssertFalse(access.enabled)
    XCTAssertFalse(access.policy.autoStart)
    XCTAssertTrue(try XCTUnwrap(access.policy.clients.first).directSend)
    XCTAssertEqual(access.policy.clients, previous.clients)
  }
}

extension AgentAccessTests {
  func testLocalRemovalBoundaryAppliesToAllAgentHistoryOperations() async throws {
    let (access, fixture, directory) = try await setup()
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    access.removedThrough = { _ in 10 }
    let history = try await array(access, "read_messages", ["alias": "fixture"])
    XCTAssertEqual(history.map { $0["id"] as? String }, ["m3"])
    let search = try await array(access, "read_messages", ["alias": "fixture", "query": "ordinary"])
    XCTAssertFalse(search.contains { $0["id"] as? String == "m1" })
    let recent = try await object(access, "check_new_messages",
      ["alias": "fixture", "after": ["t": 1, "row": 1]])
    let messages = try XCTUnwrap(recent["messages"] as? [[String: Any]])
    XCTAssertEqual(messages.map { $0["id"] as? String }, ["m3"])
    let important = try await object(access, "find_important", ["alias": "fixture", "terms": ["urgent"]])
    XCTAssertTrue(try XCTUnwrap(important["messages"] as? [[String: Any]]).isEmpty)
    let stats = try await object(access, "chat_stats", ["alias": "fixture"])
    XCTAssertEqual(stats["messages"] as? Int, 1)
    XCTAssertEqual(fixture.counts().markReads, 0)
    XCTAssertEqual(fixture.counts().sent, 0)
  }
}

extension AgentAccessTests {
  /// Use a fresh access controller and authenticated local sockets for each "process".
  /// Inject policy storage, owner checks and transport. No system credentials are used.
  func testFreshProcessRestoresActualSocketWithoutChangingReadOnlyOrReviewMode() async throws {
    let dir = "/tmp/pv-restart-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let socket = dir + "/sock"
    let owner = profile
    var state = Data()
    var prompts = 0
    var authenticated = true
    let fixture = AgentFixture()
    let api = PingVela(
      transport: LocalTransport { path, data in try await fixture.request(path: path, body: data) })
    func newController() -> AgentAccess {
      let controller = AgentAccess(
        path: socket, persist: { policy in state = try JSONEncoder().encode(policy) },
        authenticate: { _ in prompts += 1; return authenticated })
      controller.knownProfiles = { [owner] }
      controller.resolve = { item in
        guard item.profile == owner, item.key == "room" else { return nil }
        return AgentRoute(api: api, service: .max, chat: nil, online: true)
      }
      return controller
    }
    func restart() throws -> AgentAccess {
      let controller = newController()
      controller.restorePolicy(try JSONDecoder().decode(AgentPolicy.self, from: state), available: [owner])
      return controller
    }
    func invoke(_ token: Data, tool: String, arguments: [String: String]) async -> [String: Any]? {
      let path = MCPWire.endpoint(token: token, base: socket)
      let reply = await Task.detached {
        let request: [String: Any] = [
          "jsonrpc": "2.0", "id": 7, "method": "tools/call",
          "params": ["name": tool, "arguments": arguments] as [String: Any]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: request) else { return Data() }
        return (try? MCPWire.call(data, token: token, path: path)) ?? Data()
      }.value
      guard let response = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] else { return nil }
      return response["result"] as? [String: Any]
    }
    let first = newController()
    defer { first.stop() }
    await first.setEnabled(true)
    let reviewID = await first.addClient(name: "Review fixture", profiles: [], grants: [grant], allowSend: true)
    let readID = await first.addClient(name: "Read fixture", profiles: [], grants: [grant], allowSend: false)
    let review = try XCTUnwrap(reviewID)
    let read = try XCTUnwrap(readID)
    let reviewExport = await first.export(id: review)
    let readExport = await first.export(id: read)
    let reviewKey = try XCTUnwrap(reviewExport)
    let readKey = try XCTUnwrap(readExport)
    await first.setAutoStart(true)
    XCTAssertTrue(first.policy.autoStart)
    first.stop()

    authenticated = false
    let initialPrompts = prompts
    let resumed = try restart()
    defer { resumed.stop() }
    XCTAssertTrue(resumed.enabled)
    XCTAssertFalse(resumed.policy.clients.contains(where: \.directSend))
    XCTAssertEqual(prompts, initialPrompts)
    let history = await invoke(readKey, tool: "read_messages", arguments: ["alias": "fixture"])
    XCTAssertNotNil(history?["content"])
    XCTAssertNil(history?["isError"])
    let action = ["alias": "fixture", "text": "synthetic only"]
    let denied = await invoke(readKey, tool: "send_message", arguments: action)
    XCTAssertEqual(denied?["isError"] as? Bool, true)
    let proposal = await invoke(reviewKey, tool: "send_message", arguments: action)
    XCTAssertNil(proposal?["isError"])
    XCTAssertEqual(resumed.proposals.count, 1)
    let pending = try XCTUnwrap(resumed.proposals.first)
    XCTAssertEqual(pending.clientID, review)
    await resumed.setDirectSend(id: review, enabled: true)
    XCTAssertFalse(resumed.policy.clients.contains(where: \.directSend))
    XCTAssertEqual(resumed.proposals.count, 1)
    resumed.stop()

    let another = try restart()
    defer { another.stop() }
    XCTAssertTrue(another.enabled)
    XCTAssertTrue(another.proposals.isEmpty)
    another.revokeClient(review)
    another.stop()
    let afterRevocation = try restart()
    defer { afterRevocation.stop() }
    let revoked = await invoke(reviewKey, tool: "list_chats", arguments: [:])
    let valid = await invoke(readKey, tool: "list_chats", arguments: [:])
    XCTAssertNil(revoked)
    XCTAssertNotNil(valid?["content"])
    await afterRevocation.setEnabled(false)
    afterRevocation.stop()
    let disabled = try restart()
    defer { disabled.stop() }
    XCTAssertFalse(disabled.enabled)
    XCTAssertFalse(disabled.policy.autoStart)
    let closed = await invoke(readKey, tool: "list_chats", arguments: [:])
    XCTAssertNil(closed)
    authenticated = true
    await disabled.setEnabled(true)
    let old = await invoke(readKey, tool: "read_messages", arguments: ["alias": "fixture"])
    XCTAssertNil(old)
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertEqual(fixture.counts().markReads, 0)
  }

  func testRemovalDuringAnAgentReadWithholdsRowsAndDropsOnlyMatchingProposals() async throws {
    let gate = AgentReadGate()
    let (access, fixture, directory) = try await setup(gate: gate)
    defer {
      access.stop()
      try? FileManager.default.removeItem(atPath: directory)
    }
    _ = try await object(access, "send_message", ["alias": "fixture", "text": "fixture proposal"])
    XCTAssertEqual(access.proposals.count, 1)
    access.discardChat(UnifiedChatID(profile: UUID(), key: grant.key))
    XCTAssertEqual(access.proposals.count, 1)
    fixture.armReadGate()
    var cutoff: Int64?
    access.removedThrough = { _ in cutoff }
    let inflight = Task { try await call(access, "read_messages", ["alias": "fixture"]) }
    for _ in 0..<100 where fixture.counts().reads == 0 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertGreaterThan(fixture.counts().reads, 0)
    cutoff = 10
    access.discardChat(UnifiedChatID(profile: profile, key: grant.key))
    XCTAssertTrue(access.proposals.isEmpty)
    await gate.release()
    let result = try await inflight.value
    XCTAssertEqual((result as? [String: Any])?["isError"] as? Bool, true)
    let current = try await array(access, "read_messages", ["alias": "fixture"])
    XCTAssertEqual(current.map { $0["id"] as? String }, ["m3"])
    XCTAssertEqual(fixture.counts().sent, 0)
    XCTAssertEqual(fixture.counts().markReads, 0)
  }
}

extension AgentAccessTests {
  func testTemporaryPersistenceErrorFallsBackToAClosedPolicyOnNextLaunch() async throws {
    try await checkRevokeAcrossRestart(failedWrites: 1)
  }

  func testDoublePersistenceFailureDoesNotRestoreRevokedKeyOnNextLaunch() async throws {
    try await checkRevokeAcrossRestart(failedWrites: 2)
  }

  private func checkRevokeAcrossRestart(failedWrites: Int) async throws {
    let dir = "/tmp/pv-restart-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(atPath: dir) }
    var state = Data()
    var failures = 0
    let identifier = UUID()
    let socket = dir + "/sock"
    let owner = AgentAccess(path: socket, persist: { policy in
      if failures > 0 {
        failures -= 1
        throw AgentFault.unavailable
      }
      state = try JSONEncoder().encode(policy)
    }, authenticate: { _ in true })
    owner.knownProfiles = { [identifier] }
    await owner.setEnabled(true)
    let id = await owner.addClient(name: "Room", profiles: [identifier], grants: [], allowSend: true)
    let client = try XCTUnwrap(id)
    let exported = await owner.export(id: client)
    let key = try XCTUnwrap(exported)
    await owner.setDirectSend(id: client, enabled: true)
    await owner.setAutoStart(true)
    XCTAssertTrue(owner.policy.autoStart)
    failures = failedWrites
    owner.revokeClient(client)
    XCTAssertFalse(owner.enabled)
    XCTAssertNotNil(owner.problem)
    owner.stop()
    if failedWrites == 2 {
      let stale = try JSONDecoder().decode(AgentPolicy.self, from: state)
      XCTAssertTrue(stale.autoStart)
      XCTAssertTrue(stale.clients.contains(where: \.directSend))
    }
    let resumed = AgentAccess(path: socket, persist: { _ in }, authenticate: { _ in true })
    defer { resumed.stop() }
    resumed.restorePolicy(try JSONDecoder().decode(AgentPolicy.self, from: state), available: [identifier])
    XCTAssertFalse(resumed.enabled, "Previously enabled policy must be replaced with locked settings")
    XCTAssertFalse(resumed.policy.clients.contains(where: \.directSend), "Previously direct client was restored")
    let response = await Task.detached {
      let packet = Data(#"{"jsonrpc":"2.0","id":9,"method":"ping"}"#.utf8)
      return try? MCPWire.call(packet, token: key, path: MCPWire.endpoint(token: key, base: socket))
    }.value
    XCTAssertNil(response, "Revoked key opened the local listener again")
    await resumed.setEnabled(true)
    XCTAssertTrue(resumed.enabled)
    XCTAssertTrue(resumed.policy.clients.isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: MCPWire.endpoint(token: key, base: socket)))
  }
}
