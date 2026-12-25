'use strict'

const assert = require('node:assert/strict')
const { test } = require('node:test')
const fs = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')
const { Service } = require('../app/service.cjs')

const idle = () => new Promise((resolve) => setImmediate(resolve))

async function fixture(t) {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-incoming-'))
  const slot = 'synthetic-slot'
  const p = { slot, source: 'MAX', name: 'Test', ready: true, chats: {} }
  const key = JSON.stringify([p.source, slot, '1'])
  const now = Date.now()
  const row = { key, unread: 0, lastTime: now - 90000, lastId: 'old' }
  const alerts = [], voices = [], reads = [], cache = new Map()
  let cursor = 0
  const state = { rows: [row], messages: [], avatar: null }
  const svc = new Service({
    vault: {
      root,
      data: { profiles: [p], settings: { automatic: true, language: 'ru' } },
      save() {},
      clear() { cache.clear() },
      cache(_profile, id, data) {
        if (data !== undefined) cache.set(id, data)
        return cache.get(id)
      },
    },
    resources: root,
    emit(name, data) { if (name === 'voice') voices.push(data) },
    notify(_profile, _room, msg) { alerts.push(msg.id) },
    open: () => ({
      close() {},
      call(op, input) {
        switch (op) {
          case 'changes': return { changed: input.since !== String(cursor), cursor: String(cursor) }
          case 'chats': return state.rows
          case 'messages':
            reads.push(input)
            return state.messages
          case 'avatar': return state.avatar
          case 'status': return [{ connected: true }]
          case 'accountPhone': return {}
          default: throw Error('Unexpected fixture access ' + op)
        }
      },
    }),
  })
  t.after(async () => {
    await svc.close()
    await fs.rm(root, { force: true, recursive: true })
  })
  async function poll(change) {
    if (change) {
      state.rows = [{ ...row, unread: 1, lastTime: now, lastId: 'new', ...change }]
      cursor++
    }
    await svc.tick(svc.get(slot))
    await idle()
  }
  const voice = { id: 'new', time: now, files: [{ kind: 'voice', index: 1 }], author: 'Fixture' }
  await poll()
  return { svc, state, voices, reads, alerts, voice, key, slot, poll, cache, now }
}

test('A delayed local message is retried on stable polls, then notified and transcribed exactly once', async (t) => {
  const { svc,state, voices, reads, alerts, voice, key, slot, poll } = await fixture(t)
  await poll({})
  state.messages = [{ ...voice, id: 'old' }]
  await poll()
  assert.deepEqual(alerts, [])
  assert.deepEqual(voices, [])
  const revision=svc.get(slot).revision
  state.messages = [voice]
  await poll()
  assert.ok(svc.get(slot).revision>revision)
  await poll()
  await poll({ unread: 2 })
  assert.deepEqual(alerts, ['new'])
  assert.deepEqual(voices, [{ slot, key, id: 'new', index: 1 }])
  assert.equal(reads.length, 3)
  assert.ok(reads.every((input) => input.localOnly))
})

test('A newer outgoing row and zero unread do not hide an incoming voice in the same poll', async (t) => {
  const { state, voices, alerts, voice, reads, poll, now } = await fixture(t)
  state.messages = [
    { ...voice, id: 'answer', outgoing: true, time: now + 1 },
    voice,
    { ...voice, id: 'backfill', time: now - 60000 },
  ]
  await poll({ unread: 0, lastId: 'answer', lastTime: now + 1 })
  assert.deepEqual(alerts, [])
  assert.deepEqual(voices.map((item) => item.id), ['new'])
  assert.ok(reads[0].take > 1)
})

test('Late initial imports stay silent, missing rows stop retrying and stale responses cannot notify', async (t) => {
  const { state, alerts, voices, reads, voice, poll, now } = await fixture(t)
  await poll({ lastTime: now - 30000 })
  assert.equal(reads.length, 0)
  await poll({ lastId: 'missing' })
  for (let i = 0; i < 10; i++) await poll()
  assert.equal(reads.length, 4)
  const blocked = Promise.withResolvers()
  state.messages = blocked.promise
  await poll({})
  state.messages = [{ ...voice, id: 'newer' }]
  await poll({ lastId: 'newer' })
  blocked.resolve([voice])
  await idle()
  assert.deepEqual(alerts, ['newer'])
  assert.deepEqual(voices.map((item) => item.id), ['newer'])
})

test('Read state and a preview clear take effect while a local message lookup is blocked', async (t) => {
  const { svc, state, voices, alerts, voice, poll } = await fixture(t)
  const blocked = Promise.withResolvers()
  state.messages = blocked.promise
  await poll({})
  await poll({ unread: 0 })
  svc.clearPreviews()
  blocked.resolve([voice])
  await idle()
  assert.deepEqual(alerts, [])
  assert.deepEqual(voices, [])
})

test('Clearing previews prevents a late avatar or queued voice from recreating the cache', async (t) => {
  const { svc, state, slot, key, cache } = await fixture(t)
  const avatar = Promise.withResolvers()
  state.avatar = avatar.promise
  const previous = svc.avatar(slot, key)
  await idle()
  const speech = svc.transcript({ slot, key, id: 'fixture', index: 0, wav: new Uint8Array(44) })
  svc.clearPreviews()
  state.avatar = { base64: 'Zml4dHVyZQ==' }
  assert.equal(await svc.avatar(slot, key), state.avatar.base64)
  avatar.resolve({ base64: 'b2xk' })
  assert.equal(await previous, undefined)
  await assert.rejects(speech, /CLOSED/)
  assert.deepEqual(Array.from(cache.values()).map((value) => value.image), [state.avatar.base64])
})
