// Copied only into the isolated test bundle, never into the shipping app.
// All accounts, files and TDLib replies in this program are synthetic.
import AppKit
import PingVela
import PingVelaDirect

@MainActor func macRestartProbe() {
  Task {
    do {
      guard Bundle.main.bundleIdentifier == "io.pingvela.restart-test",
        let path = ProcessInfo.processInfo.environment["PV_MAC_PROBE"],
        let phase = ProcessInfo.processInfo.environment["PV_MAC_PHASE"],
        let frameworks = Bundle.main.privateFrameworksURL
      else { exit(7) }
      let dir = URL(fileURLWithPath: path)
      let library = frameworks.appendingPathComponent("isolated.dylib")
      let slot = UUID(uuidString: "b2a1a39e-cc1e-4e8d-a193-d01e158022de")!
      let profile = Profile(id: slot, service: .tg, name: "Synthetic")
      let client = try GoBridgeTransport.openTelegram(directory: dir.appendingPathComponent("profiles"),
        slot: slot, key: Data(repeating: 3, count: 32), library: library,
        apiID: 1, apiHash: String(repeating: "a", count: 32))
      let session = Session(profile, fresh: ["qr", "stage"].contains(phase))
      session.transport = client
      let file = dir.appendingPathComponent("sample.bin")
      let saved = dir.appendingPathComponent("output.bin")
      @MainActor func wait(_ label: String, _ check: () -> Bool) async throws {
        for _ in 0..<500 {
          if check() { return }
          try await Task.sleep(for: .milliseconds(20))
        }
        print("TIMEOUT", label, session.busy, session.waiting, session.offline,
          session.auth?.step ?? "nil", session.chats.count, session.transfers.jobs.count)
        exit(11)
      }
      func request(_ op: String, _ body: [String:Any]) async throws -> Data {
        try await client.request(path: "v1/" + op, body: JSONSerialization.data(withJSONObject: body))
      }
      func marker(_ name: String) throws {
        try Data().write(to: dir.appendingPathComponent(name), options: .atomic)
      }

      if phase == "qr" {
        session.begin("phone", phone: "+12025550123")
        try await wait("first challenge") { !session.busy && session.auth?.step == "code" }
        session.begin("qr")
        try await wait("switch to QR") { session.auth?.step == "qr" }
        guard TelegramChallengeView.qrImage(session.auth?.qr) != nil else { exit(12) }
        await session.stop(erase: false).value
        exit(0)
      }
      if phase == "stage" {
        session.begin("phone", phone: "+12025550123")
        try await wait("code") { !session.busy && session.auth?.step == "code" }
        session.submit(.answer, ["code":"00000"])
        try await wait("rejected code") { !session.busy && session.auth?.step == "code" &&
          session.error == TelegramDesktop.loginError("PHONE_CODE_INVALID") }
        session.submit(.answer, ["code":"12345"])
        try await wait("password") { !session.busy && session.auth?.step == "password" }
        session.submit(.answer, ["password":"fixture"])
      } else {
        session.begin()
      }
      try await wait("synchronized") { session.ready && !session.offline && !session.chats.isEmpty }
      let key = session.chats[0].key
      let shelf = session.transfers
      switch phase {
      case "stage":
        let sample = try Data(contentsOf: file)
        let start = try await request("uploadStart", ["key":key, "size":sample.count,
          "kind":"document","name":"sample.bin"])
        let job = try JSONDecoder().decode(TransferStatus.self, from: start)
        _ = try await request("uploadChunk", ["transferId":job.transferId, "offset":0,
          "base64":sample.prefix(9789).base64EncodedString()])
        // Exercise the same orderly stop as applicationShouldTerminate.
        await session.stop(erase: false).value
        exit(0)
      case "upload":
        try await wait("staging") { shelf.jobs.count == 1 }
        let job = shelf.jobs[0]
        guard job.key == key, job.bytes == 9789, job.state == "staging" else { exit(13) }
        let wrong = dir.appendingPathComponent("other/sample.bin")
        do {
          try await shelf.act(job, via: client, url: wrong)
          exit(14)
        } catch let error as PingVelaError where error.code == "TRANSFER_PREFIX_MISMATCH" {}
        try await shelf.act(job, via: client, url: file)
        guard shelf.jobs.isEmpty else { exit(15) }
        await session.stop(erase: false).value
        exit(0)
      case "interrupt":
        try await shelf.save(to: saved, via: client, key: key, id: "102", index: 0)
        exit(16)
      case "download":
        try await wait("paused") { shelf.jobs.count == 1 }
        let job = shelf.jobs[0]
        guard job.key == key, job.state == "paused", job.bytes == 2 << 20 else { exit(17) }
        try await shelf.save(to: saved, via: client, key: key, id: "102", index: 0)
        guard try Data(contentsOf: saved) == Data(contentsOf: file), shelf.jobs.isEmpty else { exit(18) }
        await session.stop(erase: false).value
        exit(0)
      case "unconfirmed":
        try await AttachmentTransfer.send(file, via: client, key: key, caption: nil, reply: nil, kind: .document)
        exit(19)
      case "reconcile":
        try await wait("uncertain") { shelf.jobs.count == 1 }
        let job = shelf.jobs[0]
        guard job.key == key, job.state == "uncertain" else { exit(20) }
        do {
          try await shelf.act(job, via: client, url: file)
          exit(21)
        } catch let error as PingVelaError where error.code == "TRANSFER_STATE" {}
        try await shelf.act(job, via: client, url: nil)
        guard try await client.listTransfers().isEmpty else { exit(22) }
        try marker("done")
        await session.stop(erase: false).value
        exit(0)
      default: exit(23)
      }
    } catch {
      print("PROBE_ERROR", (error as? PingVelaError)?.code ?? "LOCAL_FAILURE")
      exit(24)
    }
  }
}
