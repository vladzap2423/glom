'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')
const voice = require('../voice/index.cjs')
const calls = []
const original = voice.transcribe
voice.transcribe = (_, { signal }) => {
  const wait = Promise.withResolvers()
  calls.push({ signal, ...wait })
  return wait.promise
}
const { Service } = require('../app/service.cjs')
voice.transcribe = original

async function fixture(t) {
  calls.length = 0
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-voice-'))
  const profiles = ['first', 'second'].map((slot) => ({ slot, source: 'MAX' }))
  const cache = new Map()
  const vault = {
    root,
    data: { profiles, settings: { language: 'ru' } },
    clear: () => cache.clear(),
    cache(p, ref, text) {
      const key = p.slot + ref
      if (text) cache.set(key, text)
      return cache.get(key)
    },
  }
  const svc = new Service({ vault, resources: root })
  t.after(async () => {
    await svc.close()
    await fs.rm(root, { recursive: true, force: true })
  })
  const refs = profiles.map(({ slot }) => ({
    slot,
    key: JSON.stringify(['MAX', slot, 'chat']),
    id: 'voice',
    index: 0,
    language: 'ru',
    wav: new Uint8Array(44),
  }))
  return { svc, refs, cache }
}
const idle = () => new Promise((resolve) => setImmediate(resolve))

test('Cancel only the selected account and allow immediate retry while its decoder exits', async (t) => {
  const {
    svc,
    refs: [first, second],
    cache,
  } = await fixture(t)
  const old = svc.transcript(first)
  const other = svc.transcript(second)
  await idle()
  assert.throws(() => svc.cancelTranscript({ ...first, slot: second.slot }))
  assert.equal(calls[0].signal.aborted, false)
  svc.cancelTranscript(first)
  assert.equal(calls[0].signal.aborted, true)
  const retry = svc.transcript(first)
  calls[0].resolve('stale')
  await assert.rejects(old, /CLOSED/)
  await idle()
  assert.equal(cache.size, 0)
  assert.equal(calls[1].signal.aborted, false)
  calls[1].resolve('other')
  assert.equal(await other, 'other')
  await idle()
  const duplicate = svc.transcript(first)
  calls[2].resolve('retry')
  assert.deepEqual(await Promise.all([retry, duplicate]), ['retry', 'retry'])
  assert.equal(await svc.transcript(first), 'retry')
  assert.equal(calls.length, 3)
  assert.equal(svc.voiceJobs.size, 0)
})

test('Clear aborts running and queued voices and rejects audio decoded before clear', async (t) => {
  const {
    svc,
    refs: [first, second],
    cache,
  } = await fixture(t)
  const generation = svc.previewGeneration
  const running = svc.transcript(first)
  const queued = svc.transcript(second)
  await idle()
  svc.clearPreviews()
  assert.equal(svc.voiceJobs.size, 0)
  assert.equal(calls[0].signal.aborted, true)
  calls[0].resolve('stale')
  await Promise.all([assert.rejects(running, /CLOSED/), assert.rejects(queued, /CLOSED/)])
  await assert.rejects(svc.transcript({ ...first, generation }), /CLOSED/)
  assert.equal(calls.length, 1)
  assert.equal(cache.size, 0)
})
