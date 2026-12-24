import AVFoundation
import SwiftUI

private final class VoiceSamples: @unchecked Sendable {
    static let sampleRate = 48_000
    static let maximumBytes = sampleRate * 2 * 90
    private let lock = NSLock()
    private var data = Data()
    private let converter: AVAudioConverter
    private let format: AVAudioFormat

    init?(input: AVAudioFormat) {
        guard input.sampleRate > 0, input.channelCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Self.sampleRate),
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: format) else { return nil }
        self.converter = converter
        self.format = format
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard data.count < Self.maximumBytes else { return }
        let capacity = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else { return }

        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            if supplied {
                flag.pointee = .noDataNow
                return nil
            }
            supplied = true
            flag.pointee = .haveData
            return buffer
        }
        guard status != .error, let samples = output.int16ChannelData?.pointee else { return }
        let count = min(Int(output.frameLength) * 2, Self.maximumBytes - data.count)
        data.append(UnsafeRawPointer(samples).assumingMemoryBound(to: UInt8.self), count: count)
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

@MainActor
final class VoiceDraft: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var requesting = false
    @Published private(set) var pcm: Data?
    @Published private(set) var error: String?

    private var engine: AVAudioEngine?
    private var samples: VoiceSamples?
    private var deadline: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var permissionRequest: UUID?
    private var ownsAudioSession = false

    var duration: Int {
        guard let pcm else { return 0 }
        return (pcm.count + VoiceSamples.sampleRate * 2 - 1) / (VoiceSamples.sampleRate * 2)
    }

    func start() async {
        guard !recording, !requesting, pcm == nil else { return }
        error = nil
        requesting = true
        let request = UUID()
        permissionRequest = request
        let session = AVAudioSession.sharedInstance()
        let granted = await withCheckedContinuation { continuation in
            session.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard permissionRequest == request else { return }
        permissionRequest = nil
        requesting = false
        guard granted else {
            error = "Разрешите доступ к микрофону в настройках iPhone."
            return
        }

        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            ownsAudioSession = true
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard let samples = VoiceSamples(input: format) else {
                deactivate()
                error = "Микрофон недоступен."
                return
            }
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                samples.append(buffer)
            }
            self.engine = engine
            self.samples = samples
            try engine.start()
            recording = true
            deadline = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 90_000_000_000) } catch { return }
                self?.finish()
            }
        } catch {
            stopCapture()
            self.error = "Не удалось начать запись."
        }
    }

    func finish() {
        guard recording else { return }
        let captured = samples
        stopCapture()
        if let data = captured?.snapshot(), data.count >= VoiceSamples.sampleRate / 5 {
            pcm = data
        } else {
            error = "Запись слишком короткая."
        }
    }

    func interrupt() {
        if recording {
            finish()
        }
        stopPreview()
    }

    func preview() {
        guard let pcm else { return }
        stopPreview()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            ownsAudioSession = true
            let audio = try AVAudioPlayer(data: Self.wave(pcm))
            guard audio.play() else {
                deactivate()
                self.error = "Не удалось воспроизвести запись."
                return
            }
            player = audio
            error = nil
        } catch {
            deactivate()
            self.error = "Не удалось воспроизвести запись."
        }
    }

    func stopPreview() {
        player?.stop()
        player = nil
        if !recording { deactivate() }
    }

    func discard() {
        permissionRequest = nil
        requesting = false
        stopCapture()
        stopPreview()
        pcm = nil
        error = nil
    }

    private func stopCapture() {
        deadline?.cancel()
        deadline = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        samples = nil
        recording = false
        deactivate()
    }

    private func deactivate() {
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func wave(_ pcm: Data) -> Data {
        var wave = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var encoded = value.littleEndian
            withUnsafeBytes(of: &encoded) { wave.append(contentsOf: $0) }
        }
        append(UInt32(pcm.count + 36))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(VoiceSamples.sampleRate))
        append(UInt32(VoiceSamples.sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        wave.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count))
        wave.append(pcm)
        return wave
    }
}
