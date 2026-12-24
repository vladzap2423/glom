'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const net = require('node:net')
const { once } = require('node:events')
const { spawn } = require('node:child_process')
const path = require('node:path')
const { createInterface } = require('node:readline')
const { createAgentServer } = require('../agents/index.cjs')
const { credentials, request, frame } = require('../agents/stdio.cjs')

const randomToken = () => crypto.randomBytes(32).toString('base64')
const packet = (method, params = {}) => ({ jsonrpc: '2.0', id: 1, method, params })
const invoke = (name, args) => packet('tools/call', { name, arguments: args })
const body = (result) => JSON.parse(result.content[0].text)
function fixture(t) {
  const token = randomToken()
  const accounts = [
    {
      slot: 'first',
      name: 'One',
      source: 'MAX',
      connected: true,
      chats: [
        { key: 'same', id: '-4', title: 'Team' },
        { key: 'two', id: '44', title: 'Personal' },
      ],
    },
    {
      slot: 'second',
      name: 'Two',
      source: 'WhatsApp',
      connected: true,
      chats: [{ key: 'same', id: '12@g.us', title: 'Team' }],
    },
  ]
  const rows = Array.from({ length: 60 }, (_, i) => ({
    id: 'r' + i,
    cursor: { t: i + 1, row: i + 1 },
    time: i + 1,
    body: i % 2 ? 'Alert' : 'OK',
    author: i === 57 ? 'Вы' : 'Tester',
    files: [{ path: 'private-path' }],
    secret: 'private-value',
  })).reverse()
  const calls = []
  const server = createAgentServer({
    snapshot: () => accounts,
    call: async (slot, operation, input) => {
      calls.push({ slot, operation, input })
      if (operation === 'send') return { receipt: 'accepted', note: 'internal' }
      assert.equal(operation, 'messages')
      assert.equal(input.localOnly, true)
      return rows
        .filter(
          (r) =>
            (!input.before || r.cursor.t < input.before.t) && (!input.query || r.body === input.query)
        )
        .slice(0, input.take)
    },
  })
  t.after(() => server.stop())
  const auth = credentials(token)
  const rpc = async (data) => JSON.parse(await request(auth, Buffer.from(JSON.stringify(data))))
  const tool = async (name, args = {}) => (await rpc(invoke(name, args))).result
  return { server, token, accounts, calls, auth, rpc, tool }
}

test('stdio initializes over local IPC and lists groups without disclosing keys', async (t) => {
  const { server, token, calls } = fixture(t)
  assert.equal(server.running, false)
  await server.start({ token })
  const proc = spawn(process.execPath, [path.resolve(__dirname, '../agents/stdio.cjs')], {
    env: { SystemRoot: process.env.SystemRoot, TMPDIR: process.env.TMPDIR, PINGVELA_MCP_TOKEN: token },
    stdio: 'pipe',
  })
  t.after(() => proc.kill())
  const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]()
  let errors = ''
  proc.stderr.on('data', (chunk) => {
    errors += chunk.toString()
  })
  const input = [
    packet('initialize', { protocolVersion: '2025-06-18' }),
    { jsonrpc: '2.0', method: 'notifications/initialized' },
    packet('tools/list'),
    invoke('list_groups', {}),
  ]
  proc.stdin.end(input.map((v) => JSON.stringify(v) + '\n').join(''))
  const results = []
  for await (const line of lines) results.push(JSON.parse(line).result)
  assert.equal(results.length, 3)
  assert.equal(results[0].protocolVersion, '2025-06-18')
  assert.equal(
    results[1].tools.some((t) => t.name === 'send_message'),
    false
  )
  const chats = body(results[2])
  assert.deepEqual(
    chats.map((c) => c.account),
    ['One', 'Two']
  )
  assert.notEqual(chats[0].alias, chats[1].alias)
  assert.equal(chats[0].canSend, false)
  assert.equal(JSON.stringify(results).includes(token), false)
  assert.equal(JSON.stringify(results).includes('same'), false)
  assert.equal(calls.length, 0)
  assert.equal(errors, '')
})

test('read-only history, account routing, ordered cursors, search and incoming matches', async (t) => {
  const { server, token, tool, calls } = fixture(t)
  await server.start({ token })
  const [chat] = body(await tool('list_chats', { offset: 2 }))
  const alias = chat.alias
  const rows = body(
    await tool('read_messages', { alias, take: 2, query: 'Alert', before: { t: 60, row: 60 } })
  )
  assert.deepEqual(
    rows.map((row) => row.time),
    [58, 56]
  )
  assert.equal(calls[0].slot, 'second')
  assert.equal(calls[0].input.key, 'same')
  assert.equal(JSON.stringify(rows).includes('private'), false)
  const baseline = body(await tool('check_new_messages', { alias }))
  assert.deepEqual(baseline.messages, [])
  assert.deepEqual(baseline.next, { t: 60, row: 60 })
  const page = body(await tool('check_new_messages', { alias, after: { t: 1, row: 1 }, take: 3 }))
  assert.deepEqual(
    page.messages.map((row) => row.time),
    [2, 3, 4]
  )
  const matches = body(
    await tool('find_important', { alias, terms: ['ALERT'], after: { t: 55, row: 55 } })
  )
  assert.deepEqual(
    matches.messages.map((row) => row.time),
    [56, 60]
  )
  assert.deepEqual(matches.next, baseline.next)
  for (const invalid of [
    { alias, take: 100 },
    { alias, localOnly: false },
    { alias, key: 'two' },
    { alias: 'bad' },
  ]) {
    assert.equal((await tool('read_messages', invalid)).isError, true)
  }
  assert.equal((await tool('send_message', { alias, text: 'fixture' })).isError, true)
  assert.ok(calls.every((c) => c.operation === 'messages' && c.input.localOnly))
})

test('explicit direct permission only, duplicate IDs, disconnect, stop and credential rotation', async (t) => {
  const { server, token, tool, calls, accounts } = fixture(t)
  await server.start({ token, directSend: true })
  const chat = body(await tool('list_chats'))[0]
  assert.equal(chat.canSend, true)
  const input = { alias: chat.alias, text: 'synthetic', requestId: crypto.randomUUID() }
  const result = await tool('send_message', input)
  assert.equal(body(result).state, 'accepted')
  assert.deepEqual(await tool('send_message', input), result)
  assert.equal((await tool('send_message', { ...input, text: 'other' })).isError, true)
  assert.deepEqual(calls, [
    { slot: 'first', operation: 'send', input: { key: 'same', text: 'synthetic' } },
  ])
  accounts[0].connected = false
  assert.equal((await tool('send_message', { ...input, requestId: crypto.randomUUID() })).isError, true)
  accounts.shift()
  assert.equal((await tool('read_messages', { alias: chat.alias })).isError, true)
  assert.equal(calls.length, 1)
  await server.stop()
  assert.equal(server.running, false)
  await assert.rejects(tool('list_chats'))
  await server.start({ token: randomToken() })
  await assert.rejects(tool('list_chats'))
})

test('a process knowing only the pipe path cannot call tools or extract history', async (t) => {
  const { server, token, calls, auth } = fixture(t)
  await assert.rejects(server.start({ token: 'bad' }))
  await server.start({ token, directSend: true })
  await assert.rejects(
    request({ ...auth, key: crypto.randomBytes(32) }, Buffer.from(JSON.stringify(packet('tools/list'))))
  )
  const socket = net.createConnection(auth.endpoint)
  const [challenge] = await once(socket, 'data')
  const closed = once(socket, 'close')
  socket.write(
    frame(
      auth.key,
      crypto.randomBytes(challenge.length),
      'request',
      Buffer.from(JSON.stringify(packet('tools/list')))
    )
  )
  await closed
  assert.equal(calls.length, 0)
  assert.equal(server.running, true)
})

test('official MCP SDK discovers tools and reads a synthetic chat through stdio', async (t) => {
  let Client, StdioClientTransport
  try {
    ;({ Client } = await import('@modelcontextprotocol/sdk/client/index.js'))
    ;({ StdioClientTransport } = await import('@modelcontextprotocol/sdk/client/stdio.js'))
  } catch (error) {
    if (error.code === 'ERR_MODULE_NOT_FOUND')
      return t.skip('Install repository root dependencies for MCP SDK integration')
    throw error
  }
  const { server, token } = fixture(t)
  await server.start({ token })
  const client = new Client({ name: 'fixture', version: '1' })
  t.after(() => client.close())
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [path.resolve(__dirname, '../agents/stdio.cjs')],
      env: { PINGVELA_MCP_TOKEN: token },
    })
  )
  assert.equal((await client.listTools()).tools.length, 5)
  const list = await client.callTool({ name: 'list_groups', arguments: {} })
  const [{ alias }] = body(list)
  const messages = await client.callTool({ name: 'read_messages', arguments: { alias, take: 2 } })
  assert.equal(body(messages).length, 2)
})
