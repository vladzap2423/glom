import AVFoundation
import Combine
import Foundation
import Speech

private final class VoiceCapture: @unchecked Sendable {
  static let sampleRate = 48_000
  static let limit = sampleRate * 2 * 90

  private let lock = NSLock()
  private let converter: AVAudioConverter
  private let outputFormat: AVAudioFormat
  private var pcm = Data()

  init?(inputFormat: AVAudioFormat) {
    guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
      let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(Self.sampleRate),
        channels: 1, interleaved: true),
      let converter = AVAudioConverter(from: inputFormat, to: format)
    else { return nil }
    outputFormat = format
    self.converter = converter
  }

  var byteCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return pcm.count
  }

  func append(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    guard pcm.count < Self.limit else { return }
    let scaledFrames =
      Double(buffer.frameLength) * outputFormat.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount(ceil(scaledFrames)) + 64
    guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
      return
    }
    var provided = false
    let status = converter.convert(to: output, error: nil) { _, flag in
      if provided {
        flag.pointee = .noDataNow
        return nil
      }
      provided = true
      flag.pointee = .haveData
      return buffer
    }
    guard status != .error, let samples = output.int16ChannelData?[0] else { return }
    let count = min(Int(output.frameLength) * 2, Self.limit - pcm.count)
    pcm.append(UnsafeRawPointer(samples).assumingMemoryBound(to: UInt8.self), count: count)
  }

  func recordedPCM() -> Data {
    lock.lock()
    defer { lock.unlock() }
    return pcm
  }
}

@MainActor
final class VoiceController: ObservableObject {
  @Published var playing: String?
  @Published var progress: Double = 0
  @Published var recording = false
  @Published var seconds = 0
  @Published var transcripts: [String: String] = [:]
  @Published var transcribing: Set<String> = []
  @Published var problem: String?

  private var player: AVAudioPlayer?
  private var playbackTimer: Timer?
  private var engine: AVAudioEngine?
  private var capture: VoiceCapture?
  private var recordingTimer: Timer?
  private var pendingRecording: UUID?

  private struct Transcription {
    let recognizer: SFSpeechRecognizer
    let task: SFSpeechRecognitionTask
    let request: SFSpeechAudioBufferRecognitionRequest
  }

  private var speechTasks: [String: Transcription] = [:]
  private var speechTokens: [String: UUID] = [:]

  func play(_ id: String, wav: Data) {
    problem = nil
    let togglingOff = playing == id
    stopPlayback()
    guard !togglingOff else { return }
    do {
      let audio = try AVAudioPlayer(data: wav)
      guard audio.duration > 0, audio.play() else {
        problem = "Не удалось воспроизвести голосовое сообщение."
        return
      }
      player = audio
      playing = id
      playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.updatePlayback() }
      }
    } catch {
      problem = "Не удалось открыть голосовое сообщение."
    }
  }

  private func updatePlayback() {
    guard let player, player.isPlaying else {
      stopPlayback()
      return
    }
    progress = min(1, player.currentTime / player.duration)
  }

  private func stopPlayback() {
    playbackTimer?.invalidate()
    playbackTimer = nil
    player?.stop()
    player = nil
    playing = nil
    progress = 0
  }

  func startRecording() async {
    guard !recording, pendingRecording == nil else { return }
    let token = UUID()
    pendingRecording = token
    problem = nil
    let allowed = await AVCaptureDevice.requestAccess(for: .audio)
    guard pendingRecording == token else { return }
    pendingRecording = nil
    guard !Task.isCancelled else { return }
    guard allowed else {
      problem = "Разрешите доступ к микрофону в настройках macOS."
      return
    }

    stopPlayback()
    let audio = AVAudioEngine()
    let input = audio.inputNode
    let format = input.outputFormat(forBus: 0)
    guard let newCapture = VoiceCapture(inputFormat: format) else {
      problem = "Микрофон недоступен."
      return
    }
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      newCapture.append(buffer)
    }
    do {
      try audio.start()
    } catch {
      input.removeTap(onBus: 0)
      problem = "Не удалось начать запись."
      return
    }

    capture = newCapture
    engine = audio
    seconds = 0
    recording = true
    recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.updateRecording() }
    }
  }

  private func updateRecording() {
    guard let capture else { return }
    let count = capture.byteCount
    seconds = count / (VoiceCapture.sampleRate * 2)
    if count >= VoiceCapture.limit {
      stopRecordingHardware()
    }
  }

  private func stopRecordingHardware() {
    recordingTimer?.invalidate()
    recordingTimer = nil
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    engine = nil
  }

  func stopRecording() -> Data? {
    pendingRecording = nil
    stopRecordingHardware()
    let pcm = capture?.recordedPCM()
    capture = nil
    recording = false
    seconds = 0
    guard let pcm, !pcm.isEmpty else { return nil }
    return pcm
  }

  // VoiceCodec.decode returns canonical 48 kHz mono PCM with a 44-byte WAV header.
  static func speechBuffer(_ wav: Data) -> AVAudioPCMBuffer? {
    guard wav.count > 44, wav.count <= 44 + 180 * 96000, wav.count.isMultiple(of: 2),
      wav.prefix(4) == Data("RIFF".utf8), wav[8..<16] == Data("WAVEfmt ".utf8),
      wav[20..<28] == Data([1, 0, 1, 0, 128, 187, 0, 0]),
      wav[34..<40] == Data([16, 0, 100, 97, 116, 97]),
      let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 1, interleaved: false),
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount((wav.count - 44) / 2)),
      let pointer = buffer.int16ChannelData?[0]
    else { return nil }
    buffer.frameLength = buffer.frameCapacity
    wav.withUnsafeBytes { bytes in
      UnsafeMutableRawPointer(pointer).copyMemory(
        from: bytes.baseAddress!.advanced(by: 44), byteCount: wav.count - 44)
    }
    return buffer
  }

  func transcribe(_ id: String, wav: Data, language: String) {
    guard transcripts[id] == nil, !transcribing.contains(id) else { return }
    problem = nil
    guard wav.count > 44 else {
      problem = "В голосовом сообщении нет аудио."
      return
    }
    let locale = Locale(identifier: language)
    guard let recognizer = SFSpeechRecognizer(locale: locale),
      recognizer.supportsOnDeviceRecognition
    else {
      problem = "Локальное распознавание для этого языка недоступно."
      return
    }
    let token = UUID()
    speechTokens[id] = token
    transcribing.insert(id)
    SFSpeechRecognizer.requestAuthorization { [weak self] status in
      Task { @MainActor in
        self?.beginTranscription(id, token: token, wav: wav, recognizer: recognizer, status: status)
      }
    }
  }

  private func beginTranscription(
    _ id: String, token: UUID, wav: Data,
    recognizer: SFSpeechRecognizer, status: SFSpeechRecognizerAuthorizationStatus
  ) {
    guard speechTokens[id] == token else { return }
    guard status == .authorized else {
      failTranscription(id, "Разрешите распознавание речи в настройках macOS.")
      return
    }
    guard let buffer = Self.speechBuffer(wav) else {
      failTranscription(id, "Не удалось подготовить аудио для распознавания.")
      return
    }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false
    let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let recognized = result?.bestTranscription.formattedString
      let isFinal = result?.isFinal == true
      let failed = error != nil
      Task { @MainActor in
        guard let self, self.speechTokens[id] == token else { return }
        if isFinal, let recognized,
          !recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          self.transcripts[id] = recognized
          self.clearTranscription(id)
        } else if failed || isFinal {
          self.failTranscription(id, "Не удалось распознать речь на устройстве.")
        }
      }
    }
    speechTasks[id] = Transcription(recognizer: recognizer, task: task, request: request)
    request.append(buffer)
    request.endAudio()
  }

  private func clearTranscription(_ id: String) {
    speechTokens.removeValue(forKey: id)
    if let current = speechTasks.removeValue(forKey: id) {
      current.task.cancel()

    }
    transcribing.remove(id)
  }

  private func failTranscription(_ id: String, _ message: String) {
    clearTranscription(id)
    problem = message
  }

  func reset() {
    stopPlayback()
    _ = stopRecording()
    for id in Array(transcribing) {
      clearTranscription(id)
    }
    transcripts.removeAll()
    problem = nil
  }
}
