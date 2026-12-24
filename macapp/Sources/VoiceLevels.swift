import Foundation

/// Downsample canonical mono PCM once, outside SwiftUI's playback updates.
enum VoiceLevels {
  static func extract(_ wav: Data) -> [CGFloat] {
    guard wav.count > 45, wav.starts(with: Data("RIFF".utf8)),
      wav[34..<40] == Data([16, 0, 100, 97, 116, 97])
    else { return [] }
    let count = (wav.count - 44) / 2
    let bars = min(45, count)
    return wav.withUnsafeBytes { bytes in
      let samples = bytes.dropFirst(44).bindMemory(to: Int16.self)
      var peaks = [CGFloat]()
      for i in 0..<bars {
        let start = i * count / bars
        let end = (i + 1) * count / bars
        var energy = 0.0
        let stride = max(1, (end - start) / 500)
        var n = 0
        for offset in Swift.stride(from: start, to: end, by: stride) {
          let sample = Double(Int16(littleEndian: samples[offset]))
          energy += sample * sample
          n += 1
        }
        peaks.append(CGFloat(sqrt(energy / Double(max(n, 1)))))
      }
      let maxPeak = max(1, peaks.max() ?? 1)
      return peaks.map { max(0.06, min(1, $0 / maxPeak)) }
    }
  }
}
