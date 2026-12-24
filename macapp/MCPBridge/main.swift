import Foundation
import MCPWire

// Stdout is reserved for newline-delimited JSON-RPC. Never echo requests or credentials.
let env = ProcessInfo.processInfo.environment
let options = Array(CommandLine.arguments.dropFirst())
if options == ["--pair-codex"] {
  exit(MainActor.assumeIsolated { CodexPairing.pair() })
}
let codex = options == ["--codex"]
let token: Data
if codex {
  guard let stored = CodexPairing.credential() else {
    FileHandle.standardError.write(Data("PingVela requires a paired Codex desktop client.\n".utf8))
    exit(1)
  }
  token = stored
} else {
  guard options.isEmpty, let encoded = env["PINGVELA_MCP_TOKEN"],
    let provided = Data(base64Encoded: encoded),
    provided.count == 32
  else {
    FileHandle.standardError.write(
      Data("Missing PingVela MCP token. Copy the configuration from PingVela settings.\n".utf8))
    exit(1)
  }
  token = provided
}
let socketPath =
  codex
  ? MCPWire.endpoint(token: token) : (env["PINGVELA_MCP_SOCKET"] ?? MCPWire.endpoint(token: token))
while let line = readLine() {
  let data = Data(line.utf8)
  guard !data.isEmpty else { continue }
  var id: Any = NSNull()
  do {
    guard data.count <= 65536,
      let request = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw MCPWire.Failure.invalid }
    if request["id"] == nil, request["method"] != nil { continue }
    id = request["id"] ?? NSNull()
    let reply = try MCPWire.call(
      data, token: token, path: socketPath)
    FileHandle.standardOutput.write(reply + [10])
  } catch {
    let error: [String: Any] = [
      "jsonrpc": "2.0", "id": id,
      "error": [
        "code": -32000,
        "message": "Open PingVela and check MCP access and credentials.",
      ],
    ]
    if let data = try? JSONSerialization.data(withJSONObject: error) {
      FileHandle.standardOutput.write(data + [10])
    }
  }
}
