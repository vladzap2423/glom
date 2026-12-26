import ImageIO
import PingVela
import SwiftUI

struct ThreadBubble: View {
    let message: Message
    let client: PingVela
    @ObservedObject var media: ThreadMedia
    let reply: () -> Void
    let beforeMedia: () -> Void

    @AppStorage("autoTranscribe") private var autoTranscribe = false
    @Environment(\.scenePhase) private var phase
    @State private var expanded = Set<ThreadPart>()
    private var content: String {
        let text = message.body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for file in message.files {
            switch file.kind {
            case .photo where ["[фото]", "[фотография]", "[photo]"].contains(text): return ""
            case .voice where ["[голосовое сообщение]", "[голосовое]", "[voice]"].contains(text): return ""
            case .audio where ["[аудио]", "[audio]"].contains(text): return ""
            case .document where ["[файл]", "[документ]"].contains(text): return ""
            default: break
            }
        }
        return message.body
    }
    private var mine: Bool { message.author == "Вы" }
    private var delivery: String? {
        guard mine, let status = message.delivery else { return nil }
        switch status {
        case "accepted": return "Принято сервисом"
        case "delivered": return "Доставлено"
        case "delivered_some": return "Доставлено части группы"
        case "read": return "Прочитано"
        case "read_some": return "Прочитано частью группы"
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !mine && !message.author.isEmpty {
                Text(verbatim: message.author).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            }
            if message.forwarded == true {
                Label("Переслано", systemImage: "arrowshape.turn.up.right").font(.caption).foregroundStyle(.secondary)
            }
            if let quote = message.quote {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: quote.author).bold()
                    Text(verbatim: quote.body).lineLimit(3)
                }
                .font(.subheadline)
                .padding(8)
                .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            } else if message.reply != nil {
                Label("Ответ на сообщение", systemImage: "arrowshape.turn.up.left").font(.caption).foregroundStyle(.secondary)
            }
            if !content.isEmpty {
                Text(verbatim: message.body).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(message.files, id: \.index) { file in
                attachment(file, part: ThreadPart(id: message.id, index: file.index))
            }
            if !message.reactions.isEmpty {
                Text(verbatim: message.reactions.map { "\($0.emoji) \($0.count)" }.joined(separator: "  ")).font(.footnote)
            }
            HStack(spacing: 6) {
                Text(Date(timeIntervalSince1970: Double(message.time) / 1000), style: .time)
                if let delivery {
                    Label(delivery, systemImage: message.delivery == "accepted" ? "checkmark" : "checkmark.circle")
                        .foregroundStyle(message.delivery?.hasPrefix("read") == true ? accent : Color.secondary)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

        }
        .padding(.vertical, 9)
        .padding(.horizontal, message.files.contains { $0.kind == .photo } ? 8 : 13)
        .background(mine ? accent.opacity(0.17) : canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu {
            Button(action: reply) { Label("Ответить", systemImage: "arrowshape.turn.up.left") }
            if !content.isEmpty {
                Button { UIPasteboard.general.string = message.body } label: { Label("Копировать", systemImage: "doc.on.doc") }
            }
        }
        .accessibilityAction(named: "Ответить", reply)
        .padding(mine ? .leading : .trailing, 40)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    @ViewBuilder
    private func attachment(_ file: Attachment, part: ThreadPart) -> some View {
        let audio = file.kind == .voice || file.kind == .audio
        let busy = media.loading == part || media.playing == part
        let play = {
            beforeMedia()
            media.open(file, part: part, key: message.key, client: client)
        }
        if file.kind == .photo {
            InlinePhoto(client: client, key: message.key, part: part, file: file, busy: busy, open: play)
        } else if audio {
            HStack(spacing: 10) {
                Button(action: play) {
                    if media.loading == part { ProgressView() }
                    else { Image(systemName: busy ? "stop.circle.fill" : "play.circle.fill").font(.system(size: 40)) }
                }
                .frame(width: 44, height: 44)
                .accessibilityLabel(busy ? "Остановить" : "Воспроизвести")
                VStack(alignment: .leading, spacing: 3) {
                    Image(systemName: "waveform").font(.title2).foregroundStyle(accent)
                    if file.duration > 0 && file.duration < 86_400 {
                        let seconds = Int(file.duration.rounded(.up))
                        Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if file.kind == .voice {
                    Spacer(minLength: 18)
                    Button {
                        if media.transcripts[part] != nil {
                            if expanded.contains(part) { expanded.remove(part) } else { expanded.insert(part) }
                        } else if media.recognizing == part {
                            media.cancelSpeech()
                        } else {
                            expanded.insert(part)
                            media.transcribe(part, key: message.key, client: client)
                        }
                    } label: {
                        Image(systemName: media.recognizing == part ? "stop.circle" :
                            (expanded.contains(part) && media.transcripts[part] != nil ? "chevron.up" : "text.bubble"))
                            .font(.headline).frame(width: 38, height: 34)
                            .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                    }
                    .accessibilityLabel(media.recognizing == part ? "Отменить распознавание" :
                        expanded.contains(part) ? "Свернуть текст" : "Показать текст")
                    .onDisappear { media.removePending(part) }
                    .task(id: autoTranscribe && phase == .active) {
                        guard autoTranscribe && phase == .active else { return }
                        do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                        media.transcribe(part, key: message.key, client: client, automatic: true)
                    }
                }
            }.frame(maxWidth: 200,alignment: .leading)
            if expanded.contains(part), let transcript = media.transcripts[part] {
                Text(verbatim: transcript).font(.subheadline).textSelection(.enabled).padding(.top,4)
            }
        } else {
            Button(action: play) {
                HStack(spacing: 10) {
                    if busy { ProgressView() }
                    else { Image(systemName: file.kind == .video ? "video.fill" : "doc.fill").font(.title2) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: file.name.isEmpty ? "Сохранить файл" : file.name)
                            .font(.subheadline.weight(.medium)).lineLimit(2)
                        if let size = file.size, size > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Image(systemName: "arrow.down.circle")
                }.frame(minHeight: 44)
            }
        }
    }
}

private struct InlinePhoto: View {
    let client: PingVela
    let key: String
    let part: ThreadPart
    let file: Attachment
    let busy: Bool
    let open: () -> Void
    @State private var preview: UIImage?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Button(action: open) {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .frame(maxWidth: 238, maxHeight: 285, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Label("Открыть фото", systemImage: "photo").frame(minHeight: 44)
            }
        }
        .accessibilityLabel("Открыть фото")
        .overlay { if busy { ProgressView().padding(10).background(.regularMaterial, in: Circle()) } }
        .task(id: phase == .active) {
            guard phase == .active, preview == nil, file.transient != true,
                  let bytes = file.size, (1...5_242_880).contains(bytes) else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let data = try? await client.download(key: key, id: part.id, index: part.index).data,
                  !Task.isCancelled, data.count <= 5_242_880 else { return }
            let image = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 720] as CFDictionary)
            }.value
            if let image, !Task.isCancelled { preview = UIImage(cgImage: image) }
        }
    }
}
