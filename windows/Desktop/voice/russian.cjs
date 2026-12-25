'use strict'

// Runs under the verified Node runtime shipped with the Windows client.
// Only PCM arrives on stdin. The native addon and model are fixed at build time.
function recognizeRussian() {
  const fs = require('node:fs')
  const api = require('./sherpa-onnx.node')
  const data = fs.readFileSync(0)
  const pcm = new Int16Array(data.buffer, data.byteOffset, data.length / 2)
  const rate = 16000
  const decoder = api.createOfflineRecognizer({
    featConfig: { sampleRate: rate, featureDim: 64 },
    modelConfig: {
      nemoCtc: { model: 'model.int8.onnx' },
      tokens: 'tokens.txt',
      numThreads: 4,
      provider: 'cpu',
    },
  })
  // Bound memory for long recordings. Prefer a quiet 40 ms interval near each cut.
  for (let start = 0; start < pcm.length;) {
    let end = pcm.length
    if (end - start > 25 * rate) {
      let best = Infinity
      for (let i = start + 20 * rate; i < start + 25 * rate; i += 640) {
        let energy = 0
        for (let j = i; j < i + 640; j++) energy += pcm[j] ** 2
        if (energy < best) {
          best = energy
          end = i + 320
        }
      }
    }
    const stream = api.createOfflineStream(decoder)
    const samples = Float32Array.from(pcm.subarray(start, end), (x) => x / 32768)
    api.acceptWaveformOffline(stream, { samples, sampleRate: rate })
    api.decodeOfflineStream(decoder, stream)
    const result = JSON.parse(api.getOfflineStreamResultAsJson(stream))
    if (result.text) console.log(result.text)
    start = end
  }
}

module.exports = recognizeRussian
