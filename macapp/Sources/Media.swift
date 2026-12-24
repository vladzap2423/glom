import AppKit
import ImageIO
import PingVela
import PingVelaDirect
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct MediaTile: View {
  let api: PingVela
  let key: String
  let message: Message
  let file: Attachment
  @ObservedObject var voice: VoiceController
  @ObservedObject var inbox: VoiceInbox
  var photoTime: String? = nil
  var inlineVoiceStamp = false
  @AppStorage("autoVoiceText") private var autoVoiceText = true
  private var transcriptID: String { VoiceInbox.id(message, file, language) }

  @AppStorage("language") private var language = "ru-RU"
  @State private var preview: NSImage?
  @State private var enlarged: NSImage?
  @State private var busy = false
  @State private var problem: String?
  @State private var wav: Data?
  @State private var transcriptExpanded = false
  @State private var playbackLevels: [CGFloat] = []

  private let teal = Color(red: 0.13, green: 0.54, blue: 0.51)
  private var id: String { "\(key.count):\(key)\(message.id.count):\(message.id):\(file.index)" }
  private var isImage: Bool { file.kind == .photo || file.kind == .sticker }
  private var name: String {
    let leaf = file.name.components(separatedBy: CharacterSet(charactersIn: "/\\")).last ?? ""
    let cleaned = leaf.components(separatedBy: .controlCharacters).joined()
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
      switch file.kind {
      case .photo: return "Изображение"
      case .sticker: return "Стикер"
      case .voice: return "Голосовое сообщение"
      case .audio: return "Аудиофайл"
      case .video: return "Видеофайл"
      default: return "Файл"
      }
    }
    return cleaned
  }

  private var saveName: String {
    guard (name as NSString).pathExtension.isEmpty, let mimeType = file.mimeType else {
      return name
    }
    let mime = String(mimeType.prefix { $0 != ";" })
    let suffix = mime == "audio/ogg" ? "ogg" : UTType(mimeType: mime)?.preferredFilenameExtension
    guard let suffix else { return name }
    return "\(name).\(suffix)"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: isImage ? 0 : 9) {
      if isImage {
        imageTile
      } else if file.kind == .voice {
        voiceTile
          .task(id: transcriptID + String(autoVoiceText)) {
            inbox.enqueue(
              message, file, api: api, language: language,
              cachedOnly: !autoVoiceText)
          }
      } else {
        fileTile
      }
      if !isImage, let problem {
        Text(problem)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .onChange(of: transcriptID) { transcriptExpanded = false }
    .task(id: id) {
      if isImage, preview == nil, !busy { await loadPreview() }
    }
    .sheet(isPresented: Binding(get: { enlarged != nil }, set: { if !$0 { enlarged = nil } })) {
      if let enlarged {
        VStack(spacing: 0) {
          HStack {
            Text(name).font(.headline).lineLimit(1)
            Spacer()
            Button("Закрыть") { self.enlarged = nil }
              .keyboardShortcut(.cancelAction)
          }
          .padding(12)
          Image(nsImage: enlarged)
            .resizable()
            .scaledToFit()
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.92))
        }
        .frame(minWidth: 360, idealWidth: 760, minHeight: 280, idealHeight: 580)
      }
    }
  }

  private var imageTile: some View {
    Button {
      Task {
        if preview == nil {
          await loadPreview()
          return
        }
        await run("Не удалось открыть изображение.") {
          let data = try await download()
          guard let image = Self.image(data, maxPixels: 2400) else { throw MediaError.invalidData }
          enlarged = image
        }
      }
    } label: {
      Group {
        if let preview {
          Image(nsImage: preview).resizable().aspectRatio(contentMode: .fit)
        } else {
          ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color.gray.opacity(0.12))
            if busy {
              ProgressView().controlSize(.small)
            } else {
              Label("Загрузить", systemImage: "photo")
            }
          }
        }
      }
      .frame(width: photoSize.width, height: photoSize.height)
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .help("Открыть изображение")
    .accessibilityLabel("Открыть изображение")
    .overlay(alignment: .topTrailing) {
      saveButton.foregroundStyle(.white).background(.black.opacity(0.43), in: Circle()).padding(7)
    }
    .overlay(alignment: .bottomTrailing) {
      if let photoTime {
        Text(photoTime).font(.caption.monospacedDigit()).foregroundStyle(.white)
          .padding(.horizontal, 7).padding(.vertical, 3)
          .background(.black.opacity(0.5), in: Capsule()).padding(7).allowsHitTesting(false)
      }
    }
    .overlay {
      if let problem {
        Text(problem).font(.caption).multilineTextAlignment(.center).padding(6)
          .background(.regularMaterial, in: .rect(cornerRadius: 8)).allowsHitTesting(false)
      }
    }
  }

  private var transcript: String? { inbox.text[transcriptID] ?? voice.transcripts[id] }
  private var voiceTile: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 10) {
        Button {
          if voice.playing == id {
            voice.play(id, wav: Data())
          } else {
            Task {
              await run("Не удалось загрузить голосовое сообщение.") {
                let audio = try await voiceAudio()
                voice.play(id, wav: audio)
              }
            }
          }
        } label: {
          ZStack {
            Circle().fill(teal)
            if busy {
              ProgressView().controlSize(.small)
            } else {
              Image(systemName: voice.playing == id ? "stop.fill" : "play.fill")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .offset(x: voice.playing == id ? 0 : 1)
            }
          }.frame(width: 40, height: 40)
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityLabel(voice.playing == id ? "Остановить" : "Воспроизвести")

        VStack(alignment: .leading, spacing: 2) {
          WaveformView(
            levels: inbox.levels[transcriptID] ?? playbackLevels,
            progress: voice.playing == id ? voice.progress : 0
          )
          .frame(height: 23).accessibilityLabel("Звуковая дорожка")
          HStack(spacing: 4) {
            Text(durationLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if inlineVoiceStamp {
              Spacer(minLength: 0)
              MessageStamp(m: message)
            }
          }
        }
        HStack(spacing: 3) {
          if inbox.pending.contains(transcriptID) && transcript == nil {
            ProgressView().controlSize(.small).frame(width: 30, height: 27)
              .accessibilityLabel("Распознавание речи")
          } else {
            let toggle =
              transcript == nil
              ? "Распознать речь" : (transcriptExpanded ? "Скрыть текст" : "Показать текст")
            Button {
              if transcript != nil {
                withAnimation(.easeInOut(duration: 0.16)) { transcriptExpanded.toggle() }
              } else {
                inbox.enqueue(message, file, api: api, language: language, manual: true)
              }
            } label: {
              HStack(spacing: 1) {
                Image(
                  systemName: transcript == nil
                    ? "waveform" : (transcriptExpanded ? "chevron.up" : "chevron.down")
                )
                .font(.system(size: 9, weight: .bold))
                Text("А").font(.system(size: 14, weight: .semibold, design: .rounded))
              }
              .frame(width: 32, height: 26).background(
                teal.opacity(0.16), in: .rect(cornerRadius: 7))
            }.buttonStyle(.plain).help(toggle).accessibilityLabel(toggle)
          }
          saveButton
        }
      }
      if let error = inbox.errors[transcriptID], transcript == nil {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(error).font(.caption).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
          Button("Повторить") {
            inbox.enqueue(message, file, api: api, language: language, manual: true)
          }
          .buttonStyle(.borderless).font(.caption)
        }
      }
      if transcriptExpanded, let transcript {
        Divider()
        Text(verbatim: transcript).font(.body).textSelection(.enabled).fixedSize(
          horizontal: false, vertical: true)
      }
    }.frame(maxWidth: 292, alignment: .leading)
  }

  private var durationLabel: String {
    guard file.duration.isFinite, file.duration >= 0, file.duration < Double(Int.max) else {
      return "—"
    }
    let seconds = Int(file.duration)
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  private var fileTile: some View {
    HStack(spacing: 9) {
      Image(systemName: fileIcon)
        .font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
        .frame(width: 38, height: 42)
        .background(fileColor.gradient, in: .rect(cornerRadius: 10))
      VStack(alignment: .leading, spacing: 3) {
        Text(name).font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle).help(name)
        Text(fileDetails).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 6)
      if file.kind == .audio {
        Button {
          Task { await playAudio() }
        } label: {
          Image(systemName: voice.playing == id ? "stop.fill" : "play.fill")
        }
        .buttonStyle(.borderless).help("Воспроизвести аудио")
        .accessibilityLabel("Воспроизвести аудио")
      }
      saveButton
    }.frame(maxWidth: 294, alignment: .leading)
  }
  private var ext: String { String((saveName as NSString).pathExtension.uppercased().prefix(12)) }
  private var fileDetails: String {
    var parts = [ext.isEmpty ? "Файл" : ext]
    if let size = file.size, size > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
    if (file.kind == .video || file.kind == .audio) && file.duration > 0 {
      parts.append(durationLabel)
    }
    return parts.joined(separator: " · ")
  }
  private var fileColor: Color {
    switch ext {
    case "PDF": return .red
    case "XLS", "XLSX", "CSV": return .green
    case "ZIP", "RAR", "7Z": return .orange
    case "DOC", "DOCX": return .blue
    default: return teal
    }
  }

  private var fileIcon: String {
    switch file.kind {
    case .audio: return "music.note"
    case .video: return "film"
    default:
      switch ext {
      case "XLS", "XLSX", "CSV": return "tablecells"
      case "ZIP", "RAR", "7Z": return "doc.zipper"
      default: return "doc.text.fill"
      }
    }
  }

  private var saveButton: some View {
    Button {
      Task {
        await run("Не удалось сохранить файл.") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = saveName
          panel.canCreateDirectories = true
          guard await panel.begin() == .OK, let url = panel.url else { return }
          let data = try await download()
          try data.write(to: url, options: .atomic)
        }
      }
    } label: {
      Image(systemName: "arrow.down.to.line").font(.system(size: 14, weight: .medium))
        .frame(width: 27, height: 27).contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .help("Сохранить файл…")
    .accessibilityLabel("Сохранить файл")
  }

  private enum MediaError: Error { case invalidData }

  private func run(_ message: String, action: () async throws -> Void) async {
    guard !busy else { return }
    busy = true
    problem = nil
    defer { busy = false }
    do {
      try await action()
    } catch let error as PingVelaError where error.code == "VOICE_DECODING_FAILED" {
      problem = "Файл получен, но аудиоформат не удалось прочитать."
    } catch is CancellationError {
      return
    } catch {
      if !Task.isCancelled { problem = message }
    }
  }

  private func loadPreview() async {
    await run("Не удалось загрузить изображение.") {
      let data = try await download()
      guard let image = Self.image(data, maxPixels: 600) else { throw MediaError.invalidData }
      preview = image
    }
  }

  private func download() async throws -> Data {
    let payload = try await api.download(key: key, id: message.id, index: file.index)
    try Task.checkCancellation()
    guard let data = payload.data, !data.isEmpty else { throw MediaError.invalidData }
    return data
  }

  private func voiceAudio() async throws -> Data {
    if let wav { return wav }
    let source = try await download()
    let audio = try await VoiceInbox.decode(source)
    playbackLevels = await Task.detached(priority: .utility) { VoiceLevels.extract(audio) }.value
    wav = audio
    return audio
  }

  private func playAudio() async {
    if voice.playing == id {
      voice.play(id, wav: Data())
      return
    }
    await run("Не удалось воспроизвести аудио.") {
      let source = try await download()
      let audio =
        source.starts(with: Data("OggS".utf8)) ? try await VoiceInbox.decode(source) : source
      voice.play(id, wav: audio)
    }
  }

  private var photoSize: CGSize {
    guard let preview else { return CGSize(width: 208, height: 145) }
    return MediaLayout.fittedSize(imageSize: preview.size, maxSize: CGSize(width: 310, height: 360))
  }

  private static func image(_ data: Data, maxPixels: Int) -> NSImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ]
    guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return NSImage(
      cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
  }
}

private struct WaveformView: View {
  let levels: [CGFloat]
  let progress: Double
  var body: some View {
    GeometryReader { proxy in
      HStack(alignment: .center, spacing: 2) {
        if levels.isEmpty {
          ForEach(0..<40, id: \.self) { i in
            Circle().fill(Double(i) / 40 < progress ? Color.sea : Color.secondary.opacity(0.45))
              .frame(maxWidth: .infinity, maxHeight: 3)
          }
        } else {
          ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
            Capsule()
              .fill(
                Double(index) / Double(max(1, levels.count)) < progress
                  ? Color.sea : Color.secondary.opacity(0.55)
              )
              .frame(maxWidth: .infinity)
              .frame(height: max(3, proxy.size.height * level))
          }
        }
      }
      .frame(height: proxy.size.height)
    }
  }
}

enum MediaLayout {
  // MAX uses full-width brackets for attachment-only messages in local history.
  static func caption(_ body: String, hasVoice: Bool) -> String {
    guard hasVoice else { return body }
    switch body.trimmingCharacters(in: .whitespacesAndNewlines) {
    case "［Голосовое сообщение］", "[Голосовое сообщение]", "Голосовое сообщение": return ""
    default: return body
    }
  }

  static func fittedSize(imageSize: CGSize, maxSize: CGSize) -> CGSize {
    guard imageSize.width > 0, imageSize.height > 0, maxSize.width > 0, maxSize.height > 0 else {
      return .zero
    }
    let scale = min(maxSize.width / imageSize.width, maxSize.height / imageSize.height, 1)
    return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
  }
}
