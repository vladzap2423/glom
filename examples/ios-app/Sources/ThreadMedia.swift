import AVFoundation
import PingVela
import PingVelaDirect
import Speech
import SwiftUI
import UniformTypeIdentifiers

struct ThreadFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    var data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ThreadPart: Hashable {
    let id: String
    let index: Int
}

@MainActor
final class ThreadMedia: ObservableObject {
    @Published var image: UIImage?
    @Published var document: ThreadFile?
    @Published var exporting = false
    @Published private(set) var filename = ""
    @Published private(set) var playing: ThreadPart?
    @Published private(set) var loading: ThreadPart?
    @Published private(set) var transcripts = [ThreadPart: String]()
    @Published private(set) var recognizing: ThreadPart?
    @Published var error: String?

    private var mediaTask: Task<Void, Never>?
    private var speechTask: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var pending = [ThreadPart]()

    nonisolated private static func load(_ part: ThreadPart, key: String, client: PingVela, audio: Bool) async throws -> Data {
        let payload = try await client.download(key: key, id: part.id, index: part.index)
        try Task.checkCancellation()
        guard payload.base64.utf8.count <= 34_000_000, let data = payload.data, !data.isEmpty else {
            throw PingVelaError("INVALID_MEDIA")
        }
        if audio && data.starts(with: "OggS".utf8) { return try VoiceCodec.decode(data) }
        return data
    }

    func open(_ file: Attachment, part: ThreadPart, key: String, client: PingVela) {
        if playing == part || loading == part { stopPlayback(); return }
        stopPlayback()
        error = nil
        loading = part
        mediaTask = Task {
            defer { if !Task.isCancelled { loading = nil } }
            do {
                let data = try await Self.load(part, key: key, client: client, audio: file.kind == .voice || file.kind == .audio)
                try Task.checkCancellation()
                switch file.kind {
                case .photo:
                    guard let photo = UIImage(data: data) else { throw PingVelaError("INVALID_PHOTO") }
                    image = photo
                case .audio, .voice:
                    let audio = try AVAudioPlayer(data: data)
                    guard audio.play() else { throw PingVelaError("PLAYBACK") }
                    player = audio
                    playing = part
                    while audio.isPlaying { try await Task.sleep(for: .milliseconds(300)) }
                    stopPlayback()
                default:
                    filename = (file.name as NSString).lastPathComponent
                    if ["", ".", ".."].contains(filename) { filename = "Вложение" }
                    document = ThreadFile(data)
                    exporting = true
                }
            } catch {
                if !Task.isCancelled { self.error = "Не удалось открыть вложение. Повторите загрузку." }
            }
        }
    }

    func transcribe(_ part: ThreadPart, key: String, client: PingVela, automatic: Bool = false) {
        guard transcripts[part] == nil else { return }
        if automatic {
            guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
            if let recognizing {
                if recognizing != part && !pending.contains(part) { pending.append(part) }
                return
            }
        }
        pending.removeAll { $0 == part }
        speechTask?.cancel()
        recognizing = part
        speechTask = Task {
            defer {
                if !Task.isCancelled {
                    recognizing = nil
                    if !pending.isEmpty {
                        transcribe(pending.removeFirst(), key: key, client: client, automatic: true)
                    }
                }
            }
            var status = SFSpeechRecognizer.authorizationStatus()
            if !automatic && status == .notDetermined {
                status = await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
                }
            }
            guard !Task.isCancelled else { return }
            guard status == .authorized else {
                error = "Разрешите распознавание речи в настройках iPhone."
                return
            }
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")),
                  recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                if !automatic { error = "Распознавание русской речи на этом устройстве недоступно." }
                return
            }
            do {
                let data = try await Self.load(part, key: key, client: client, audio: true)
                try Task.checkCancellation()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(data.starts(with: "RIFF".utf8) ? "wav" : "m4a")
                defer { try? FileManager.default.removeItem(at: url) }
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = false
                let results = AsyncThrowingStream<String, Error> { continuation in
                    let task = recognizer.recognitionTask(with: request) { result, error in
                        if let result, result.isFinal {
                            continuation.yield(result.bestTranscription.formattedString)
                            continuation.finish()
                        } else if let error { continuation.finish(throwing: error) }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
                for try await text in results {
                    try Task.checkCancellation()
                    guard !text.isEmpty else { throw PingVelaError("EMPTY_SPEECH") }
                    transcripts[part] = text
                }
            } catch {
                if !Task.isCancelled && !automatic { self.error = "Не удалось разобрать речь на устройстве." }
            }
        }
    }

    func cancelSpeech() {
        pending.removeAll()
        speechTask?.cancel()
        speechTask = nil
        recognizing = nil
    }

    func removePending(_ part: ThreadPart) {
        pending.removeAll { $0 == part }
    }

    func stopPlayback() {
        mediaTask?.cancel()
        mediaTask = nil
        loading = nil
        player?.stop()
        player = nil
        playing = nil
    }

    func stop() {
        stopPlayback()
        cancelSpeech()
    }
}
