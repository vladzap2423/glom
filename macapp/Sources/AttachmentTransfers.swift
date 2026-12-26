import AppKit
import PingVela
import SwiftUI

enum AttachmentTransfer {
  // The chosen file is replaced only once the entire stream has been verified.
  static func save(to url: URL, write: (FileHandle) async throws -> Int64) async throws {
    let fm = FileManager.default
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let dir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
      appropriateFor: url, create: true)
    defer { try? fm.removeItem(at: dir) }
    let partial = dir.appendingPathComponent("attachment")
    guard fm.createFile(atPath: partial.path, contents: nil, attributes: [.posixPermissions: 0o600])
    else { throw PingVelaError("TRANSFER_STORAGE") }
    let file = try FileHandle(forUpdating: partial)
    do {
      let count = try await write(file)
      guard count > 0, try file.seekToEnd() == UInt64(count) else {
        throw PingVelaError("TRANSFER_INCOMPLETE")
      }
      try file.synchronize()
      try file.close()
      try Task.checkCancellation()
    } catch {
      try? file.close()
      throw error
    }
    if fm.fileExists(atPath: url.path) {
      _ = try fm.replaceItemAt(url, withItemAt: partial, options: .usingNewMetadataOnly)
    } else {
      try fm.moveItem(at: partial, to: url)
    }
  }

  static func send(_ url: URL, via direct: GoBridgeTransport, key: String, caption: String?,
    reply: String?, kind: UploadKind) async throws {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    let size = try file.seekToEnd()
    guard size > 0 else { throw PingVelaError("EMPTY_FILE") }
    guard size <= 256 << 20 else { throw PingVelaError("TOO_LARGE") }
    try file.seek(toOffset: 0)
    _ = try await direct.uploadStream(key: key, name: url.lastPathComponent, source: file,
      size: Int64(size), caption: caption, reply: reply, kind: kind)
  }
}

// A shelf belongs to one open profile. Only jobs from before this launch can be
// offered as interrupted uploads. Never replay a send on startup or on reconnect.
@MainActor final class TransferShelf: ObservableObject {
  @Published private(set) var jobs: [TransferStatus] = []
  @Published private(set) var busy: Set<String> = []
  @Published private(set) var unconfirmed: Set<String> = []
  private weak var client: GoBridgeTransport?

  private var generation: UInt64 = 0

  func invalidate() {
    generation &+= 1
    client = nil
    jobs = []
    busy = []
    unconfirmed = []
  }

  func open(_ direct: GoBridgeTransport) async {
    guard client !== direct else { return }
    invalidate()
    let stamp = generation
    client = direct
    do {
      let list = try await direct.listTransfers()
      guard client === direct, generation == stamp else { return }
      jobs = list.filter { $0.key != nil && $0.resumable == true &&
        ["staging", "paused", "ready", "uncertain", "sent", "failed"].contains($0.state) }
    } catch {
      if client === direct, generation == stamp { client = nil }
    }
  }

  func save(to url: URL, via direct: GoBridgeTransport, key: String, id: String, index: Int) async throws {
    let stamp = generation
    let job = client === direct ? jobs.first {
      $0.direction == "download" && $0.key == key && $0.id == id && ($0.index ?? 0) == index
        && ["paused", "ready"].contains($0.state)
    } : nil
    if let job {
      try await act(job, via: direct, url: url)
      return
    }
    do {
      try await AttachmentTransfer.save(to: url) {
        try await direct.downloadStream(key: key, id: id, destination: $0, index: index)
      }
    } catch let error as PingVelaError where error.code == "DOWNLOAD_INTERRUPTED" {
      if let list = try? await direct.listTransfers(), client === direct, stamp == generation {
        for item in list where item.direction == "download" && item.state == "paused"
          && item.key == key && item.id == id && (item.index ?? 0) == index
          && !jobs.contains(where: { $0.transferId == item.transferId }) {
          jobs.append(item)
        }
      }
      throw error
    }
  }

  func act(_ job: TransferStatus, via direct: GoBridgeTransport, url: URL?) async throws {
    let id = job.transferId
    guard client === direct, let job = jobs.first(where: { $0.transferId == id && $0.key == job.key }),
      busy.insert(id).inserted else { throw PingVelaError("TRANSFER_BUSY") }
    let stamp = generation
    defer { if stamp == generation { busy.remove(id) } }
    if let url {
      guard !unconfirmed.contains(id) else { throw PingVelaError("SEND_UNCONFIRMED") }
      switch (job.direction, job.state) {
      case ("upload", "staging"):
        guard job.name == url.lastPathComponent else { throw PingVelaError("TRANSFER_PREFIX_MISMATCH") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        do {
          _ = try await direct.resumeUpload(transferId: id, source: file)
        } catch let error as PingVelaError where error.code == "SEND_UNCONFIRMED" {
          // A receipt may have been lost. Do not offer a second send.
          if client === direct, stamp == generation { unconfirmed.insert(id) }
          throw error
        }
      case ("download", "paused"), ("download", "ready"):
        try await AttachmentTransfer.save(to: url) {
          try await direct.resumeDownload(transferId: id, destination: $0)
        }
      default: throw PingVelaError("TRANSFER_STATE")
      }
    } else {
      try await direct.discardTransfer(transferId: id)
    }
    if client === direct, stamp == generation { jobs.removeAll { $0.transferId == id } }
  }
}

struct RecoveredAttachments: View {
  @ObservedObject var shelf: TransferShelf
  let direct: GoBridgeTransport
  let key: String
  let refresh: () -> Void
  @State private var problem: String?

  var body: some View {
    if let job = shelf.jobs.first(where: { $0.key == key }) {
      let upload = job.direction == "upload"
      let label = job.name ?? "Вложение"
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Image(systemName: upload ? "arrow.up.doc" : "arrow.down.doc")
          VStack(alignment: .leading, spacing: 2) {
            Text(label).lineLimit(1).truncationMode(.middle)
            Text(description(job)).foregroundStyle(.secondary)
          }
          Spacer()
          if shelf.busy.contains(job.transferId) {
            ProgressView().controlSize(.small)
          } else {
            if upload && job.state == "staging" && !shelf.unconfirmed.contains(job.transferId) {
              Button("Продолжить отправку…") {
                let panel = NSOpenPanel()
                panel.message = "Выберите исходный файл «" + label + "» для отправки в этот чат."
                panel.prompt = "Отправить"
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                if panel.runModal() == .OK, let url = panel.url { run(job, url) }
              }
            } else if !upload && ["paused", "ready"].contains(job.state) {
              Button("Сохранить…") {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = (label as NSString).lastPathComponent
                if panel.runModal() == .OK, let url = panel.url { run(job, url) }
              }
            }
            Button { run(job, nil) } label: { Image(systemName: "xmark.circle") }
              .buttonStyle(.plain).help("Убрать из незавершённых передач на этом Mac")
          }
        }
        if let problem { Text(problem).foregroundStyle(.red) }
      }.font(.callout).padding(.horizontal, 14).padding(.top, 8)
        .onChange(of: job.transferId) { problem = nil }
    }
  }

  private func description(_ job: TransferStatus) -> String {
    if shelf.unconfirmed.contains(job.transferId) { return "Отправка не подтверждена. Проверьте переписку." }
    switch job.state {
    case "sent": return "Файл уже отправлен"
    case "uncertain": return "Отправка не подтверждена. Проверьте переписку."
    case "failed": return "Передача не завершена"
    case "ready": return "Файл готов к сохранению"
    default: return job.direction == "upload" ? "Отправка прервана" : "Загрузка прервана"
    }
  }

  private func run(_ job: TransferStatus, _ url: URL?) {
    problem = nil
    Task {
      do {
        try await shelf.act(job, via: direct, url: url)
        if url != nil && job.direction == "upload" { refresh() }
      } catch let error as PingVelaError where ["TRANSFER_PREFIX_MISMATCH", "TRANSFER_INCOMPLETE"].contains(error.code) {
        problem = "Файл изменился. Выберите исходный файл."
      } catch let error as PingVelaError where error.code == "SEND_UNCONFIRMED" {
        problem = nil
      } catch {
        problem = "Не удалось завершить передачу. Проверьте файл и подключение."
      }
    }
  }
}
