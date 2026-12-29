'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')
const { randomUUID } = require('node:crypto')
const { Service } = require('../app/service.cjs')

function profile(source = 'MAX', ready = true) {
  return { source, ready, slot: randomUUID(), chats: {}, key: 'secret-fixture', apiHash: 'secret-config' }
}
function room(p, index, details = {}) {
  const key = JSON.stringify([p.source, p.slot, String(index)])
  return {
    source: p.source,
    key,
    title: 'Test ' + index,
    unread: 0,
    lastId: 'old',
    lastTime: Date.now() - 30000,
    ...details,
  }
}
async function fixture(t, profiles, invoke, open) {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-service-'))
  const events = [],
    alerts = [],
    calls = []
  const vault = {
    root,
    data: { profiles, settings: { automatic: true } },
    saves: 0,
    save() {
      this.saves++
    },
    clear() {},
    cache() {},
  }
  const client = (p) => ({
    async call(op, input) {
      calls.push({ slot: p.slot, op, input })
      return invoke(p, op, input)
    },
    async close() {},
  })
  const svc = new Service({
    vault,
    resources: root,
    open: open ? (p) => open(p, client) : client,
    emit: (...args) => events.push(args),
    notify: (...args) => alerts.push(args),
  })
  t.after(async () => {
    await svc.close()
    await fs.rm(root, { force: true, recursive: true })
  })
  return { svc, alerts, events, calls, vault }
}

test('All restored profiles synchronise without selection, initial history is silent and unread counts remain intact', async (t) => {
  const max1 = profile(),
    max2 = profile(),
    wa = profile('WhatsApp'),
    idle = profile('Telegram', false)
  const rows = new Map([
    [max1, Array.from({ length: 251 }, (_, i) => room(max1, i, { unread: 2 }))],
    [max2, [room(max2, 1)]],
    [wa, [room(wa, 1)]],
  ])
  const loaded = Promise.withResolvers()
  const { svc, alerts, events, calls } = await fixture(t, [max1, max2, wa, idle], (p, op, input) => {
    switch (op) {
      case 'changes':
        return { cursor: 'rev1', changed: !input.since }
      case 'chats':
        return rows.get(p).slice(input.offset, input.offset + input.take)
      case 'status':
        return [{ source: p.source, connected: true }]
      case 'accountPhone':
        if (calls.filter((c) => c.op === 'accountPhone').length === 3) loaded.resolve()
        return { phone: '+12025550123' }
      case 'auth':
        return { step: 'ready' }
      default:
        throw Error('UNEXPECTED_CALL')
    }
  })
  svc.start()
  await loaded.promise
  await new Promise((resolve) => setImmediate(resolve))
  const state = svc.snapshot()
  assert.deepEqual(
    state.map((a) => a.chats.length),
    [251, 1, 1, 0]
  )
  assert.deepEqual(
    state.map((a) => a.connected),
    [true, true, true, false]
  )
  assert.equal(state[0].chats[250].unread, 2)
  assert.equal(
    calls.some((c) => c.slot === idle.slot || c.op === 'messages' || c.op === 'markRead'),
    false
  )
  assert.equal(alerts.length, 0)
  assert.equal(JSON.stringify(events).includes('secret-'), false)
  assert.equal(calls.filter((c) => c.op === 'chats' && c.slot === max1.slot).length, 2)
  const count = calls.length
  await svc.tick(svc.get(max1.slot))
  assert.deepEqual(
    calls.slice(count).map((c) => c.op),
    ['changes']
  )
})

test('Profile checks reject foreign messages and forwarding destinations before provider access', async (t) => {
  const p = profile(),
    other = profile(),
    chat = room(p, 1),
    foreign = room(other, 1)
  const { svc, calls } = await fixture(t, [p, other], () => [])
  await assert.rejects(svc.call(p.slot, 'messages', { key: foreign.key }), /INVALID_CHAT/)
  await assert.rejects(
    svc.call(p.slot, 'command', { key: chat.key, request: { op: 'forward', to: foreign.key } }),
    /INVALID_CHAT/
  )
  await assert.rejects(svc.call(p.slot, 'auth', { key: chat.key }), /INVALID_OPERATION/)
  assert.equal(calls.length, 0)
})

test('Notifications and automatic voice processing use only a matching, incoming local message', async (t) => {
  const p = profile()
  const chat = room(p, 1, { lastTime: Date.now(), lastId: 'new', unread: 1 })
  const voice = {
    id: 'new',
    time: chat.lastTime,
    author: 'Fixture',
    files: [{ kind: 'voice', index: 2 }],
  }
  let latest = { ...voice, id: 'old' }
  const { svc, events, alerts, calls } = await fixture(t, [p], () => [latest])
  const a = svc.get(p.slot)
  a.rows = [chat]
  a.started = Date.now()
  const previous = room(p, 1)
  await svc.incoming(a, chat, previous)
  assert.equal(alerts.length, 0)
  assert.equal(events.length, 0)
  latest = voice
  await svc.incoming(a, chat, previous)
  assert.equal(alerts.length, 1)
  assert.deepEqual(events, [['voice', { slot: p.slot, key: chat.key, id: voice.id, index: 2 }]])
  latest = { ...voice, outgoing: true }
  await svc.incoming(a, chat, previous)
  assert.equal(alerts.length, 1)
  assert.equal(events.length, 1)
  latest = voice
  p.chats[chat.key] = { muted: true }
  await svc.incoming(a, chat, previous)
  assert.equal(alerts.length, 1)
  assert.ok(calls.every((c) => c.op === 'messages' && c.input.localOnly === true))
})

test('The client can reopen after a transient opening error, and avatar requests are deduplicated', async (t) => {
  const p = profile(),
    { key } = room(p, 2)
  let attempts = 0
  const { svc, calls } = await fixture(
    t,
    [p],
    () => ({ base64: 'Zml4dHVyZQ==' }),
    (who, client) => {
      if (++attempts === 1) throw Error('TRANSIENT_ERROR')
      return client(who)
    }
  )
  await assert.rejects(svc.sdk(svc.get(p.slot), 'status'), /TRANSIENT_ERROR/)
  const responses = await Promise.all([svc.avatar(p.slot, key), svc.avatar(p.slot, key)])
  assert.deepEqual(responses, ['Zml4dHVyZQ==', 'Zml4dHVyZQ=='])
  assert.equal(attempts, 2)
  assert.equal(calls.length, 1)
})

test('Late login success cannot restore a removed profile or publish its credentials', async (t) => {
  const p = profile('Telegram', false)
  const started = Promise.withResolvers(),
    login = Promise.withResolvers()
  const { svc, events, vault } = await fixture(t, [p], () => {
    started.resolve()
    return login.promise
  })
  const auth = svc.auth(p.slot, { op: 'poll', fields: {} })
  await started.promise
  await svc.remove(p.slot)
  const saves = vault.saves
  const published = events.length
  login.resolve({ step: 'ready' })
  await assert.rejects(auth, /CLOSED/)
  assert.equal(vault.saves, saves)
  assert.equal(events.length, published)
  assert.deepEqual(svc.snapshot(), [])
})

test('A local removal cutoff hides old messages, retains later arrivals, and persists per profile', async (t) => {
  const p = profile(),
    q = profile()
  const first = room(p, 1),
    second = room(q, 1)
  const { svc, vault } = await fixture(t, [p, q], (_p, op) => {
    if (op === 'messages')
      return [
        { id: 'new', time: Date.now() + 1000 },
        { id: 'old', time: first.lastTime },
      ]
    return {}
  })
  svc.get(p.slot).rows = [first]
  svc.get(q.slot).rows = [second]
  svc.preference(p.slot, first.key, 'remove')
  assert.deepEqual(
    svc.snapshot().map((a) => a.chats.length),
    [0, 1]
  )
  assert.deepEqual(
    (await svc.call(p.slot, 'messages', { key: first.key })).map((m) => m.id),
    ['new']
  )
  assert.equal((await svc.call(q.slot, 'messages', { key: second.key })).length, 2)
  assert.equal(vault.saves, 1)
  first.lastTime = Date.now() + 2000
  assert.deepEqual(
    svc.snapshot().map((a) => a.chats.length),
    [1, 1]
  )
})

test('Discarding a login cannot remove a linked account, even after a late success', async (t) => {
  const active = profile('Telegram', false)
  const pending = profile('Telegram', false)
  const { svc, vault } = await fixture(t, [active, pending], () => ({}))
  active.ready = true
  await assert.rejects(svc.remove(active.slot, { unfinishedOnly: true }), /PROFILE_ALREADY_LINKED/)
  assert.equal(svc.get(active.slot).controller.signal.aborted, false)
  await svc.remove(pending.slot, { unfinishedOnly: true })
  assert.deepEqual(vault.data.profiles, [active])
})

test('Direct updates exactly the changed rows, with fallback after an expired cursor', async (t) => {
  const account = profile()
  const rooms = [room(account, 1), room(account, 2)]
  let version = 0
  const { svc, calls } = await fixture(t, [account], (_, op, input) => {
    if (op === 'status') return [{ connected: true }]
    if (op === 'accountPhone') return {}
    if (op === 'changes')
      return {
        changed: true,
        cursor: String(++version),
        reset: version !== 2,
        events: ['read', 'chat'].map((kind) => ({ kind, key: rooms[1].key })),
      }
    if (op === 'chats') return input.keys ? [{ ...rooms[1], unread: 5 }] : rooms
    throw Error('UNEXPECTED_CALL')
  })
  const a = svc.get(account.slot)
  await svc.tick(a)
  await svc.tick(a)
  assert.equal(a.rows.length, 2)
  assert.equal(a.rows.find((c) => c.key === rooms[1].key).unread, 5)
  await svc.tick(a)
  assert.deepEqual(
    calls.filter((c) => c.op === 'chats').map((c) => c.input.keys),
    [undefined, [rooms[1].key], undefined]
  )
  assert.ok(!calls.some((c) => c.op === 'markRead'))
})

test('Each account waits for events independently, closes without scheduling another wait', async (t) => {
  const profiles = [profile(), profile('WhatsApp'), profile('Telegram')]
  const ready = Promise.withResolvers()
  const gate = Promise.withResolvers()
  const waiting = new Set()
  const { svc, calls } = await fixture(t, profiles, (p, op, input) => {
    if (op === 'changes' && input.waitMs) {
      assert.ok(!waiting.has(p.slot))
      waiting.add(p.slot)
      if (waiting.size === profiles.length) ready.resolve()
      return gate.promise
    }
    if (op === 'changes') return { cursor: 'start', changed: true }
    if (op === 'chats') return []
    if (op === 'status') return [{ connected: true }]
    if (op === 'accountPhone' || op === 'auth') return {}
    throw Error('UNEXPECTED_CALL')
  })
  svc.start()
  svc.start()
  await ready.promise
  await svc.close()
  const n = calls.length
  gate.resolve({ changed: true, cursor: 'late' })
  await new Promise((resolve) => setTimeout(resolve, 50))
  assert.equal(calls.length, n)
})

test('Beacon isolates profiles, reopens on incoming only and never marks preview read', async (t) => {
  const one = profile(),
    two = profile()
  const { svc, calls } = await fixture(t, [one, two], (p, op, x) => {
    assert.equal(op, 'messages')
    return [{ key: x.key, time: Date.now(), id: 'new', outgoing: p.slot === two.slot }]
  })
  const a = svc.get(one.slot),
    b = svc.get(two.slot)
  const c = room(one, 1),
    d = room(two, 1)
  a.rows = [c]
  b.rows = [d]
  svc.preference(one.slot, c.key, 'taskNote', 'private')
  svc.preference(one.slot, c.key, 'beacon', 'done')
  svc.preference(two.slot, d.key, 'beacon', 'hour')
  assert.equal(one.chats[c.key].beacon.until, null)
  const changed = { ...c, lastId: 'new' }
  a.rows = [changed]
  await svc.incoming(a, changed, c)
  assert.equal(one.chats[c.key].beacon.until, 0)
  assert.equal(one.chats[c.key].beacon.note, 'private')
  assert.equal(two.chats[d.key].beacon.note, undefined)
  const sent = { ...d, lastId: 'new' }
  b.rows = [sent]
  await svc.incoming(b, sent, d)
  assert.ok(two.chats[d.key].beacon.until > Date.now())
  assert.ok(calls.every((r) => r.op === 'messages' && r.input.localOnly))
})
test('Direct refreshes the full list for unknown or stale partial rows', async (t) => {
  const p = profile(),
    first = room(p, 1),
    second = room(p, 2)
  const { svc, calls } = await fixture(t, [p], (_, op, x) =>
    x.keys ? [x.keys[0] === first.key ? { ...first, lastTime: 1 } : second] : [first, second]
  )
  const a = svc.get(p.slot)
  a.loaded = true
  a.rows = [first]
  for (const c of [second, first]) await svc.refresh(a, new Set([c.key]))
  assert.equal(calls.filter((r) => !r.input.keys).length, 2)
})

test('Tasks persist deadlines, fire once, and respect completion and deletion', async (t) => {
  const p = profile()
  const { svc, alerts, calls } = await fixture(t, [p])
  const c = room(p, 1)
  svc.get(p.slot).rows = [c]
  const set = (value) => svc.preference(p.slot, c.key, 'beacon', value)
  const due = Date.now() + 60000
  assert.throws(() => set(1))
  assert.throws(() => svc.preference(p.slot, c.key, 'taskNote', 'a'.repeat(1001)))
  set(due)
  svc.preference(p.slot, c.key, 'taskNote', 'test')
  svc.dueTasks(due - 1)
  assert.equal(alerts.length, 0)
  svc.dueTasks(due)
  svc.dueTasks(due + 1)
  assert.equal(alerts.length, 1)
  assert.equal(alerts[0][3], true)
  assert.equal(p.chats[c.key].beacon.note, 'test')
  assert.equal(p.chats[c.key].beacon.until, 0)
  set('tomorrow')
  assert.equal(new Date(p.chats[c.key].beacon.until).getHours(), 9)
  set('done')
  svc.dueTasks(due + 86400000 * 2)
  assert.equal(calls.length, 0)
  set(due)
  svc.preference(p.slot, c.key, 'remove')
  svc.dueTasks(due)
  assert.equal(alerts.length, 1)
})

test('WhatsApp joins only reciprocal addresses and refreshes the same chat from either side', async (t) => {
  const p = profile('WhatsApp')
  const lid = room(p, '123@lid', { title: 'Same', lastId: 'a', lastTime: 1000, unread: 2 })
  const pn = room(p, '456@s.whatsapp.net', { title: 'Same', lastId: 'b', lastTime: 2000, unread: 1 })
  const other = room(p, '789@lid', { title: 'Same' })
  for (const c of [lid, pn, other]) c.id = JSON.parse(c.key)[2]
  lid.peerKey = pn.key
  pn.peerKey = lid.key
  other.peerKey = pn.key
  p.folders = [{ keys: [pn.key] }]
  const { svc, calls } = await fixture(t, [p], (_, op, input) => {
    if (op === 'chats')
      return [lid, pn, other]
        .filter((c) => !input.keys || input.keys.includes(c.key))
        .map((c) => ({ ...c }))
    if (op === 'messages') return [{ key: lid.key, id: pn.lastId, author: 'test', time: pn.lastTime }]
    if (op === 'markRead') return { ok: true }
    throw Error(op)
  })
  const a = svc.get(p.slot)
  await svc.refresh(a)
  const snapshot = svc.snapshot()[0]
  assert.equal(snapshot.chats.length, 2)
  const merged = snapshot.chats.find((c) => c.key === lid.key)
  assert.equal(merged.unread, 3)
  assert.equal(merged.lastId, 'b')
  assert.deepEqual(snapshot.folders[0].keys, [lid.key])
  pn.previewKind = 'voice'
  pn.lastId = 'c'
  pn.lastTime = Date.now()
  await svc.refresh(a, new Set([pn.key]))
  assert.equal(a.rows.length, 2)
  assert.equal(a.rows[0].key, lid.key)
  assert.equal(a.rows[0].lastId, 'c')
  assert.equal(a.rows[0].preview, 'Голосовое сообщение')
  assert.equal(a.rows[0].unread, 3)
  await svc.call(p.slot, 'messages', { key: lid.key, localOnly: true })
  assert.ok(calls.some((r) => r.op === 'messages' && r.input.peerKey === pn.key))
  assert.ok(!calls.some((r) => r.op === 'markRead'))
  await assert.rejects(svc.call(p.slot, 'markRead', { key: lid.key, lastId: 'b' }), /CHANGED_CHAT/)
  await svc.call(p.slot, 'markRead', { key: lid.key, lastId: 'c' })
  assert.deepEqual(
    calls.filter((r) => r.op === 'markRead').map((r) => r.input.lastId),
    ['a', 'c']
  )
  lid.previewKind = 'photo'
  lid.lastId = 'd'
  lid.lastTime = pn.lastTime + 1
  await svc.refresh(a, new Set([lid.key]))
  assert.equal(a.rows[0].lastId, 'd')
  assert.equal(a.rows[0].preview, 'Фото')
  assert.equal(a.rows[0].key, lid.key)
  assert.equal(a.rows[0].alternateKey, pn.key)
  pn.lastId = 'd'
  pn.lastTime = lid.lastTime
  await svc.refresh(a, new Set([pn.key]))
  assert.equal(a.rows[0].unread, 2)
  delete pn.peerKey
  await svc.refresh(a, new Set([pn.key]))
  assert.equal(a.rows.length, 3)
  assert.equal(a.pairs.size, 0)
})

test('Media previews distinguish empty chats, captions and attachments without loading messages', async (t) => {
  const p = profile()
  const cases = [
    [null, null, null, ''],
    ['a', 'voice', '', 'Голосовое сообщение'],
    ['b', 'audio', ' ', 'Аудио'],
    ['c', 'video', '［Видео］', 'Видео'],
    ['d', 'photo', null, 'Фото'],
    ['e', 'photo', 'В отпуске', 'В отпуске'],
    ['f', 'document', '［Счёт.pdf］', '［Счёт.pdf］'],
    ['g', null, '', 'Сообщение'],
    ['h', 'photo', '［Лето］', '［Лето］'],
  ]
  const { svc, calls } = await fixture(t, [p], () =>
    cases.map(([lastId, previewKind, preview], i) => room(p, i, { lastId, previewKind, preview }))
  )
  await svc.refresh(svc.get(p.slot))
  assert.deepEqual(
    svc.snapshot()[0].chats.map((c) => c.preview),
    cases.map((c) => c[3])
  )
  assert.deepEqual(
    calls.map((c) => c.op),
    ['chats']
  )
})

test('WhatsApp keeps a linked session through a network outage and reloads missed chats even with an unchanged cursor', async (t) => {
  const p = profile('WhatsApp')
  const chat = room(p, 1)
  let online = true, linked = true, label = 'Disconnected'
  const { svc, calls, vault } = await fixture(t, [p], (_, op, input) => {
    if (op === 'changes') return { cursor: 'stable', changed: false }
    if (op === 'chats') return [{ ...chat }]
    if (op === 'status') return [{ connected: online, label }]
    if (op === 'auth') {
      if (input.op === 'poll') return { step: 'disconnected' }
      return { step: !linked ? 'phone' : online ? 'ready' : 'offline' }
    }
    if (op === 'messages') return []
    return {}
  })
  const a = svc.get(p.slot)
  async function check() {
    a.lastCheck = 0
    await svc.tick(a)
    return svc.snapshot()[0]
  }
  assert.equal((await check()).connected, true)
  online = false
  const offline = await check()
  assert.equal(offline.connected, false)
  assert.equal(offline.error, null)
  assert.equal(offline.chats[0].lastId, 'old')
  assert.equal((await check()).error, null)
  chat.lastId = 'missed'
  online = true
  const back = await check()
  assert.equal(back.connected, true)
  assert.equal(back.chats[0].lastId, 'missed')
  assert.equal(a.retryAt, 0)
  online = false
  label = 'WA_LIMIT'
  const beforeLimit = calls.filter(c => c.op === 'auth').length
  assert.equal((await check()).error, 'WA_LIMIT')
  assert.equal((await check()).error, 'WA_LIMIT')
  assert.equal(calls.filter(c => c.op === 'auth').length, beforeLimit)
  label = 'LOGGED_OUT'
  linked = false
  assert.equal((await check()).error, 'LOGIN_REQUIRED')
  label = 'Disconnected'
  assert.equal((await check()).error, 'LOGIN_REQUIRED')
  assert.ok(calls.filter(c=>c.op==='auth').every(c=>c.input.fields?.method==='restore'))
  assert.equal(p.ready, true)
  assert.equal(vault.saves, 0)
})

test('WhatsApp rotates a stuck network helper only when idle and reuses the same saved profile', async (t) => {
  const p = profile('WhatsApp')
  const opened = []
  let closed = 0
  const pending = Promise.withResolvers()
  const {svc, calls} = await fixture(t,[p],(_,op,input)=>{
    if(op==='changes') return {cursor:'stable',changed:false}
    if(op==='chats') return [room(p,1)]
    if(op==='download') return pending.promise
    if(op==='status') return [{connected:opened.length>1}]
    if(op==='auth') return {step:opened.length>1?'ready':'offline'}
    return {}
  },(user,make)=>{
    opened.push(user)
    return {...make(user),async close(){closed++}}
  })
  const a=svc.get(p.slot)
  await svc.tick(a)
  assert.equal(a.error,null)
  a.retryAt=Date.now()-1
  const download=svc.sdk(a,'download')
  a.lastCheck=0
  await svc.tick(a)
  assert.equal(closed,0)
  pending.resolve({})
  await download
  a.lastCheck=0
  await svc.tick(a)
  assert.equal(closed,1)
  assert.deepEqual(opened,[p,p])
  assert.equal(a.cursor,null)
  a.lastCheck=0
  await svc.tick(a)
  assert.equal(a.online,true)
  assert.equal(a.rows.length,1)
  assert.ok(calls.filter(c=>c.op==='auth').every(c=>c.input.fields?.method==='restore'))
})
