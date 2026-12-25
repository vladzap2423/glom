'use strict'

const { spawn } = require('node:child_process')
const { createHash } = require('node:crypto')
const { createReadStream, promises: fs } = require('node:fs')
const path = require('node:path')
const checksums = require('./checksums.json')

const engine = 'pv-voice.exe'
const model = 'ggml-base-q5_1.bin'
const vad = 'ggml-silero-v6.2.0.bin'
const bytesPerSecond = 32000
const maxBytes = bytesPerSecond * 1800
const cancelled = () => Object.assign(new Error('Расшифровка отменена.'), { name: 'AbortError' })

// Accept RIFF with optional metadata, but send only PCM to the decoder.
function pcm16(wav) {
  const invalid = new Error('Для расшифровки нужен WAV 16 кГц, моно, PCM 16 бит.')
  if (!Buffer.isBuffer(wav) || wav.length < 44 || wav.length > maxBytes + 65536 ||
      wav.toString('latin1', 0, 4) !== 'RIFF' || wav.readUInt32LE(4) !== wav.length - 8 ||
      wav.toString('latin1', 8, 12) !== 'WAVE') throw invalid

  let validFormat = false
  for (let pos = 12; pos + 8 <= wav.length;) {
    const tag = wav.toString('latin1', pos, pos + 4)
    const size = wav.readUInt32LE(pos + 4)
    const start = pos + 8
    if (size > wav.length - start) throw invalid
    if (tag === 'fmt ') {
      validFormat = size >= 16 && wav.readUInt16LE(start) === 1 &&
        wav.readUInt16LE(start + 2) === 1 && wav.readUInt32LE(start + 4) === 16000 &&
        wav.readUInt32LE(start + 8) === bytesPerSecond &&
        wav.readUInt16LE(start + 12) === 2 && wav.readUInt16LE(start + 14) === 16
      if (!validFormat) throw invalid
    }
    if (tag === 'data') {
      if (!validFormat || !size || size % 2 || size > maxBytes) throw invalid
      return wav.subarray(start, start + size)
    }
    pos = start + size + size % 2
  }
  throw invalid
}

async function verify(resources, name, signal, expected = checksums[name]) {
  const file = path.join(resources, name)
  try {
    if (!(await fs.lstat(file)).isFile()) throw new Error()
    const hash = createHash('sha256')
    for await (const chunk of createReadStream(file, { signal })) hash.update(chunk)
    if (hash.digest('hex') === expected) return
  } catch {
    if (signal?.aborted) throw cancelled()
  }
  throw new Error('Файлы распознавания речи отсутствуют или повреждены. Переустановите PingVela.')
}

async function transcribe(wavBuffer, { resources, language = 'auto', signal } = {}) {
  if (signal?.aborted) throw cancelled()
  if (!['ru', 'en', 'auto'].includes(language)) throw new Error('Выберите русский, английский или автоопределение.')
  if (typeof resources !== 'string' || !path.isAbsolute(resources)) throw new Error('Не найдена папка распознавания речи.')
  const pcm = pcm16(wavBuffer)
  let cwd = resources
  let binary = path.join(resources, engine)
  let args = [language, String(pcm.length / 2)]
  const russian = path.resolve(resources, '../voice-ru')
  if (language === 'ru' && process.platform === 'win32' && require('node:fs').existsSync(russian)) {
    const hashes = require('./ru-checksums.json')
    const runtime = path.resolve(resources, '../telegram')
    await Promise.all([
      verify(runtime, 'node.exe', signal, 'f691be7921d1e32d13307f3ed4ef16958d2ea36b69586c5a51043cbd220ca825'),
      ...Object.entries(hashes).filter(([n]) => !n.startsWith('LICENSE.'))
        .map(([n, hash]) => verify(russian, n, signal, hash)),
    ])
    cwd = russian
    binary = path.join(runtime, 'node.exe')
    args = ['-e', '(' + require('./russian.cjs').toString() + ')()']
  } else {
    await Promise.all([engine, model, vad].map(name => verify(resources, name, signal)))
  }
  if (signal?.aborted) throw cancelled()

  const failure = new Error('Не удалось расшифровать голосовое сообщение на этом компьютере.')
  const env = process.platform === 'win32' ? { SystemRoot: process.env.SystemRoot } : {}
  let child
  try {
    child = spawn(binary, args, {
      env, cwd, windowsHide: true, stdio: ['pipe', 'pipe', 'ignore'],
    })
  } catch {
    throw failure
  }
  return new Promise((resolve, reject) => {
    let error
    let output = ''
    const stop = reason => {
      error ??= reason
      child.kill()
    }
    const abort = () => stop(cancelled())
    const timeout = setTimeout(() => stop(new Error('Время расшифровки истекло.')),
      120000 + Math.ceil(pcm.length / bytesPerSecond) * 2000)
    signal?.addEventListener('abort', abort, { once: true })
    child.stdout.setEncoding('utf8')
    child.stdout.on('data', chunk => {
      if (error) return
      output += chunk
      if (output.length > 256 * 1024) stop(failure)
    })
    child.on('error', () => { error ??= failure })
    child.stdin.on('error', () => stop(failure))
    child.stdout.on('error', () => stop(failure))
    child.once('close', code => {
      clearTimeout(timeout)
      signal?.removeEventListener('abort', abort)
      if (error || code !== 0) return reject(error || failure)
      const text = output.replace(/\s+/gu, ' ').trim()
      if (!text) return reject(new Error('NO_SPEECH'))
      resolve(text)
    })
    if (signal?.aborted) return abort()
    child.stdin.end(pcm)
  })
}

module.exports = transcribe
module.exports.transcribe = transcribe
