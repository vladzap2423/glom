'use strict'

const assert = require('node:assert/strict')
const { test } = require('node:test')
const { createHash } = require('node:crypto')
const { promises: fs } = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const transcribe = require('../voice/index.cjs')
const checksums = require('../voice/checksums.json')
const resources = path.resolve(__dirname, '../../../releases/WinVoice')
const missingVoice = !require('node:fs').existsSync(resources) && 'Build WinVoice with bash voice/build.sh'

function wav() {
  const buffer = Buffer.alloc(32044)
  buffer.write('RIFF')
  buffer.writeUInt32LE(buffer.length - 8, 4)
  buffer.write('WAVEfmt ', 8)
  buffer.writeUInt32LE(16, 16)
  buffer.writeUInt16LE(1, 20)
  buffer.writeUInt16LE(1, 22)
  buffer.writeUInt32LE(16000, 24)
  buffer.writeUInt32LE(32000, 28)
  buffer.writeUInt16LE(2, 32)
  buffer.writeUInt16LE(16, 34)
  buffer.write('data', 36)
  buffer.writeUInt32LE(buffer.length - 44, 40)
  return buffer
}

test('Reject malformed audio, invalid options and pre-cancelled work before launch', async () => {
  for (const pos of [0, 4, 8, 12, 16, 20, 22, 24, 28, 32, 34, 36, 40]) {
    const invalid = wav()
    invalid[pos] ^= 1
    await assert.rejects(transcribe(invalid, { resources }), /WAV/)
  }
  await assert.rejects(transcribe(wav(), { resources: './voice' }), /папка/)
  await assert.rejects(transcribe(wav(), { resources, language: '--version' }), /русский/)
  await assert.rejects(transcribe(wav(), { resources, signal: AbortSignal.abort() }), {
    name: 'AbortError',
  })
})

test('Check bundled Windows engine, language models and license digests', { skip: missingVoice }, async () => {
  for (const [file, hash] of Object.entries(checksums)) {
    const bytes = await fs.readFile(path.join(resources, file))
    assert.equal(createHash('sha256').update(bytes).digest('hex'), hash, file)
    if (file.endsWith('.exe')) {
      assert.equal(bytes.toString('ascii', 0, 2), 'MZ')
      assert.equal(bytes.readUInt16LE(bytes.readUInt32LE(60) + 4), 0x8664)
    }
  }
})

test('Fail closed when the local decoder has been replaced', async (t) => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'pv тест '))
  t.after(() => fs.rm(dir, { recursive: true, force: true }))
  for (const file of Object.keys(checksums)) await fs.writeFile(path.join(dir, file), 'corrupt')
  await assert.rejects(transcribe(wav(), { resources: dir }), /повреждены/)
})

// For cross builds, point PV_VOICE_NATIVE at the local build of main.cpp.
// The test changes checksums only in a private copy of the wrapper.
test(
  'Real CPU model rejects silence and noise without temporary files',
  {
    skip: missingVoice || (process.platform !== 'win32' && !process.env.PV_VOICE_NATIVE),
  },
  async (t) => {
    const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'pv полный тест '))
    t.after(() => fs.rm(dir, { recursive: true, force: true }))
    const hashes = { ...checksums }
    for (const file of Object.keys(hashes)) {
      if (file.endsWith('.bin')) await fs.copyFile(path.join(resources, file), path.join(dir, file))
    }
    const bin = 'pv-voice.exe'
    const source = process.platform === 'win32' ? path.join(resources, bin) : process.env.PV_VOICE_NATIVE
    await fs.copyFile(source, path.join(dir, bin))
    hashes[bin] = createHash('sha256')
      .update(await fs.readFile(source))
      .digest('hex')
    await fs.copyFile(require.resolve('../voice/index.cjs'), path.join(dir, 'index.cjs'))
    await fs.writeFile(path.join(dir, 'checksums.json'), JSON.stringify(hashes))
    const run = require(path.join(dir, 'index.cjs'))
    const before = await fs.readdir(dir)
    const noise = wav()
    for (let i = 44; i < noise.length; ++i) noise[i] = (i * 13 + (i % 71)) % 256
    await assert.rejects(run(wav(), { resources: dir, language: 'ru' }), /NO_SPEECH/)
    await assert.rejects(run(noise, { resources: dir, language: 'auto' }), /NO_SPEECH/)
    if (process.env.PV_VOICE_TEST_JFK) {
      const sample = await fs.readFile(process.env.PV_VOICE_TEST_JFK)
      for (const language of ['en', 'auto']) {
        const text = await run(sample, { resources: dir, language })
        assert.match(text, /country/i)
      }
    }
    assert.deepEqual(await fs.readdir(dir), before)
  }
)

test('Installed Russian speech engine transcribes local PCM', {
  skip: !process.env.PV_RU_TEST_WAV || !process.env.PV_INSTALLED_RESOURCES,
}, async () => {
  const root = process.env.PV_INSTALLED_RESOURCES
  await fs.access(path.join(root, 'voice-ru', 'model.int8.onnx'))
  const sample = await fs.readFile(process.env.PV_RU_TEST_WAV)
  const result = await transcribe(sample, { resources: path.join(root, 'voice'), language: 'ru' })
  assert.match(result, /[а-яё]{3}/iu)
  await assert.rejects(transcribe(wav(), {
    resources: path.join(root, 'voice'), language: 'ru',
  }), /NO_SPEECH/)
})
