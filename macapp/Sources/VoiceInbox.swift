import Combine
import Foundation
import PingVela
import PingVelaDirect

@MainActor final class VoiceInbox: ObservableObject {
  @Published private(set) var text = [String: String]()
  @Published private(set) var levels = [String: [CGFloat]]()
  @Published private(set) var pending = Set<String>()
  @Published private(set) var errors = [String: String]()
  private var worker: Task<Void, Never>?
  private var scan: Task<Void, Never>?
  private var jobs = [Job]()
  private var closed = false
  private let speech = VoiceController()
  private var store: TranscriptStore?
  private let profile: UUID
  private var heads = [String: String]()
  private var missingHeadScans = [String: Date]()
  private let boot = Date().addingTimeInterval(-300)
  private let recognize: ((Data, String) async throws -> String)?
  private let maxPending = 64
  private struct Job {
    let id: String
    let language: String
    let message: Message
    let file: Attachment
    let api: PingVela
    let manual: Bool
    let cachedOnly: Bool
  }

  init(
    _ profile: UUID, store: TranscriptStore? = nil,
    recognize: ((Data, String) async throws -> String)? = nil
  ) {
    self.profile = profile
    self.store = store
    self.recognize = recognize
  }
  static var enabled: Bool {
    UserDefaults.standard.object(forKey: "autoVoiceText") as? Bool ?? true
  }
  static func id(_ message: Message, _ file: Attachment, _ language: String) -> String {
    "\(language):\(message.key.utf8.count):\(message.key):\(message.id):\(message.time):\(file.index)"
  }

  // Read only the changed tails. This never selects a conversation or sends receipts.
  func changed(_ chats: [Chat], api: PingVela, telegram: Bool,
    removedThrough: @escaping (String) -> Int64? = { _ in nil }) {
    guard !closed, Self.enabled else { return }
    var updates = [(String, String?)]()
    for chat in chats {
      let head = chat.lastId
      let previous = heads[chat.key]
      let hasUnread = (chat.unread ?? 0) > 0
      if let head, head != previous {
        heads[chat.key] = head
        // On first observation inspect only the recent tail. Later head changes can
        // safely catch up the delta even when messages arrived during a long offline gap.
        if previous != nil || isRecent(chat.lastTime) || (hasUnread && chat.lastTime == nil) {
          updates.append((chat.key, previous))
        }
      } else if head == nil && hasUnread && (missingHeadScans[chat.key] ?? .distantPast) <= Date() {
        missingHeadScans[chat.key] = Date().addingTimeInterval(15)
        // Some providers omit lastId for a gap or partial contact row. Fetch a bounded
        // recent tail; don't invent a head or repeatedly walk old history.
        updates.append((chat.key, previous))
      }
    }
    guard !updates.isEmpty else { return }
    let previous = scan
    let currentHeads = heads
    scan = Task { [weak self] in
      await previous?.value
      guard let self, !closed else { return }
      // SDK chat pages are already ordered by latest activity.
      for (key, old) in updates {
        guard !Task.isCancelled, !closed, Self.enabled else { return }
        do {
          let rows = try await api.messages(key: key, take: 50, localOnly: telegram ? nil : true)
          let cutoff = removedThrough(key)
          let visible = rows.filter { LocalHistory.visible($0, after: cutoff) }
          let candidates = Self.newVoiceMessages(visible, after: old, since: self.boot)
          // Queue newest first so a burst doesn't make a fresh voice wait behind old work.
          for m in candidates {
            for file in m.files where file.kind == .voice {
              enqueue(
                m, file, api: api,
                language: UserDefaults.standard.string(forKey: "language") ?? "ru-RU")
            }
          }
        } catch {
          if heads[key] == currentHeads[key] { heads[key] = old }
        }
      }
    }
  }

  func enqueue(
    _ message: Message, _ file: Attachment, api: PingVela, language: String, manual: Bool = false,
    cachedOnly: Bool = false
  ) {
    let id = Self.id(message, file, language)
    guard !closed, file.kind == .voice, !pending.contains(id), text[id] == nil,
      manual || cachedOnly || (Self.enabled && errors[id] == nil)
    else { return }
    guard pending.count < maxPending else {
      if manual { errors[id] = "Очередь расшифровки заполнена. Повторите попытку позже." }
      return
    }
    errors[id] = nil
    pending.insert(id)
    let job = Job(
      id: id, language: language, message: message, file: file, api: api, manual: manual,
      cachedOnly: cachedOnly)
    if manual {
      jobs.insert(job, at: 0)
    } else if let older = jobs.firstIndex(where: { !$0.manual && $0.message.time < message.time }) {
      jobs.insert(job, at: older)
    } else {
      jobs.append(job)
    }
    guard worker == nil else { return }
    worker = Task {
      defer { worker = nil }
      while !jobs.isEmpty && !Task.isCancelled {
        let job = jobs.removeFirst()
        if job.cachedOnly || job.manual || Self.enabled { await process(job) }
        pending.remove(job.id)
      }
    }
  }

  private func process(_ job: Job) async {
    let id = job.id
    do {
      if store == nil && recognize == nil {
        let uuid = profile
        store = try? await Task.detached {
          guard let key = try Local.keys().load(uuid) else { throw PingVelaError("KEY_MISSING") }
          return try TranscriptStore(root: Local.root, profileID: uuid, key: key)
        }.value
      }
      try Task.checkCancellation()
      if job.file.transient != true, let cached = await store?.record(id) {
        if !cached.levels.isEmpty { levels[id] = cached.levels }
        remember(cached.text, id: id)
        return
      }
      if job.cachedOnly { return }
      guard job.file.duration <= 180 else {
        errors[id] = "Запись длиннее трёх минут."
        return
      }
      let payload = try await job.api.download(
        key: job.message.key, id: job.message.id, index: job.file.index)
      try Task.checkCancellation()
      guard let source = payload.data, !source.isEmpty else { throw PingVelaError("EMPTY_AUDIO") }
      let wav = try await Self.decode(source)
      let bars = await Task.detached(priority: .utility) { VoiceLevels.extract(wav) }.value
      if levels.count >= 160, let old = levels.keys.first { levels.removeValue(forKey: old) }
      levels[id] = bars
      try Task.checkCancellation()
      guard job.manual || Self.enabled else { return }
      let result: String
      if let recognize {
        result = try await recognize(wav, job.language)
      } else {
        speech.transcribe(id, wav: wav, language: job.language)
        let deadline = Date().addingTimeInterval(95)
        while speech.transcribing.contains(id) && Date() < deadline {
          try await Task.sleep(for: .milliseconds(100))
        }
        defer { speech.reset() }
        guard let value = speech.transcripts[id] else {
          errors[id] = speech.problem ?? "Не удалось распознать речь. Повторите попытку."
          return
        }
        result = value
      }
      try Task.checkCancellation()
      remember(result, id: id)
      if job.file.transient != true { try? await store?.write(result, for: id, levels: bars) }
    } catch {
      guard !Task.isCancelled else { return }
      errors[id] =
        (error as? PingVelaError)?.code == "VOICE_DECODING_FAILED"
        ? "Не удалось декодировать запись." : "Не удалось загрузить запись для расшифровки."
    }
  }

  private func remember(_ value: String, id: String) {
    if text.count >= 128, let key = text.keys.first {
      text.removeValue(forKey: key)
      levels.removeValue(forKey: key)
    }
    text[id] = value
  }

  private func isRecent(_ stamp: Int64?) -> Bool {
    guard let stamp else { return false }
    return Date(timeIntervalSince1970: Double(stamp) / 1000) >= boot
  }

  // Results are newest first. If a known head is still in the bounded page, use it
  // as the exact boundary; otherwise only fall back to the short startup window.
  static func newVoiceMessages(_ rows: [Message], after oldID: String?, since boot: Date)
    -> [Message]
  {
    let ordered = rows.sorted { ($0.cursor.t, $0.cursor.row) > ($1.cursor.t, $1.cursor.row) }
    if let oldID, let index = ordered.firstIndex(where: { $0.id == oldID }) {
      return Array(ordered[..<index])
    }
    return ordered.filter { Date(timeIntervalSince1970: Double($0.time) / 1000) >= boot }
  }

  nonisolated static func decode(_ source: Data) async throws -> Data {
    try await Task.detached(priority: .utility) {
      source.starts(with: Data("RIFF".utf8)) ? source : try VoiceCodec.decode(source)
    }.value
  }
  func stop() {
    closed = true
    scan?.cancel()
    worker?.cancel()
    jobs.removeAll()
    speech.reset()
  }
}
