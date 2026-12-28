'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const path = require('node:path')
const fs = require('node:fs/promises')
const os = require('node:os')
const { randomUUID, randomBytes } = require('node:crypto')
const { openTelegram } = require('../telegram/index.cjs')
const { createTransport, failure, tdError } = require('../telegram/transport.cjs')

const slot = 'fixture-slot'
const key = JSON.stringify(['Telegram', slot, '77'])
const td = (name, args = {}) => ({ '@type': name, ...args })
const ready = td('authorizationStateReady')
const params = td('authorizationStateWaitTdlibParameters')
const chat = {
  id: 77,
  title: 'Synthetic',
  type: td('chatTypePrivate', { user_id: 77 }),
  last_message: { id: 30, date: 5 },
  last_read_outbox_message_id: 10,
  unread_count: 7,
}
const outgoing = (id, fields) => ({
  id,
  chat_id: 77,
  is_outgoing: true,
  date: 5,
  content: td('messageText', { text: td('formattedText', { text: 'fixture' }) }),
  ...fields,
})

function profile() {
  return { slot, apiId: 123456, apiHash: '0'.repeat(32), key: randomBytes(32).toString('base64') }
}
async function fixture(t, responder, state = ready) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-td-fixture-'))
  const calls = []
  let auth = params
  const invoke = async (method, fields = {}) => {
    calls.push({ method, fields })
    if (method === 'getAuthorizationState') return auth
    if (method === 'setTdlibParameters') {
      auth = state
      return td('ok')
    }
    if (method === 'close') return td('ok')
    if (method === 'getChat') return { ...chat, id: fields.chat_id }
    if (method === 'getUser') return { id: fields.user_id, first_name: 'Тест' }
    return responder(method, fields)
  }
  const client = createTransport(invoke, { directory, ...profile() })
  function step(next) {
    auth = next
    client.update(td('updateAuthorizationState', { authorization_state: auth }))
  }
  t.after(async () => {
    await client.close()
    await fs.rm(directory, { recursive: true, force: true })
  })
  await client.initialize()
  return { client, calls, step, directory, call: client.call }
}

test('TD auth routes phone, email, one-time codes, 2FA and rotating QR challenges through matching states', async (t) => {
  const phone = td('authorizationStateWaitPhoneNumber')
  const qr = (link) => td('authorizationStateWaitOtherDeviceConfirmation', { link })
  const { call, step, calls } = await fixture(
    t,
    (op, args) => {
      switch (op) {
        case 'setAuthenticationPhoneNumber':
          assert.equal(args.phone_number, '+12025550123')
          step(td('authorizationStateWaitCode'))
          break
        case 'checkAuthenticationCode':
          step(td('authorizationStateWaitEmailAddress'))
          break
        case 'setAuthenticationEmailAddress':
          step(td('authorizationStateWaitEmailCode'))
          break
        case 'checkAuthenticationEmailCode':
          assert.equal(args.code.code, '12345')
          step(td('authorizationStateWaitPassword'))
          break
        case 'checkAuthenticationPassword':
          if (args.password === 'wrong') throw tdError({ code: 400, message: 'PASSWORD_HASH_INVALID' })
          step(ready)
          break
        case 'requestQrCodeAuthentication':
          step(qr('tg://login?token=fixture'))
          break
        default:
          assert.fail(op)
      }
      return td('ok')
    },
    phone
  )
  const answer = (fields) => call('auth', { op: 'answer', fields })
  assert.equal((await call('auth', { op: 'poll' })).fields[0].id, 'phone')
  assert.deepEqual(await call('chats'), [])
  assert.equal((await answer({ phone: '+1 (202) 555-0123' })).step, 'code')
  assert.equal((await answer({ code: '12345' })).step, 'email')
  assert.equal((await answer({ email: 'fixture@example.com' })).step, 'emailCode')
  assert.equal((await answer({ code: '12345' })).fields[0].id, 'password')
  assert.equal((await answer({ password: 'wrong' })).error, 'PASSWORD_HASH_INVALID')
  assert.equal((await answer({ password: 'synthetic' })).step, 'ready')
  step(phone)
  const result = await call('auth', { op: 'begin', fields: { method: 'qr' } })
  assert.equal(result.qr, 'tg://login?token=fixture')
  step(qr('tg://login?token=fixture-2'))
  assert.equal((await call('auth', { op: 'poll' })).qr, 'tg://login?token=fixture-2')
  assert.equal(calls.filter((c) => c.method === 'requestQrCodeAuthentication').length, 1)
  assert.equal(tdError({ code: 400, message: 'synthetic private data' }).message, 'TELEGRAM_ERROR')
  assert.equal(calls[1].fields.database_encryption_key.length, 44)
})

test('History handles short first responses, inclusive boundaries and separate account keys without reading remotely', async (t) => {
  const packets = [[50], [50, 40, 30], [30, 20, 10], [10], [50, 40]]
  const { call, calls } = await fixture(t, (op, fields) => {
    assert.equal(op, 'getChatHistory')
    const messages = packets.shift().map((id) => outgoing(id))
    if (fields.only_local) messages[0] = outgoing(50, { sending_state: td('messageSendingStateFailed') })
    return { messages }
  })
  const first = await call('messages', { key, take: 3 })
  assert.deepEqual(
    first.map((m) => m.id),
    ['50', '40', '30']
  )
  assert.deepEqual(first[0].cursor, { t: 5000, row: 50 })
  const second = await call('messages', { key, take: 3, before: first[2].cursor })
  assert.deepEqual(
    second.map((m) => m.id),
    ['20', '10']
  )
  assert.deepEqual(
    second.map((m) => m.delivery),
    ['accepted', 'read']
  )
  const local = await call('messages', { key, localOnly: true })
  assert.equal(local[0].delivery, 'failed')
  assert.equal(
    calls.some((c) => c.method === 'viewMessages'),
    false
  )
  const invalid = JSON.stringify(['Telegram', 'other-slot', '77'])
  await assert.rejects(call('send', { key: invalid, text: 'fixture' }), /INVALID_INPUT/)
  await assert.rejects(
    call('command', { key, request: { op: 'forward', id: '77', to: invalid } }),
    /INVALID_INPUT/
  )
  assert.equal(
    calls.some((c) => ['sendMessage', 'forwardMessages'].includes(c.method)),
    false
  )
})

test('Only explicit remote reads acknowledge a stable chat. TD updates wake changes listeners', async (t) => {
  const { call, client, calls } = await fixture(t, (op) => {
    if (op === 'viewMessages') return td('ok')
    if (op === 'getChats') return { chat_ids: [77] }
    assert.fail(op)
  })
  const before = await call('changes')
  const waiting = call('changes', { since: before.cursor, waitMs: 200 })
  client.update(td('updateChatReadOutbox', { chat_id: 77, last_read_outbox_message_id: 10 }))
  const after = await waiting
  assert.ok(after.changed)
  assert.notEqual(after.cursor, before.cursor)
  assert.equal((await call('changes', { since: after.cursor })).changed, false)
  assert.equal((await call('chats', { take: 1 }))[0].unread, 7)
  await assert.rejects(call('markRead', { key, lastId: '10', remote: true }), /CHANGED_CHAT/)
  await call('markRead', { key, lastId: '30' })
  assert.equal((await call('chats', { take: 1 }))[0].unread, 0)
  assert.equal(
    calls.some((c) => c.method === 'viewMessages'),
    false
  )
  await call('markRead', { key, lastId: '30', remote: true })
  const views = calls.filter((c) => c.method === 'viewMessages')
  assert.equal(views.length, 1)
  assert.deepEqual(views[0].fields.message_ids, [30])
})

test('Send acknowledges the matching server update, including success before response and async failure', async (t) => {
  let index = 0
  const { call, client, calls } = await fixture(t, (op, args) => {
    assert.equal(op, 'sendMessage')
    const temporary = ++index
    const type = index === 3 ? 'updateMessageSendFailed' : 'updateMessageSendSucceeded'
    const update = td(type, { message: outgoing(100 + index), old_message_id: temporary })
    if (index === 3) update.error = { code: 400 }
    if (index === 1) client.update(update)
    else setImmediate(() => client.update(update))
    return outgoing(temporary, { sending_state: td('messageSendingStatePending') })
  })
  const sent = await call('send', { key, text: 'fixture', reply: '17' })
  assert.equal(sent.id, '101')
  assert.equal(sent.receipt, 'accepted')
  assert.equal(calls.at(-1).fields.reply_to.message_id, 17)
  assert.equal((await call('send', { key, text: 'fixture' })).id, '102')
  await assert.rejects(call('send', { key, text: 'fixture' }), /SEND_FAILED/)
  await assert.rejects(call('send', { key, text: ' ' }), /INVALID_INPUT/)
})

test('Voice notes are extracted with duration, bounded downloads stay in the profile, uploads reject bad paths and malformed audio', async (t) => {
  const voice = { id: 88, size: 4 }
  const item = outgoing(1, {
    is_outgoing: false,
    sender_id: { user_id: 5 },
    content: td('messageVoiceNote', { voice_note: { voice, duration: 7, mime_type: 'audio/ogg' } }),
  })
  let local
  const { directory, call } = await fixture(t, async (op, data) => {
    switch (op) {
      case 'getChatHistory':
        return { messages: [item] }
      case 'getMessage':
        return item
      case 'downloadFile':
        return { local, size: 4 }
      case 'sendMessage': {
        const input = data.input_message_content
        assert.equal(input['@type'], 'inputMessageDocument')
        assert.equal((await fs.readFile(input.document.document.path)).toString(), 'TEST')
        return outgoing(2)
      }
      default:
        assert.fail(op)
    }
  })
  const [m] = await call('messages', { key, take: 1 })
  assert.equal(m.files[0].kind, 'voice')
  assert.equal(m.files[0].duration, 7)
  assert.equal(m.author, 'Тест')
  local = { is_downloading_completed: true, path: path.join(directory, 'files', 'temp.ogg') }
  await fs.writeFile(local.path, 'TEST')
  const media = await call('download', { key, id: '1' })
  assert.deepEqual(media, { base64: 'VEVTVA==' })
  local.path = path.join(directory, 'outside')
  await fs.writeFile(local.path, 'NO')
  await assert.rejects(call('download', { key, id: '1' }), /INVALID_PATH/)
  await assert.rejects(call('upload', { key, name: '../file.txt', ...media }), /INVALID_INPUT/)
  await assert.rejects(
    call('upload', { key, kind: 'voice', duration: 4, name: 'voice.ogg', ...media }),
    /INVALID_INPUT/
  )
  await call('upload', { key, kind: 'document', name: 'file.txt', ...media })
  assert.deepEqual(await fs.readdir(path.join(directory, 'uploads')), [])
})

test('Private chat confirmation is account scoped, detects reassignment, and never shares the owner phone', async (t) => {
  let user = 77
  let stored
  const { call, calls } = await fixture(t, (op, fields) => {
    if (op === 'searchUserByPhoneNumber') return { id: user, first_name: 'Test' }
    if (op === 'addContact') {
      stored = fields
      return td('ok')
    }
    if (op === 'createPrivateChat') return chat
    assert.fail(op)
  })
  const phone = '+12025550123'
  const result = await call('lookupContact', { phone })
  assert.equal(result.key, undefined)
  assert.equal(
    calls.some((c) => c.method === 'addContact'),
    false
  )
  user = 81
  const input = { phone, contactId: result.contactId, name: 'Fixture' }
  assert.equal((await call('addContact', input)).error, 'CONTACT_CHANGED')
  assert.equal(stored, undefined)
  user = 77
  assert.equal((await call('addContact', input)).key, key)
  assert.equal(stored.share_phone_number, false)
  assert.equal(stored.contact.first_name, 'Fixture')
})

test('Draft and local nickname edits are serialized and survive reopen through local client data', async (t) => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-td-prefs-'))
  t.after(() => fs.rm(directory, { force: true, recursive: true }))
  let saved = JSON.stringify({ pingvela: { draft: 'before', flag: 1 }, other: 'keep' })
  const invoke = async (method, fields = {}) => {
    switch (method) {
      case 'getChat':
        return { ...chat, client_data: saved }
      case 'getChats':
        return { chat_ids: [77] }
      case 'setChatClientData':
        saved = fields.client_data
        return td('ok')
      case 'close':
        return td('ok')
      default:
        assert.fail(method)
    }
  }
  const open = () => {
    const client = createTransport(invoke, { directory, ...profile() })
    client.update(td('updateAuthorizationState', { authorization_state: ready }))
    return client
  }
  const one = open()
  assert.equal((await one.call('draft', { key })).text, 'before')
  await Promise.all([
    one.call('saveDraft', { key, text: 'fixture' }),
    one.call('setLocalName', { key, name: 'Local' }),
  ])
  await one.close()
  const migrated = JSON.parse(saved)
  assert.equal(migrated.other, 'keep')
  assert.equal(migrated.pingvela, undefined)
  assert.equal(migrated.glom.flag, 1)
  const two = open()
  assert.equal((await two.call('draft', { key })).text, 'fixture')
  assert.equal((await two.call('chats', { take: 1 }))[0].nickname, 'Local')
  await two.close()
})

test(
  'Native helper processes initialize, close and reopen two blank synthetic profiles',
  { skip: !process.env.PV_TD_RESOURCES, timeout: 60000 },
  async (t) => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-td-smoke-'))
    t.after(() => fs.rm(root, { force: true, recursive: true }))
    const profiles = [0, 1].map(() => ({ ...profile(), key: randomBytes(32), slot: randomUUID() }))
    const resources = process.env.PV_TD_RESOURCES
    async function exercise(p) {
      const session = await openTelegram({ ...p, directory: path.join(root, p.slot), resources })
      try {
        const [auth, status] = await Promise.all([
          session.call('auth', { op: 'poll' }),
          session.call('status'),
        ])
        assert.equal(auth.step, 'phone')
        assert.equal(status[0].connected, false)
        assert.deepEqual(await session.call('chats'), [])
      } finally {
        await Promise.all([session.close(), session.close()])
      }
      await assert.rejects(session.call('status'), /CLOSED/)
    }
    await Promise.all(profiles.map(exercise))
    await Promise.all(profiles.map(exercise))
  }
)

test('The first chat page returns cached data while a single background load is still blocked', async (t) => {
  const pending = Promise.withResolvers()
  let ids = [77],
    loads = 0
  const { call, client } = await fixture(t, (op) => {
    if (op === 'getChats') return { chat_ids: ids }
    if (op === 'loadChats') {
      loads++
      return pending.promise
    }
    assert.fail(op)
  })
  const { cursor } = await call('changes')
  const rows = await call('chats', { take: 250 })
  assert.equal(rows[0].key, key)
  assert.equal(rows[0].lastTime, 5000)
  assert.equal(rows[0].lastId, '30')
  assert.equal((await call('chats', { take: 250 })).length, 1)
  assert.equal(loads, 1)
  ids = [77, 89]
  pending.resolve(td('ok'))
  client.update(td('updateNewChat', { chat: { ...chat, id: 89 } }))
  assert.equal((await call('changes', { since: cursor })).changed, true)
  assert.equal((await call('chats', { offset: 1, take: 1 }))[0].id, '89')
})

test('Forwarding waits for destination confirmation; native command payloads are explicit', async (t) => {
  const { call, client, calls } = await fixture(t, (op, params) => {
    if (op === 'forwardMessages') {
      const message = { ...outgoing(21), chat_id: params.chat_id }
      client.update(td('updateMessageSendSucceeded', { message, old_message_id: 7 }))
      return { messages: [{ ...message, id: 7, sending_state: td('messageSendingStatePending') }] }
    }
    if (op === 'editMessageText') return outgoing(params.message_id)
    if (['sendChatAction', 'pinChatMessage', 'deleteMessages', 'addMessageReaction'].includes(op))
      return td('ok')
    assert.fail(op)
  })
  const command = (request) => call('command', { key, request })
  const to = JSON.stringify(['Telegram', slot, '98'])
  assert.equal((await command({ op: 'forward', id: '17', to })).id, '21')
  assert.deepEqual(calls.at(-1).fields.message_ids, [17])
  assert.equal(calls.at(-1).fields.chat_id, 98)
  assert.equal(calls.at(-1).fields.from_chat_id, 77)
  await command({ op: 'edit', id: '17', text: 'edited' })
  assert.equal(calls.at(-1).fields.input_message_content.text.text, 'edited')
  await command({ op: 'pin', id: '17' })
  assert.equal(calls.at(-1).fields.disable_notification, true)
  await command({ op: 'deleteMessage', id: '17' })
  assert.equal(calls.at(-1).fields.revoke, true)
  await command({ op: 'typing' })
  assert.equal(calls.at(-1).fields.action['@type'], 'chatActionTyping')
  await call('react', { key, id: '17', emoji: '👍' })
  assert.equal(calls.at(-1).fields.reaction_type.emoji, '👍')
  await assert.rejects(command({ op: 'sendLocation', latitude: NaN, longitude: 0 }), /INVALID_INPUT/)
})

test('Cached incremental reads deliver the earliest unseen rows first; reconnect does not send view receipts', async (t) => {
  const { call, calls, client } = await fixture(t, (op, args) => {
    if (op === 'getChatHistory') {
      assert.equal(args.only_local, true)
      assert.equal(args.from_message_id, 1)
      return { messages: [outgoing(3), outgoing(2), outgoing(1)] }
    }
    assert.fail(op)
  })
  const status = async (name) => {
    client.update(td('updateConnectionState', { state: td('connectionState' + name) }))
    return (await call('status'))[0].connected
  }
  assert.equal(await status('WaitingForNetwork'), false)
  assert.equal(await status('Updating'), true)
  assert.equal(await status('Ready'), true)
  const after = { t: 5000, row: 1 }
  const page = await call('messages', { key, localOnly: true, after, take: 2 })
  assert.deepEqual(
    page.map((m) => m.id),
    ['2', '3']
  )
  await assert.rejects(call('messages', { key, after }), /INVALID_INPUT/)
  assert.equal(
    calls.some((c) => c.method === 'viewMessages'),
    false
  )
})

test('Telegram MCP search scans only cached pages and handles tied dates and inclusive boundaries', async (t) => {
  const pages = [[5, 4], [4, 3, 2], [2, 1], [1]]
  const { call, calls } = await fixture(t, (op, args) => {
    assert.equal(op, 'getChatHistory')
    assert.equal(args.only_local, true)
    assert.equal(args.query, undefined)
    const messages = pages.shift().map(id => outgoing(id, {
      content: td('messageText', { text: td('formattedText', { text: id % 2 ? 'misc' : 'Тест строки' }) })
    }))
    return { messages }
  })
  const rows = await call('messages', { key, localOnly: true, query: 'ТЕСТ', take: 10 })
  assert.deepEqual(rows.map(m => m.id), ['4', '2'])
  assert.equal(calls.some(c => c.method === 'searchChatMessages'), false)
  assert.equal(calls.some(c => c.method === 'viewMessages'), false)
})

test('Telegram Win64 distribution has a complete native runtime and matching worker sources', async (t) => {
  const target = path.resolve(__dirname, '../../../releases/WinTelegram')
  if (!require('node:fs').existsSync(target)) return t.skip('Build WinTelegram with node telegram/build.cjs')
  for (const name of [
    'node.exe',
    'tdjson.dll',
    'tdl.node',
    'msvcp140.dll',
    'vcruntime140.dll',
    'vcruntime140_1.dll',
  ]) {
    const handle = await fs.open(path.join(target, name))
    try {
      const header = Buffer.alloc(4096)
      const { bytesRead } = await handle.read(header)
      assert.equal(bytesRead, 4096)
      assert.equal(header.toString('ascii', 0, 2), 'MZ')
      const pe = header.readUInt32LE(60)
      assert.equal(header.readUInt32LE(pe), 0x4550)
      assert.equal(header.readUInt16LE(pe + 4), 0x8664)
    } finally {
      await handle.close()
    }
  }
  for (const name of ['worker.cjs', 'transport.cjs']) {
    const source = await fs.readFile(path.join(__dirname, '../telegram', name))
    const packed = await fs.readFile(path.join(target, name))
    assert.ok(source.equals(packed), 'Run telegram/build.cjs after changing ' + name)
  }
  for (const name of ['Node-LICENSE.txt', 'tdl-LICENSE.txt', 'THIRD-PARTY.txt']) {
    assert.ok((await fs.stat(path.join(target, name))).size > 500)
  }
})

test('Telegram call previews distinguish voice, video and missed calls', async (t) => {
  const { call } = await fixture(t, async (op) => {
    assert.equal(op, 'getChatHistory')
    return { messages: [
      outgoing(2, { content: td('messageCall', { is_video: true, discard_reason: td('callDiscardReasonMissed') }) }),
      outgoing(1, { content: td('messageCall', { duration: 65 }) }),
    ] }
  })
  const rows = await call('messages', { key, take: 2 })
  assert.deepEqual(rows.map(m => m.body), ['Видеозвонок · пропущен', 'Аудиозвонок · 1:05'])
})
test('Contact metadata uses only the visible private peer phone and handles removal', async t=>{
 const {call,client}=await fixture(t,op=>{if(op==='getChats')return {chat_ids:[77]};assert.fail(op)})
 const update=phone_number=>client.update(td('updateUser',{user:{id:77,phone_number}}))
 update('12025550147')
 assert.equal((await call('chats',{take:1}))[0].contactPhone,undefined)
 const get=async()=>(await call('chats',{take:1,contactDetails:true}))[0]
 assert.equal((await get()).contactPhone,'12025550147')
 update('')
 assert.equal((await get()).contactPhone,'')
})
