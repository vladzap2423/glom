import AppKit
import PingVela
import PingVelaDirect
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct Composer: View {
  let api: PingVela
  let direct: GoBridgeTransport?
  let key: String
  @ObservedObject var voice: VoiceController
  @Binding var reply: Message?
  let sent: () -> Void

  @State private var text = ""
  @State private var attachment: URL?
  @State private var recordingData: Data?
  @State private var sending = false
  @State private var loadedKey: String?
  @State private var activeKey: String?
  @State private var edited = false
  @State private var problem: String?
  private let accent = Color(red: 0.06, green: 0.55, blue: 0.52)

  private var hasContent: Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachment != nil
      || recordingData != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      if let reply {
        HStack(spacing: 9) {
          Capsule().fill(accent).frame(width: 3)
          VStack(alignment: .leading, spacing: 2) {
            Text("Ответ · \(reply.author)").font(.caption.weight(.semibold)).foregroundStyle(accent)
            Text(reply.body.isEmpty ? "Вложение" : reply.body)
              .font(.caption).lineLimit(1).foregroundStyle(.secondary)
          }
          Spacer()
          Button {
            self.reply = nil
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain).foregroundStyle(.secondary).help("Отменить ответ")
        }.fixedSize(horizontal: false, vertical: true)
      }
      if let attachment {
        HStack {
          Label(attachment.lastPathComponent, systemImage: "paperclip").lineLimit(1)
          Spacer()
          if sending { ProgressView().controlSize(.small) }
          else { Button("Убрать") { self.attachment = nil }.buttonStyle(.borderless) }
        }.font(.caption)
      }
      if voice.recording {
        HStack {
          Image(systemName: "record.circle.fill").foregroundStyle(.red)
          Text(voice.seconds >= 90 ? "Достигнут лимит 90 с" : "Запись · \(voice.seconds) с")
            .monospacedDigit()
          Spacer()
          Button("Отмена") { _ = voice.stopRecording() }
          Button("Завершить") { recordingData = voice.stopRecording() }
        }.font(.callout)
      } else if recordingData != nil {
        HStack {
          Label("Голосовое сообщение готово", systemImage: "waveform")
          Spacer()
          Button("Удалить") { recordingData = nil }.buttonStyle(.borderless)
        }.font(.caption)
      }
      HStack(alignment: .center, spacing: 8) {
        Menu {
          Button("Фото…") { chooseFile(photo: true) }
          Button("Файл…") { chooseFile(photo: false) }
        } label: {
          Image(systemName: "paperclip")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .controlSize(.large)
        .fixedSize()
        .frame(width: 32, height: 36)
        .help("Прикрепить файл")
        .disabled(sending || voice.recording || recordingData != nil || attachment != nil)
        TextField("Сообщение", text: $text, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(1...5)
          .frame(minHeight: 36, alignment: .center)
          .onSubmit { send() }
          .onKeyPress(phases: .down) { press in
            guard press.key == .return, !press.modifiers.contains(.shift) else { return .ignored }
            send()
            return .handled
          }
          .disabled(sending || loadedKey != key)
        Button {
          if hasContent && !voice.recording {
            send()
          } else if !voice.recording {
            Task {
              await voice.startRecording()
              if let error = voice.problem {
                problem = error
                voice.problem = nil
              }
            }
          }
        } label: {
          Image(systemName: hasContent && !voice.recording ? "arrow.up" : "mic.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(accent, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(sending || voice.recording)
        .help(hasContent ? "Отправить" : "Записать голосовое сообщение")
      }
      .padding(.horizontal, 8).padding(.vertical, 6)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
        .strokeBorder(.primary.opacity(0.08), lineWidth: 1))
    }
    .padding(12)
    .task(id: key) {
      if let previous = activeKey, previous != key, loadedKey == previous {
        let draft = text
        Task { _ = try? await api.saveDraft(key: previous, text: draft) }
      }
      if activeKey != key { _ = voice.stopRecording() }
      activeKey = key
      loadedKey = nil
      edited = false
      text = ""
      attachment = nil
      recordingData = nil
      let current = key
      do {
        let draft = try await api.draft(key: current)
        guard !Task.isCancelled, current == key else { return }
        if !edited && text.isEmpty { text = draft }
        loadedKey = current
      } catch {
        guard !Task.isCancelled else { return }
        loadedKey = current
        problem = "Не удалось загрузить черновик."
      }
    }
    .onChange(of: text) { _, _ in
      if loadedKey == key { edited = true }
    }
    .task(id: DraftIdentity(key: key, text: text, loaded: loadedKey)) {
      guard loadedKey == key else { return }
      let current = key
      let draft = text
      do {
        try await Task.sleep(nanoseconds: 600_000_000)
        _ = try await api.saveDraft(key: current, text: draft)
      } catch {
        if !Task.isCancelled { problem = "Не удалось сохранить черновик." }
      }
    }
    .onDisappear {
      _ = voice.stopRecording()
      if let current = loadedKey, current == key {
        let draft = text
        Task { _ = try? await api.saveDraft(key: current, text: draft) }
      }
    }
    .alert(
      "Сообщение",
      isPresented: Binding(
        get: { problem != nil }, set: { if !$0 { problem = nil } }
      )
    ) {
      Button("Закрыть", role: .cancel) { problem = nil }
    } message: {
      Text(problem ?? "")
    }
  }

  private struct DraftIdentity: Equatable {
    let key: String
    let text: String
    let loaded: String?
  }

  private func chooseFile(photo: Bool) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if photo { panel.allowedContentTypes = [.png, .jpeg] }
    if panel.runModal() == .OK { attachment = panel.url }
  }

  private func send() {
    guard hasContent, !sending, !voice.recording else { return }
    let current = key
    let body = text
    let replyID = reply?.id
    let file = attachment
    let pcm = recordingData
    sending = true
    problem = nil
    Task {
      defer { sending = false }
      do {
        if let pcm {
          let ogg = try VoiceCodec.encode(pcm)
          let duration = max(1, Int(ceil(Double(pcm.count) / 96_000)))
          _ = try await api.upload(
            key: current, name: "voice.ogg", data: ogg,
            caption: body.isEmpty ? nil : body, reply: replyID, kind: .voice, duration: duration)
        } else if let file {
          let scoped = file.startAccessingSecurityScopedResource()
          defer { if scoped { file.stopAccessingSecurityScopedResource() } }
          let photo = ["jpg", "jpeg", "png"].contains(file.pathExtension.lowercased())
          let kind: UploadKind = photo ? .photo : .document
          if let direct {
            try await AttachmentTransfer.send(file, via: direct, key: current,
              caption: body.isEmpty ? nil : body, reply: replyID, kind: kind)
          } else {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= 24 * 1024 * 1024 else { throw PingVelaError("TOO_LARGE") }
            let data = try Data(contentsOf: file)
            _ = try await api.upload(
              key: current, name: file.lastPathComponent, data: data,
              caption: body.isEmpty ? nil : body, reply: replyID, kind: kind)
          }
        } else {
          _ = try await api.send(key: current, text: body, reply: replyID)
        }
        guard activeKey == current else {
          _ = try? await api.saveDraft(key: current, text: "")
          sent()
          return
        }
        text = ""
        attachment = nil
        recordingData = nil
        reply = nil
        _ = try? await api.saveDraft(key: current, text: "")
        sent()
      } catch let error as PingVelaError where error.code == "TOO_LARGE" {
        problem = "Файл слишком большой для отправки. Лимит приложения — \(direct == nil ? 24 : 256) МБ."
      } catch let error as PingVelaError where error.code == "EMPTY_FILE" {
        problem = "Нельзя отправить пустой файл."
      } catch let error as PingVelaError {
        problem = "Отправка не подтверждена. Перед повтором проверьте чат (\(error.code))."
      } catch {
        problem = "Не удалось подготовить или отправить сообщение."
      }
    }
  }
}
