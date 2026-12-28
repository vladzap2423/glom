'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { randomUUID, randomBytes } = require('node:crypto')
const { Vault, challenge, safeCode, openDirect, forProfile } = require('../app/core.cjs')

test('WhatsApp follows the first system proxy rule without forwarding credentials', () => {
  const { whatsappProxy } = require('../app/core.cjs')
  assert.deepEqual(whatsappProxy('DIRECT; PROXY localhost:8080'), {})
  assert.deepEqual(whatsappProxy('PROXY 127.0.0.1:10809; DIRECT'), {
    HTTPS_PROXY: 'http://127.0.0.1:10809',
  })
  assert.deepEqual(whatsappProxy('SOCKS5 [::1]:9050'), { HTTPS_PROXY: 'socks5://[::1]:9050' })
  assert.throws(() => whatsappProxy('PROXY user:password@localhost:80'), /WA_PROXY/)
  assert.throws(() => whatsappProxy('PROXY localhost:65536'), /WA_PROXY/)
})

function temp(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pv-core-'))
  t.after(() => fs.rmSync(root, { force: true, recursive: true, maxRetries: 4 }))
  return root
}

// A scoped stand-in for Electron safeStorage, with no access to the OS keychain.
function memoryStorage() {
  const values = new Map()
  return {
    isEncryptionAvailable: () => true,
    encryptString(value) {
      const ref = randomUUID()
      values.set(ref, value)
      return Buffer.from(ref)
    },
    decryptString(token) {
      const plaintext = values.get(token.toString())
      if (!plaintext) throw Error('NOT_OUR_VAULT')
      return plaintext
    },
  }
}

test('Vault restores distinct profiles, rejects malformed Telegram config and fails closed on corrupt data', (t) => {
  const root = temp(t)
  assert.throws(() => new Vault(root, { isEncryptionAvailable: () => false }), /STORAGE_UNAVAILABLE/)
  const storage = memoryStorage()
  const vault = new Vault(root, storage)
  const first = vault.add({ source: 'MAX' })
  const second = vault.add({ source: 'MAX' })
  assert.notEqual(first.slot, second.slot)
  assert.notEqual(first.key, second.key)
  assert.equal(Buffer.from(first.key, 'base64').length, 32)
  assert.throws(() => vault.add({ source: 'Telegram', apiId: 1, apiHash: 'invalid' }), /TELEGRAM_CONFIG/)
  assert.equal(vault.data.profiles.length, 2)
  vault.add({ source: 'Telegram', apiId: 42, apiHash: 'a'.repeat(32) })
  assert.deepEqual(new Vault(root, storage).data, vault.data)
  const disk = fs.readFileSync(vault.file)
  assert.equal(disk.includes(first.key), false)
  assert.equal(disk.includes('a'.repeat(32)), false)
  assert.throws(() => new Vault(root, memoryStorage()), /NOT_OUR_VAULT/)
  assert.deepEqual(fs.readFileSync(vault.file), disk)
  fs.writeFileSync(vault.file, Buffer.from('broken'))
  assert.throws(() => new Vault(root, storage))
  assert.equal(fs.readFileSync(vault.file, 'utf8'), 'broken')
})

test('Verified vault upgrade survives failed sealing, retries once and preserves every secret', (t) => {
  const root = temp(t)
  const storage = memoryStorage()
  const vault = new Vault(root, storage)
  for (const source of ['MAX', 'WhatsApp', 'Telegram'])
    vault.add({ source, apiId: 1, apiHash: 'a'.repeat(32) })
  delete vault.data.glomVault
  vault.data.unknown = 'keep'
  vault.save()
  const before = fs.readFileSync(vault.file)
  const bad = { ...storage, encryptString: () => storage.encryptString('{}') }
  assert.deepEqual(new Vault(root, bad).data, vault.data)
  assert.deepEqual(fs.readFileSync(vault.file), before)
  let reads = 0
  const interrupted = { ...storage, decryptString(bytes) {
    if (++reads === 3) throw Error('simulated failure after rename')
    return storage.decryptString(bytes)
  } }
  assert.deepEqual(new Vault(root, interrupted).data, vault.data)
  assert.equal(reads, 3)
  assert.deepEqual(fs.readFileSync(vault.file), before)
  const expected = { ...vault.data, glomVault: 1 }
  assert.deepEqual(new Vault(root, storage).data, expected)
  const after = fs.readFileSync(vault.file)
  assert.notDeepEqual(after, before)
  assert.deepEqual(new Vault(root, storage).data, expected)
  assert.deepEqual(fs.readFileSync(vault.file), after)
  assert.deepEqual(fs.readdirSync(root), ['accounts.v1'])
})

test('Vault preview cache rejects tampering, filename swaps and cross-account reuse', (t) => {
  const vault = new Vault(temp(t), memoryStorage())
  const p = vault.add({ source: 'WhatsApp' })
  const q = vault.add({ source: 'WhatsApp' })
  const a = 'avatar:a',
    b = 'avatar:b'
  assert.equal(vault.cache(p, a, 'example-image'), 'example-image')
  assert.equal(vault.cache(p, a), 'example-image')
  assert.equal(vault.cache(q, a), undefined)
  const file = path.join(vault.cacheDir(p), fs.readdirSync(vault.cacheDir(p))[0])
  const data = fs.readFileSync(file)
  assert.equal(data.includes('example-image'), false)
  vault.cache(p, b, 'other')
  const other = fs.readdirSync(vault.cacheDir(p)).find((n) => n !== path.basename(file))
  fs.copyFileSync(file, path.join(vault.cacheDir(p), other))
  assert.equal(vault.cache(p, b), undefined)
  data[data.length - 1] ^= 1
  fs.writeFileSync(file, data)
  assert.equal(vault.cache(p, a), undefined)
  vault.cache(q, a, 'separate')
  vault.clear(p)
  assert.equal(vault.cache(q, a), 'separate')
})

test('Only profile-specific chats, safe error codes and official MAX verification links pass', () => {
  const p = { slot: randomUUID(), source: 'MAX' }
  forProfile(p, JSON.stringify(['MAX', p.slot, '1']))
  for (const key of [
    JSON.stringify(['MAX', randomUUID(), '1']),
    JSON.stringify(['WhatsApp', p.slot, '1']),
    '[]',
    '{}',
    'null',
  ]) {
    assert.throws(() => forProfile(p, key), /INVALID_CHAT/)
  }
  assert.equal(safeCode(Error('TIMEOUT')), 'TIMEOUT')
  assert.equal(safeCode(Error('bad: synthetic detail')), 'OPERATION_FAILED')
  const link = 'https://id.vk.ru/not_robot_captcha?domain=web.max.ru&session_token=example'
  assert.equal(new URL(challenge(link)).searchParams.get('origin'), 'https://id.vk.ru')
  for (const url of [
    link + '&session_token=b',
    link + '&origin=https://example.com',
    link + '#oops',
    link.replace('id.vk.ru', 'id.vk.ru.example.com'),
    link.replace('web.max.ru', 'example.com'),
  ]) {
    assert.throws(() => challenge(url), /MAX_VERIFY_URL/)
  }
})

test(
  'Direct helper opens and closes two independent empty profiles over multiplexed IPC',
  { skip: !process.env.PV_DIRECT_BIN, timeout: 20000 },
  async (t) => {
    const dir = temp(t)
    for (const source of ['MAX', 'WhatsApp']) {
      const slot = randomUUID()
      const key = randomBytes(32)
      const open = () => openDirect({ dir, slot, source, key, exe: process.env.PV_DIRECT_BIN })
      const client = await open()
      try {
        const [chats, states, first] = await Promise.all([
          client.call('chats'),
          client.call('status'),
          client.call('changes', { since: '', waitMs: 0 }),
        ])
        assert.deepEqual(chats, [])
        assert.equal(states[0].source, source)
        assert.equal(Boolean(states[0].connected), false)
        assert.ok(first.cursor)
        const wait = client.call('changes', { since: first.cursor, waitMs: 20 })
        assert.deepEqual(await client.call('chats'), [])
        assert.equal((await wait).changed, false)
      } finally {
        await Promise.all([client.close(), client.close()])
      }
      await assert.rejects(client.call('status'), /CLOSED/)
      const restored = await open()
      try {
        assert.deepEqual(await restored.call('chats'), [])
      } finally {
        await restored.close()
      }
      key.fill(0)
    }
  }
)

test('Interrupted MCP revocation disables old token without losing other accounts on restart', (t) => {
  const root = temp(t)
  const storage = memoryStorage()
  const v = new Vault(root, storage)
  const user = v.add({ source: 'MAX' })
  const old = randomBytes(32).toString('base64')
  v.saveAgents({ token: old, auto: true, directSend: true })
  assert.equal(new Vault(root, storage).data.agents.token, old)
  const encrypt = storage.encryptString
  storage.encryptString = () => {
    throw Error('offline')
  }
  assert.throws(() => v.saveAgents({ auto: false, directSend: false }), /STORAGE_ERROR/)
  assert.equal(v.data.agents.token, undefined)
  storage.encryptString = encrypt
  const restored = new Vault(root, storage)
  assert.equal(restored.data.profiles[0].slot, user.slot)
  assert.deepEqual(restored.data.agents, {})
  assert.ok(restored.interrupted)
  restored.saveAgents({ token: 'new-fixture', auto: false })
  const clean = new Vault(root, storage)
  assert.equal(clean.interrupted, false)
  assert.deepEqual(clean.data.agents, { token: 'new-fixture', auto: false })
})
