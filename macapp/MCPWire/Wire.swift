import CryptoKit
import Darwin
import Foundation

/// A one-request local channel. Never opens a TCP port or passes secrets on the command line.
public enum MCPWire {
  public static var path: String {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Caches/io.pingvela.mac/mcp.sock").path
  }
  // The filename is only a routing hint. A client must still authenticate each request.
  public static func endpoint(token: Data, base: String = MCPWire.path) -> String {
    let label = SHA256.hash(data: token).prefix(10).map { String(format: "%02x", $0) }.joined()
    return URL(fileURLWithPath: base).deletingLastPathComponent()
      .appendingPathComponent("m-" + label).path
  }
  public enum Failure: Error { case unavailable, invalid }
  static func socketFD() throws -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Failure.unavailable }
    configure(fd)
    return fd
  }
  static func configure(_ fd: Int32) {
    var one: Int32 = 1
    var timeout = timeval(tv_sec: 15, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
    setsockopt(
      fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    setsockopt(
      fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
  }
  static func withAddress(_ path: String, _ apply: (UnsafePointer<sockaddr>, socklen_t) -> Int32)
    throws
  {
    var address = sockaddr_un()
    let bytes = path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.invalid }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) {
      $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) })
    }
    let code = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        apply($0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard code == 0 else { throw Failure.unavailable }
  }
  static func verifyPeer(_ fd: Int32) throws {
    var uid: uid_t = 0
    var gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw Failure.invalid }
  }
  static func send(_ fd: Int32, _ payload: Data) throws {
    var size = UInt32(payload.count).bigEndian
    let frame = withUnsafeBytes(of: &size) { Data($0) } + payload
    try frame.withUnsafeBytes { bytes in
      var done = 0
      while done < bytes.count {
        let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: done), bytes.count - done)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { throw Failure.unavailable }
        done += n
      }
    }
  }
  static func receive(_ fd: Int32, max: Int) throws -> Data {
    func readBytes(_ count: Int) throws -> Data {
      var data = Data(count: count)
      try data.withUnsafeMutableBytes { bytes in
        var done = 0
        while done < count {
          let n = Darwin.read(fd, bytes.baseAddress!.advanced(by: done), count - done)
          if n < 0 && errno == EINTR { continue }
          guard n > 0 else { throw Failure.unavailable }
          done += n
        }
      }
      return data
    }
    let size = try readBytes(4).reduce(0) { ($0 << 8) | Int($1) }
    guard size > 0, size <= max else { throw Failure.invalid }
    return try readBytes(size)
  }

  public static func call(_ request: Data, token: Data, path: String = MCPWire.path) throws -> Data
  {
    guard token.count == 32, request.count <= 65536 else { throw Failure.invalid }
    let fd = try socketFD()
    defer { close(fd) }
    try withAddress(path) { connect(fd, $0, $1) }
    try verifyPeer(fd)
    let challenge = try receive(fd, max: 32)
    let key = SymmetricKey(data: token)
    let box = try AES.GCM.seal(request, using: key, authenticating: challenge + [0])
    guard let packet = box.combined else { throw Failure.invalid }
    try send(fd, packet)
    let reply = try AES.GCM.SealedBox(combined: receive(fd, max: 8 * 1024 * 1024))
    return try AES.GCM.open(reply, using: key, authenticating: challenge + [1])
  }
}

public final class MCPListener {
  private let source: DispatchSourceRead
  private let path: String
  private var running = true
  private let slots = DispatchSemaphore(value: 6)

  public init(path: String = MCPWire.path, token: Data, handle: @escaping (Data) async -> Data)
    throws
  {
    guard token.count == 32 else { throw MCPWire.Failure.invalid }
    let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
    let fm = FileManager.default
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let attrs = try fm.attributesOfItem(atPath: dir.path)
    guard attrs[.type] as? FileAttributeType == .typeDirectory,
      (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid()
    else { throw MCPWire.Failure.invalid }
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    if let attrs = try? fm.attributesOfItem(atPath: path) {
      guard attrs[.type] as? FileAttributeType == .typeSocket else { throw MCPWire.Failure.invalid }
      let probe = try MCPWire.socketFD()
      defer { close(probe) }
      if (try? MCPWire.withAddress(path) { connect(probe, $0, $1) }) != nil || errno != ECONNREFUSED
      {
        throw MCPWire.Failure.unavailable
      }
      try fm.removeItem(atPath: path)
    }
    let fd = try MCPWire.socketFD()
    do {
      try MCPWire.withAddress(path) { bind(fd, $0, $1) }
      guard chmod(path, 0o600) == 0, listen(fd, 8) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0
      else { throw MCPWire.Failure.unavailable }
    } catch {
      close(fd)
      throw error
    }
    self.path = path
    let source = DispatchSource.makeReadSource(
      fileDescriptor: fd, queue: DispatchQueue(label: "io.pingvela.agent"))
    self.source = source
    let key = SymmetricKey(data: token)
    source.setCancelHandler { close(fd) }
    source.setEventHandler { [slots] in
      let client = accept(fd, nil, nil)
      guard client >= 0 else { return }
      guard slots.wait(timeout: .now()) == .success else {
        close(client)
        return
      }
      _ = fcntl(client, F_SETFL, 0)
      MCPWire.configure(client)
      DispatchQueue.global(qos: .utility).async {
        do {
          try MCPWire.verifyPeer(client)
          let challenge = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
          try MCPWire.send(client, challenge)
          let packet = try MCPWire.receive(client, max: 65536 + 28)
          let box = try AES.GCM.SealedBox(combined: packet)
          let request = try AES.GCM.open(box, using: key, authenticating: challenge + [0])
          Task {
            let response = await handle(request)
            DispatchQueue.global(qos: .utility).async {
              defer {
                close(client)
                slots.signal()
              }
              guard
                let reply = try? AES.GCM.seal(response, using: key, authenticating: challenge + [1])
                  .combined
              else { return }
              try? MCPWire.send(client, reply)
            }
          }
        } catch {
          close(client)
          slots.signal()
        }
      }
    }
    source.resume()
  }
  public func stop() {
    guard running else { return }
    running = false
    source.cancel()
    unlink(path)
  }
  deinit { stop() }
}
