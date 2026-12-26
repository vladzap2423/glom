import AppKit
import AVFoundation
import ImageIO
import PingVela
import PingVelaDirect
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct MediaTile: View {
  let api: PingVela
  let direct: GoBridgeTransport?
  let transfers: TransferShelf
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
  @State private var movie: MemoryVideo?
  @State private var busy = false
  @State private var problem: String?
  @State private var wav: Data?
  @State private var transcriptExpanded = false
  @State private var playbackLevels: [CGFloat] = []

  private let teal = Color(red: 0.13, green: 0.54, blue: 0.51)
  private var id: String { "\(key.count):\(key)\(message.id.count):\(message.id):\(file.index)" }
  private var isVisual: Bool { isImage || file.kind == .video }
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
    VStack(alignment: .leading, spacing: isVisual ? 0 : 9) {
      if isVisual {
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
      if !isVisual, let problem {
        Text(problem)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .onChange(of: transcriptID) { transcriptExpanded = false }
    .task(id: id) {
      guard preview == nil, !busy else { return }
      if isImage {
        await loadPreview()
      } else if MemoryVideo.shouldPreview(file) {
        await loadVideo(open: false)
      }
    }
  }

  private var imageTile: some View {
    Button {
      if file.kind == .video {
        Task { await loadVideo(open: true) }
      } else if let preview {
        MediaViewer.showImage(preview, title: name) {
          guard let data = try? await download() else { return nil }
          return Self.image(data, maxPixels: 2400)
        }
      } else {
        Task { await loadPreview() }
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
            } else if isImage {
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
    .help(isImage ? "Открыть изображение" : "Воспроизвести видео")
    .accessibilityLabel(isImage ? "Открыть изображение" : "Воспроизвести видео")
    .overlay(alignment: .bottomLeading) {
      if file.kind == .video {
        HStack(spacing: 6) {
          Image(systemName: "play.fill")
          if file.duration > 0 { Text(durationLabel).monospacedDigit() }
          else if let size = file.size, size > 0 {
            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
          }
        }
        .font(.caption).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(0.65), in: Capsule()).padding(8).allowsHitTesting(false)
      }
    }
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
          if let direct {
            try await transfers.save(to: url, via: direct, key: key, id: message.id, index: file.index)
          } else {
            let data = try await download()
            try data.write(to: url, options: .atomic)
          }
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
    } catch let error as PingVelaError where error.code == "DOWNLOAD_INTERRUPTED" {
      problem = "Загрузка прервана. Нажмите «Сохранить» ещё раз, чтобы продолжить."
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

  private func loadVideo(open: Bool) async {
    await run("Не удалось открыть видео. Проверьте подключение и формат файла.") {
      let clip: MemoryVideo
      if let movie {
        clip = movie
      } else {
        let data = try await download()
        clip = MemoryVideo(data: data, mimeType: file.mimeType, name: saveName)
        if !open {
          let frame = try await clip.thumbnail()
          try Task.checkCancellation()
          preview = NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
          movie = clip
        }
      }
      if open {
        let tracks = try await clip.asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first, try await clip.asset.load(.isPlayable) else { throw MediaError.invalidData }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let size = CGRect(origin: .zero, size: natural).applying(transform).size
        try Task.checkCancellation()
        guard size.width > 0, size.height > 0 else { throw MediaError.invalidData }
        MediaViewer.play(clip, title: name, size: size)
      }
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
    return MediaLayout.fittedSize(imageSize: preview.size, maxSize: MediaLayout.previewLimit)
  }

  static func image(_ data: Data, maxPixels: Int) -> NSImage? {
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

struct PhotoTileKey: LayoutValueKey {
  static let defaultValue = false
}

/// Wrap captions, sender names and quotes against the actual thumbnail width.
/// A separate measurement pass avoids storing image sizes in chat state.
struct PhotoColumn: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let image = subviews.first { $0[PhotoTileKey.self] }
    let width = image?.sizeThatFits(.unspecified).width ?? 208
    let column = subviews.count > 1 ? max(128, width) : width
    let fit = ProposedViewSize(width: column, height: nil)
    let height = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(fit).height }
    return CGSize(width: column, height: height + CGFloat(max(0, subviews.count - 1)) * 5)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let fit = ProposedViewSize(width: bounds.width, height: nil)
    var y = bounds.minY
    for item in subviews {
      let size = item.sizeThatFits(fit)
      let x = item[PhotoTileKey.self] ? bounds.midX - size.width / 2 : bounds.minX
      item.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: fit)
      y += size.height + 5
    }
  }
}

enum MediaLayout {
  static let previewLimit = CGSize(width: 288, height: 300)

  // Only discard a placeholder when the matching attachment is present.
  static func caption(_ body: String, hasVoice: Bool, visual: Attachment.Kind? = nil) -> String {
    let label = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if hasVoice && ["［Голосовое сообщение］", "[Голосовое сообщение]", "Голосовое сообщение"].contains(label) {
      return ""
    }
    switch (visual, label) {
    case (.photo, "[Фото]"), (.photo, "［Фото］"), (.video, "[Видео]"), (.video, "［Видео］"),
         (.sticker, "[Стикер]"), (.sticker, "［Стикер］"): return ""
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
