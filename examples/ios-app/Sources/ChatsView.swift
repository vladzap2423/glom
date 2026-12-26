import AVFoundation
import ImageIO
import PhotosUI
import PingVela
import PingVelaDirect
import SwiftUI
import UniformTypeIdentifiers

private enum ThreadScrollTarget: Hashable { case end }

private struct ThreadEnd: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, newer in newer }
    }
}

private struct ThreadStart: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

struct ConversationView: View {
    let chat: Chat
    let client: PingVela
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("autoRead") private var autoRead = true
    @StateObject private var history = ThreadHistory()
    @StateObject private var voice = VoiceDraft()
    @StateObject private var media = ThreadMedia()
    @State private var draft = ""
    @State private var reply: Message?
    @State private var sending = false
    @State private var reading = false
    @State private var readID: String?
    @State private var visibleEnd: String?
    @State private var active = false
    @State private var feedback: String?
    @State private var selection: PhotosPickerItem?
    @State private var photoDraft: Data?
    @State private var loadingPhoto = false
    @State private var importing = false
    @State private var pickingPhoto = false
    @State private var fileDraft: (name: String, data: Data)?
    @State private var firstFrame: CGRect?
    @State private var pageTask: Task<Void, Never>?
    @FocusState private var composing: Bool

    private var eligible: String? {
        guard active, scenePhase == .active, UIApplication.shared.applicationState == .active,
              !media.exporting, media.image == nil, !importing, !pickingPhoto, selection == nil, history.syncError == nil,
              !history.paging, let last = history.rows.last, last.id == visibleEnd,
              last.author != "Вы", last.id != readID else { return nil }
        return last.id
    }

    var body: some View {
        VStack(spacing: 0) {
            timeline
            composer
        }
            .background(backdrop)
            .navigationTitle(chat.title.isEmpty ? "Чат" : chat.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { Task { await history.refresh(chat, client: client) } } label: {
                            Label("Обновить", systemImage: "arrow.clockwise")
                        }
                        Button { if let id = eligible { Task { await markRead(id) } } } label: {
                            Label("Отметить прочитанным", systemImage: "checkmark.circle")
                        }
                        .disabled(eligible == nil || reading)
                        if media.playing != nil {
                            Button(action: media.stopPlayback) { Label("Остановить аудио", systemImage: "stop.circle") }
                        }
                    } label: { Label("Действия чата", systemImage: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: Binding(get: { media.image != nil }, set: { if !$0 { media.image = nil } })) {
                NavigationStack {
                    Group {
                        if let photo = media.image, scenePhase == .active {
                            Image(uiImage: photo).resizable().scaledToFit()
                        } else {
                            backdrop.ignoresSafeArea()
                        }
                    }
                    .navigationTitle("Фото")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Готово") { media.image = nil }
                        }
                    }
                }
            }
            .fileExporter(isPresented: $media.exporting, document: media.document, contentType: .data,
                          defaultFilename: media.filename) { result in
                media.document = nil
                if case .failure = result { feedback = "Не удалось сохранить файл." }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data], onCompletion: importFile)
            .photosPicker(isPresented: $pickingPhoto, selection: $selection, matching: .images)
            .task(id: selection) {
                if let selection { await preparePhoto(selection) }
            }
            .task(id: active && scenePhase == .active) {
                if active && scenePhase == .active { await history.observe(chat, client: client) }
            }
            .task(id: autoRead ? eligible : nil) {
                guard autoRead, let id = eligible else { return }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                if autoRead && !Task.isCancelled { await markRead(id, automatic: true) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
                if let raw = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   AVAudioSession.InterruptionType(rawValue: raw) == .began {
                    voice.interrupt()
                    media.stop()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange)) { _ in
                if voice.recording { voice.interrupt() }
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active {
                    if phase == .background { media.stop() }
                    else { media.stopPlayback() }
                    if !voice.requesting { voice.interrupt() }
                }
            }
            .onAppear { active = true }
            .onDisappear {
                active = false
                pageTask?.cancel()
                media.stop()
                voice.discard()
            }
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        historyHeader(proxy, height: viewport.size.height)
                        let snapshot = history.rows
                        ForEach(Array(snapshot.enumerated()), id: \.element.id) { index, message in
                            VStack(spacing: 5) {
                                if index == 0 || !Calendar.current.isDate(date(message), inSameDayAs: date(snapshot[index - 1])) {
                                    Text(date(message), format: .dateTime.day().month(.wide).year())
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 12).padding(.vertical, 5)
                                        .background(.regularMaterial, in: Capsule())
                                        .padding(.vertical, 6)
                                }
                                ThreadBubble(message: message, client: client, media: media) {
                                    reply = message
                                    composing = true
                                } beforeMedia: {
                                    voice.stopPreview()
                                }
                                .disabled(voice.recording || voice.requesting)
                            }
                            .background {
                                if index == 0 {
                                    GeometryReader { row in
                                        Color.clear.preference(key: ThreadStart.self,
                                                               value: row.frame(in: .named("conversation")))
                                    }
                                }
                            }
                            .id(message.id)
                        }
                        if let id = history.rows.last?.id {
                            GeometryReader { end in
                                Color.clear.preference(key: ThreadEnd.self, value: [id: end.frame(in: .named("conversation")).maxY])
                            }
                            .frame(height: 1)
                            .id(ThreadScrollTarget.end)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
                .coordinateSpace(name: "conversation")
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await history.refresh(chat, client: client) }
                .onPreferenceChange(ThreadStart.self) { firstFrame = $0 }
                .onPreferenceChange(ThreadEnd.self) { frames in
                    let end = frames.first
                    visibleEnd = end.map { $0.value > 0 && $0.value <= viewport.size.height + 1 } == true ? end?.key : nil
                }
                .onChange(of: history.rows.last?.id) { next in
                    if next != nil && (visibleEnd != nil || !didOpen) {
                        didOpen = true
                        proxy.scrollTo(ThreadScrollTarget.end, anchor: .bottom)
                    }
                }
                .onChange(of: viewport.size.height) { _ in
                    if visibleEnd != nil { proxy.scrollTo(ThreadScrollTarget.end, anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !history.rows.isEmpty && visibleEnd == nil {
                        Button { withAnimation { proxy.scrollTo(ThreadScrollTarget.end, anchor: .bottom) } } label: {
                            Image(systemName: "arrow.down").font(.headline).frame(width: 44, height: 44)
                                .background(.thickMaterial, in: Circle()).shadow(color: .black.opacity(0.09), radius: 5)
                        }
                        .accessibilityLabel("К последнему сообщению")
                        .padding(10)
                    }
                }
            }
        }
    }

    @State private var didOpen = false

    private func date(_ row: Message) -> Date { Date(timeIntervalSince1970: Double(row.time) / 1000) }

    @ViewBuilder
    private func historyHeader(_ proxy: ScrollViewProxy, height: CGFloat) -> some View {
        if history.rows.isEmpty {
            if history.refreshing { ProgressView("Загружаем сообщения…") }
            else {
                Notice(title: "Пока нет сообщений", icon: "bubble.left", detail: "Потяните вниз, чтобы обновить историю.")
            }
        } else if !history.reachedStart {
            Button {
                pageTask = Task {
                    guard let anchor = history.rows.first?.id, !history.paging else { return }
                    await history.earlier(chat, client: client)
                    guard !Task.isCancelled, history.rows.first?.id != anchor,
                          let frame = firstFrame, frame.maxY >= 0, frame.minY < height else { return }
                    // Align the same point in the old first row and in the viewport.
                    let space = height - frame.height
                    let fraction = space > 1 ? min(1, max(0, frame.minY / space)) : 0
                    proxy.scrollTo(anchor, anchor: UnitPoint(x: 0.5, y: fraction))
                }
            } label: {
                if history.paging { ProgressView() }
                else { Label("Загрузить ранее", systemImage: "clock.arrow.circlepath") }
            }
            .font(.subheadline.weight(.medium))
            .frame(height: 44)
            .disabled(history.paging)
            if let hint = history.historyHint {
                Text(hint).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func markRead(_ id: String, automatic: Bool = false) async {
        guard eligible == id, !reading, !Task.isCancelled else { return }
        reading = true
        defer { reading = false }
        do {
            let current: Chat?
            if chat.source == "Telegram" {
                // TDLib lacks scoped metadata reads. Refresh if its head has advanced.
                if chat.lastId == id { current = chat }
                else {
                    let chats = try await client.chats(.init(source: chat.source, take: 100))
                    current = chats.first { $0.key == chat.key }
                }
            } else {
                current = try await client.chatsByKeys([chat.key]).first
            }
            guard let current, current.key == chat.key, current.lastId == id,
                  eligible == id, !Task.isCancelled, (!automatic || autoRead) else { return }
            if automatic && (current.unread ?? 0) <= 0 { return }
            let result = try await client.markRead(key: chat.key, lastId: id, remote: true)
            if result.ok { readID = id }
            else { feedback = "Не удалось отметить чат прочитанным." }
        } catch {
            if !Task.isCancelled { feedback = "Не удалось отметить чат прочитанным." }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let warning = media.error ?? feedback ?? voice.error ?? history.syncError {
                HStack {
                    Text(warning).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    if history.syncError == warning {
                        Button("Повторить") { Task { await history.refresh(chat, client: client) } }
                    } else if media.error != nil || feedback != nil {
                        Button { media.error = nil; feedback = nil } label: {
                            Label("Закрыть", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        }
                    }
                }
            }
            if let reply {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3, height: 36)
                    VStack(alignment: .leading) {
                        Text(verbatim: reply.author).bold().foregroundStyle(accent)
                        Text(verbatim: reply.body.isEmpty ? "Вложение" : reply.body).lineLimit(1)
                    }
                    .font(.subheadline)
                    Spacer()
                    Button { self.reply = nil } label: {
                        Label("Отменить ответ", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    }
                    .disabled(sending)
                }
            }
            if voice.recording {
                HStack {
                    Label("Запись", systemImage: "waveform").foregroundStyle(.red)
                    Spacer()
                    Button("Отмена") { voice.discard() }
                    Button("Готово") { voice.finish() }.buttonStyle(.borderedProminent)
                }
            } else if let pcm = voice.pcm {
                HStack(spacing: 12) {
                    Button { media.stopPlayback(); voice.preview() } label: {
                        Label("Прослушать", systemImage: "play.circle.fill").labelStyle(.iconOnly).font(.title)
                    }
                    Button(action: voice.stopPreview) {
                        Label("Остановить", systemImage: "stop.circle").labelStyle(.iconOnly).font(.title)
                    }
                    Text("\(voice.duration) с")
                    Spacer()
                    Button("Отмена") { voice.discard() }
                    Button {
                        voice.stopPreview()
                        send(data: pcm, name: "voice.ogg", kind: .voice, duration: voice.duration)
                    } label: { sendIcon }
                }
                .disabled(sending)
            } else {
                if photoDraft != nil || fileDraft != nil {
                    HStack {
                        if let photoDraft, let image = UIImage(data: photoDraft) {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 9))
                                .accessibilityLabel("Предпросмотр фото")
                        } else if let fileDraft {
                            Label(fileDraft.name, systemImage: "doc").lineLimit(2)
                        }
                        Spacer()
                        Button("Отмена") { photoDraft = nil; fileDraft = nil }.disabled(sending)
                    }
                }
                HStack(alignment: .bottom, spacing: 6) {
                    Menu {
                        Button { pickingPhoto = true } label: {
                            Label("Фото", systemImage: "photo")
                        }
                        Button { importing = true } label: { Label("Файл", systemImage: "doc") }
                    } label: {
                        Label("Вложение", systemImage: "plus.circle.fill").labelStyle(.iconOnly)
                            .font(.title2).frame(width: 40, height: 44)
                    }
                    .disabled(photoDraft != nil || fileDraft != nil)
                    TextField(photoDraft != nil || fileDraft != nil ? "Подпись" : "Сообщение", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($composing)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(canvas, in: RoundedRectangle(cornerRadius: 20))
                    if loadingPhoto || voice.requesting || sending {
                        ProgressView().frame(width: 44, height: 44)
                    } else if let photoDraft {
                        Button { send(data: photoDraft, name: "photo.jpg", kind: .photo) } label: { sendIcon }
                    } else if let fileDraft {
                        Button { send(data: fileDraft.data, name: fileDraft.name, kind: .document) } label: { sendIcon }
                    } else if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            media.stop()
                            composing = false
                            Task { await voice.start() }
                        } label: {
                            Label("Записать голосовое", systemImage: "mic.fill")
                                .labelStyle(.iconOnly).font(.title3).frame(width: 44, height: 44)
                        }
                    } else {
                        Button { send() } label: { sendIcon }
                    }
                }
                .disabled(loadingPhoto || voice.requesting || sending)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial)
    }

    private var sendIcon: some View {
        Image(systemName: "arrow.up.circle.fill").font(.largeTitle)
            .frame(width: 44, height: 44).accessibilityLabel("Отправить")
    }

    private func send(data: Data? = nil, name: String = "", kind: UploadKind? = nil, duration: Int? = nil) {
        guard !sending else { return }
        let submitted = draft
        let text = submitted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard data != nil || !text.isEmpty else { return }
        let replyID = reply?.id
        sending = true
        feedback = nil
        Task {
            defer { sending = false }
            do {
                let response: Note
                if let data, let kind {
                    let payload = kind == .voice ? try await Task.detached { try VoiceCodec.encode(data) }.value : data
                    response = try await client.upload(key: chat.key, name: name, data: payload,
                                                       caption: text.isEmpty || kind == .voice ? nil : submitted,
                                                       reply: replyID, kind: kind, duration: duration)
                } else {
                    response = try await client.send(key: chat.key, text: submitted, reply: replyID)
                }
                if kind == .voice { voice.discard() }
                else if draft == submitted { draft = "" }
                photoDraft = nil
                fileDraft = nil
                reply = nil
                feedback = response.receipt == .accepted ? nil : "Передано на отправку."
                await history.refresh(chat, client: client)
            } catch let error as PingVelaError where ["TOO_LARGE", "INVALID_INPUT"].contains(error.code) {
                feedback = "Проверьте размер вложения, имя файла и длину сообщения."
            } catch {
                feedback = "Отправка не подтверждена. Проверьте историю перед повтором."
            }
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case let .success(url) = result else { return }
        loadingPhoto = true
        Task {
            defer { loadingPhoto = false }
            do {
                let bytes = try await Task.detached {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    return try file.read(upToCount: 24 * 1024 * 1024 + 1)
                }.value
                guard let bytes, !bytes.isEmpty, bytes.count <= 24 * 1024 * 1024 else {
                    feedback = "Нужен непустой файл размером до 24 МБ."
                    return
                }
                fileDraft = (url.lastPathComponent, bytes)
            } catch { feedback = "Не удалось прочитать файл." }
        }
    }

    private func preparePhoto(_ item: PhotosPickerItem) async {
        loadingPhoto = true
        feedback = nil
        defer {
            if selection == item {
                loadingPhoto = false
                selection = nil
            }
        }
        do {
            guard let original = try await item.loadTransferable(type: Data.self),
                  original.count <= 64 * 1024 * 1024 else {
                feedback = "Не удалось открыть выбранное фото."
                return
            }
            let jpeg = await Task.detached { Self.jpeg(original) }.value
            try Task.checkCancellation()
            guard let jpeg else {
                feedback = "Не удалось подготовить фото."
                return
            }
            photoDraft = jpeg
        } catch {
            if !Task.isCancelled { feedback = "Не удалось открыть выбранное фото." }
        }
    }

    private nonisolated static func jpeg(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
    }
}
