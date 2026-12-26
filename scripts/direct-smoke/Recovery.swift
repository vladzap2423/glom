// Run from check-swift.sh with the isolated TDJSON fixture.
import Foundation
import PingVela
import PingVelaDirect

let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let root = dir.appendingPathComponent("live")
let slot = UUID()
let key = Data(repeating: 3, count: 32)
let recovery = Data(repeating: 4, count: 32)
let data = Data((0..<519_037).map { UInt8(truncatingIfNeeded: $0 * 7) })
let file = dir.appendingPathComponent("sample.bin")
try data.write(to: file)
func openProfile() throws -> GoBridgeTransport {
    try .openTelegram(directory: root, slot: slot, key: key,
                      library: dir.appendingPathComponent("mock.dylib"),
                      apiID: 1, apiHash: String(repeating: "a", count: 32))
}
func call(_ profile: GoBridgeTransport, _ op: String, _ input: [String: Any]) async throws -> Data {
    try await profile.request(path: "v1/" + op, body: JSONSerialization.data(withJSONObject: input))
}
let profile = try openProfile()
let chats = try await call(profile, "chats", [:])
let chat = try JSONSerialization.jsonObject(with: chats) as! [[String:Any]]
let name = chat[0]["key"] as! String
let start = try await call(profile, "uploadStart", ["key": name, "name": "sample.bin", "size": data.count])
let job = try JSONDecoder().decode(TransferStatus.self, from: start)
_ = try await call(profile, "uploadChunk", ["transferId": job.transferId, "offset": 0,
                                            "base64": data.prefix(9742).base64EncodedString()])
try profile.close()
let next = try openProfile()
let jobs = try await next.listTransfers()
precondition(jobs.count == 1 && jobs[0].bytes == 9742)
let input = try FileHandle(forReadingFrom: file)
let sent = try await next.resumeUpload(transferId: job.transferId, source: input)
try input.close()
precondition(sent.receipt == .accepted && sent.id == "102")
let download = try await call(next, "downloadStart", ["key": name, "id": "102"])
var current = try JSONDecoder().decode(TransferStatus.self, from: download)
for _ in 0..<150 where current.state == "downloading" {
    try await Task.sleep(nanoseconds: 20_000_000)
    let reply = try await call(next, "transferStatus", ["transferId": current.transferId])
    current = try JSONDecoder().decode(TransferStatus.self, from: reply)
}
precondition(current.state == "ready")
try next.close()
let last = try openProfile()
let copy = dir.appendingPathComponent("copy.bin")
try data.prefix(32977).write(to: copy)
let output = try FileHandle(forUpdating: copy)
_ = try await last.resumeDownload(transferId: current.transferId, destination: output)
try output.close()
try last.close()
let result = try Data(contentsOf: copy)
precondition(result == data)
let archive = dir.appendingPathComponent("test.pvmb")
let restored = dir.appendingPathComponent("offline")
try MobileBackup.exportProfile(provider: .telegram, root: root, slot: slot, archive: archive,
                               profileKey: key, recoveryKey: recovery)
let original = try MobileBackup.restore(provider: .telegram, root: restored, slot: slot,
                                        archive: archive, recoveryKey: recovery)
precondition(original == key)
let offline = try GoBridgeTransport.openRestoredTelegram(directory: restored, slot: slot, key: original)
try Data().write(to: copy)
let fromArchive = try FileHandle(forWritingTo: copy)
_ = try await offline.downloadStream(key: name, id: "102", destination: fromArchive)
try fromArchive.close()
try offline.close()
let saved = try Data(contentsOf: copy)
precondition(saved == data)
print("PASS Swift client, XCFramework, upload and download restart, encrypted archive, offline recovery")
