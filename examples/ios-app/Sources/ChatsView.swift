import AVFoundation
import ImageIO
import PhotosUI
import PingVela
import PingVelaDirect
import SwiftUI

@MainActor
private func watchHistory(_ client: PingVela, refresh: () async -> Void) async {
    var cursor: String?
    while !Task.isCancelled {
        if UIApplication.shared.applicationState == .active,
           let event = try? await client.changes(since: cursor, waitMs: 0) {
            cursor = event.cursor
            if event.changed && !Task.isCancelled { await refresh() }
        }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
    }
}

struct ChatsView: View {
    let service: Service
    let client: PingVela
    @State private var chats: [Chat] = []
    @State private var query = ""
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            Section {
                if loading {
                    ProgressView("Загружаем чаты…")
                } else if chats.isEmpty {
                    Notice(title: query.isEmpty ? "Пока нет чатов" : "Чаты не найдены",
                           icon: "bubble.left.and.bubble.right",
                           detail: query.isEmpty ? "Список появится после синхронизации." : "Попробуйте другой запрос.")
                }
                ForEach(chats, id: \.key) { chat in
                    NavigationLink {
                        ConversationView(chat: chat, client: client)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "bubble.left.fill")
                                .foregroundStyle(accent)
                                .frame(width: 40, height: 40)
                                .background(accent.opacity(0.10), in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(chat.title.isEmpty ? "Чат" : chat.title).font(.headline)
                                if let preview = chat.preview, !preview.isEmpty {
                                    Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if let unread = chat.unread, unread > 0 {
                                Text(unread.formatted())
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .background(accent, in: Capsule())
                                    .accessibilityLabel("Непрочитанных: \(unread)")
                            }
                        }
                        .padding(.vertical, 5)
                    }
                }
            } header: {
                HStack {
                    Text("Чаты")
                    Spacer()
                    ServiceBadge(service: service)
                }
                .textCase(nil)
            }
            if failed {
                Section {
                    Text("Не удалось загрузить чаты.").foregroundStyle(.secondary)
                    Button("Повторить") { Task { await load(query) } }
                }
            }
        }
        .searchable(text: $query, prompt: "Поиск чатов")
        .task(id: query) {
            if !query.isEmpty {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            if !Task.isCancelled { await load(query) }
        }
        .refreshable { await load(query) }
        .task { await watchHistory(client) { await load(query) } }
    }

    private func load(_ search: String) async {
        do {
            let result = try await client.chats(.init(query: search.isEmpty ? nil : search, take: 100))
            guard !Task.isCancelled, search == query else { return }
            chats = result
            failed = false
        } catch {
            guard !Task.isCancelled, search == query else { return }
            failed = true
        }
        loading = false
    }
}

struct ConversationView: View {
    let chat: Chat
    let client: PingVela
    @Environment(\.scenePhase) private var scenePhase
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var loading = true
    @State private var sending = false
    @State private var reading = false
    @State private var endOfHistory = false
    @State private var loadingEarlier = false
    @State private var feedback: String?
    @State private var photo: UIImage?
    @State private var showsPhoto = false
    @State private var player: AVAudioPlayer?
    @State private var mediaTask: Task<Void, Never>?
    @State private var selection: PhotosPickerItem?
    @State private var photoDraft: Data?
    @State private var loadingPhoto = false
    @StateObject private var voice = VoiceDraft()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if loading {
                        ProgressView("Загружаем сообщения…").frame(maxWidth: .infinity)
                    } else if messages.isEmpty {
                        Notice(title: "Пока нет сообщений", icon: "bubble.left", detail: "Потяните вниз, чтобы обновить историю.")
                    } else if !endOfHistory {
                        Button {
                            Task { await loadEarlier() }
                        } label: {
                            if loadingEarlier {
                                ProgressView()
                            } else {
                                Text("Показать более ранние сообщения")
                            }
                        }
                        .disabled(loadingEarlier)
                        .frame(maxWidth: .infinity)
                    }
                    ForEach(messages, id: \.id) { message in
                        messageCard(message)
                    }
                    Color.clear.frame(height: 1).id("conversation-end")
                }
                .padding()
            }
            .task {
                await reload()
                proxy.scrollTo("conversation-end", anchor: .bottom)
            }
            .refreshable { await reload() }
            .task {
                await watchHistory(client) {
                    if !loadingEarlier && !sending && messages.count <= 50 { await reload() }
                }
            }
            .onChange(of: messages.last?.id) { _ in
                proxy.scrollTo("conversation-end", anchor: .bottom)
            }
        }
        .background(backdrop)
        .navigationTitle(chat.title.isEmpty ? "Чат" : chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { Task { await reload() } } label: {
                        Label("Обновить", systemImage: "arrow.clockwise")
                    }
                    Button(action: markRead) {
                        Label("Отметить прочитанным", systemImage: "checkmark.circle")
                    }
                        .disabled(reading || messages.isEmpty)
                    if player != nil {
                        Button(action: stopAudio) {
                            Label("Остановить аудио", systemImage: "stop.circle")
                        }
                    }
                } label: {
                    Label("Действия чата", systemImage: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if let feedback {
                    Text(feedback).font(.footnote).foregroundStyle(.secondary)
                }
                if let error = voice.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
                attachmentComposer
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Сообщение", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                    }
                    .accessibilityLabel("Отправить сообщение")
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
            .background(.regularMaterial)
        }
        .sheet(isPresented: $showsPhoto, onDismiss: { photo = nil }) {
            NavigationStack {
                Group {
                    if let photo, scenePhase == .active {
                        Image(uiImage: photo).resizable().scaledToFit().padding()
                    } else {
                        backdrop.ignoresSafeArea()
                    }
                }
                .navigationTitle("Фото")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") { showsPhoto = false }
                    }
                }
            }
        }
        .task(id: selection) {
            guard let selection else { return }
            await preparePhoto(selection)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if let rawValue = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: rawValue) == .began {
                voice.interrupt()
                stopAudio()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange)) { _ in
            if voice.recording { voice.interrupt() }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                stopMedia()
                if !voice.requesting { voice.interrupt() }
            }
        }
        .onDisappear {
            stopMedia()
            voice.discard()
        }
    }

    @ViewBuilder
    private var attachmentComposer: some View {
        if let photoDraft, let image = UIImage(data: photoDraft) {
            HStack(spacing: 12) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Предпросмотр фото")
                Text("Фото").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Отмена") { self.photoDraft = nil }.disabled(sending)
                Button("Отправить") {
                    upload(name: "photo.jpg", kind: .photo, data: photoDraft)
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
            }
        } else if voice.recording {
            HStack {
                Label("Идёт запись", systemImage: "waveform").foregroundStyle(.red)
                Spacer()
                Button("Отмена") { voice.discard() }
                Button("Завершить") { voice.finish() }.buttonStyle(.borderedProminent)
            }
        } else if let pcm = voice.pcm {
            HStack {
                Button {
                    stopAudio()
                    voice.preview()
                } label: {
                    Image(systemName: "play.circle.fill").font(.title2)
                }
                .accessibilityLabel("Прослушать запись")
                Button {
                    voice.stopPreview()
                } label: {
                    Image(systemName: "stop.circle").font(.title2)
                }
                .accessibilityLabel("Остановить предпросмотр")
                Text("\(voice.duration) с").font(.subheadline)
                Spacer()
                Button("Отмена") { voice.discard() }.disabled(sending)
                Button("Отправить") {
                    voice.stopPreview()
                    upload(name: "voice.ogg", kind: .voice, data: pcm, duration: voice.duration)
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
            }
        } else {
            HStack(spacing: 18) {
                PhotosPicker(selection: $selection, matching: .images) {
                    Label("Выбрать фото", systemImage: "photo")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                }
                Button {
                    stopMedia()
                    Task { await voice.start() }
                } label: {
                    Label("Записать голосовое", systemImage: "mic")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                }
                if loadingPhoto || voice.requesting {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            }
            .disabled(sending || loadingPhoto || voice.requesting)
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

    private func upload(name: String, kind: UploadKind, data: Data, duration: Int? = nil) {
        guard !sending else { return }
        sending = true
        feedback = "Готовим отправку…"
        Task {
            defer { sending = false }
            let payload: Data
            do {
                if kind == .voice {
                    payload = try await Task.detached { try VoiceCodec.encode(data) }.value
                } else {
                    payload = data
                }
            } catch {
                feedback = "Не удалось подготовить голосовое сообщение."
                return
            }
            do {
                _ = try await client.upload(key: chat.key, name: name, data: payload, kind: kind, duration: duration)
                if kind == .photo {
                    photoDraft = nil
                } else {
                    voice.discard()
                }
                feedback = "Вложение передано сервису."
                await reload()
            } catch {
                feedback = "Отправку вложения не удалось подтвердить."
            }
        }
    }

    private func messageCard(_ message: Message) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(message.author.isEmpty ? "Сообщение" : message.author)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer(minLength: 4)
                Text(Date(timeIntervalSince1970: Double(message.time) / 1000), format: .dateTime.day().month().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !message.body.isEmpty {
                Text(message.body).textSelection(.enabled)
            }
            ForEach(message.files, id: \.index) { file in
                switch file.kind {
                case .photo:
                    Button { open(file, from: message) } label: {
                        Label("Открыть фото", systemImage: "photo")
                    }
                case .audio, .voice:
                    Button { open(file, from: message) } label: {
                        Label(file.kind == .voice ? "Воспроизвести голосовое" : "Воспроизвести аудио",
                              systemImage: "play.circle")
                    }
                default:
                    Label(file.name.isEmpty ? "Вложение" : file.name, systemImage: "paperclip")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(canvas, in: RoundedRectangle(cornerRadius: 16))
    }

    private func reload() async {
        defer { loading = false }
        do {
            let result = try await client.messages(key: chat.key, take: 50)
            guard !Task.isCancelled else { return }
            messages = ordered(result)
            endOfHistory = result.count < 50
        } catch {
            if !Task.isCancelled { feedback = "Не удалось обновить сообщения." }
        }
    }

    private func loadEarlier() async {
        guard let before = messages.first?.cursor, !loadingEarlier else { return }
        loadingEarlier = true
        defer { loadingEarlier = false }
        do {
            let earlier = try await client.messages(key: chat.key, before: before, take: 50)
            let known = Set(messages.map(\.id))
            messages = ordered(earlier.filter { !known.contains($0.id) } + messages)
            endOfHistory = earlier.count < 50
        } catch {
            feedback = "Не удалось загрузить более ранние сообщения."
        }
    }

    private func ordered(_ entries: [Message]) -> [Message] {
        entries.sorted {
            ($0.cursor.t, $0.cursor.row) < ($1.cursor.t, $1.cursor.row)
        }
    }

    private func send() {
        let submitted = draft
        guard !sending, !submitted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sending = true
        feedback = nil
        Task {
            defer { sending = false }
            do {
                _ = try await client.send(key: chat.key, text: submitted)
                if draft == submitted { draft = "" }
                feedback = "Сообщение передано сервису."
                await reload()
            } catch {
                feedback = "Отправку не удалось подтвердить."
            }
        }
    }

    private func markRead() {
        guard let last = messages.last?.id, !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            do {
                let result = try await client.markRead(key: chat.key, lastId: last, remote: true)
                feedback = result.ok ? "Чат отмечен прочитанным." : "Не удалось отметить чат прочитанным."
            } catch {
                feedback = "Не удалось отметить чат прочитанным."
            }
        }
    }

    private func open(_ file: Attachment, from message: Message) {
        guard !voice.recording, !voice.requesting else { return }
        voice.stopPreview()
        stopMedia()
        mediaTask = Task {
            feedback = "Загружаем вложение…"
            do {
                let payload = try await client.download(key: chat.key, id: message.id, index: file.index)
                try Task.checkCancellation()
                guard payload.base64.utf8.count <= 34_000_000, let data = payload.data else {
                    feedback = "Не удалось открыть вложение."
                    return
                }
                if file.kind == .photo, let image = UIImage(data: data) {
                    photo = image
                    showsPhoto = true
                    feedback = nil
                } else if file.kind == .audio || file.kind == .voice {
                    let playable: Data
                    if data.starts(with: "OggS".utf8) {
                        playable = try await Task.detached { try VoiceCodec.decode(data) }.value
                        try Task.checkCancellation()
                    } else {
                        playable = data
                    }
                    let audio = try AVAudioPlayer(data: playable)
                    if audio.play() {
                        player = audio
                        feedback = nil
                    } else {
                        feedback = "Не удалось воспроизвести аудио."
                    }
                } else {
                    feedback = "Не удалось открыть фото."
                }
            } catch {
                if !Task.isCancelled { feedback = "Не удалось открыть вложение." }
            }
        }
    }

    private func stopAudio() {
        player?.stop()
        player = nil
    }

    private func stopMedia() {
        mediaTask?.cancel()
        stopAudio()
    }
}
