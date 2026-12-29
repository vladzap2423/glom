const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')
const crypto = require('node:crypto')
const updates = require('../app/update.cjs')
const releases = require('../app/releases.cjs')
test('GitHub stable, signed Windows only, exact length, reject tampering and rollback', async (t) => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-update-'))
  t.after(() => fs.rm(dir, { recursive: true, force: true }))
  const keys = crypto.generateKeyPairSync('ed25519')
  const src = await fs.readFile(require.resolve('../app/update.cjs'), 'utf8')
  const pem = (k) => k.export({ format: 'pem', type: 'spki' }).trim()
  await fs.writeFile(
    path.join(dir, 'update.cjs'),
    src.replace(pem(updates.releaseKey), pem(keys.publicKey))
  )
  await fs.copyFile(require.resolve('../app/releases.cjs'), path.join(dir, 'releases.cjs'))
  const r = require(path.join(dir, 'releases.cjs'))
  const name = 'Glom-0.10.0-Setup-x64.exe',
    current = '0.9.32'
  const bytes = Buffer.from('fixture')
  const payload = updates.payload('0.10.0', crypto.createHash('sha256').update(bytes).digest('hex'))
  const meta = JSON.stringify({
    ...JSON.parse(payload),
    signature: crypto.sign(null, payload, keys.privateKey).toString('base64'),
  })
  const data = {
    tag_name: 'v0.10.0',
    assets: [
      { name, size: bytes.length, state: 'uploaded' },
      { name: name + '.json', size: meta.length, state: 'uploaded' },
    ],
  }
  let file = bytes
  const fetch = async (url) =>
    new Response(url.endsWith('/latest') ? JSON.stringify(data) : url.endsWith('.json') ? meta : file)
  for (const flag of ['draft', 'prerelease'])
    assert.equal(r.candidate({ ...data, [flag]: true }, current), null)
  for (const v of ['0.10.0', '1.0.0']) assert.equal(await r.checkRelease(fetch, v), null)
  await assert.rejects(releases.checkRelease(fetch, current))
  const item = await r.checkRelease(fetch, current)
  const dest = await r.download(fetch, item, current, dir, () => {})
  assert.deepEqual(await fs.readFile(dest), bytes)
  await r.clean(dir)
  await assert.rejects(fs.access(dest))
  const patch = 'Glom-' + current + '-to-0.10.0-Delta-x64.exe'
  const delta = Buffer.from('diff')
  const msg = updates.payload('0.10.0', crypto.createHash('sha256').update(delta).digest('hex'), current)
  const signed = JSON.stringify({
    ...JSON.parse(msg),
    signature: crypto.sign(null, msg, keys.privateKey).toString('base64'),
  })
  const only = {
    tag_name: data.tag_name,
    assets: [
      { name: patch, size: delta.length, state: 'uploaded' },
      { name: patch + '.json', size: signed.length, state: 'uploaded' },
    ],
  }
  let latest = only
  let body = delta
  const get = async (url) => {
    if (url.endsWith('/latest')) return new Response(JSON.stringify(latest))
    if (url.includes('?per_page=')) return new Response(JSON.stringify([latest, only]))
    if (url.endsWith(patch + '.json')) return new Response(signed)
    if (url.endsWith(patch)) return new Response(body)
    return fetch(url)
  }
  const picked = await r.checkRelease(get, current)
  assert.equal(picked.from, current)
  assert.equal(picked.full, null)
  await assert.rejects(r.checkRelease(get, '0.9.33'), /UPDATE_NO_BASE/)
  const ready = await r.downloadBest(
    get,
    picked,
    current,
    dir,
    () => {},
    () => assert.fail()
  )
  assert.deepEqual(await fs.readFile(ready), delta)
  await fs.writeFile(path.join(dir, 'ready.json'), '{}')
  await r.clean(dir)
  await assert.rejects(fs.access(path.join(dir, 'ready.json')))
  await assert.rejects(fs.access(ready))
  latest = { tag_name: 'v0.10.1', assets: [] }
  assert.equal((await r.checkRelease(get, current)).version, '0.10.0')
  body = Buffer.from('fake')
  await assert.rejects(
    r.downloadBest(
      get,
      picked,
      current,
      dir,
      () => {},
      () => assert.fail()
    ),
    /UPDATE_INVALID/
  )
  latest = { tag_name: data.tag_name, assets: [...only.assets, ...data.assets] }
  const both = await r.checkRelease(get, current)
  let fallback = false
  const big = await r.downloadBest(
    get,
    both,
    current,
    dir,
    () => {},
    () => {
      fallback = true
    }
  )
  assert.ok(fallback)
  assert.deepEqual(await fs.readFile(big), bytes)
  for (file of ['altered', 'short', 'too long'])
    await assert.rejects(r.download(fetch, item, current, dir, () => {}))
})

test('Ten missed releases still select one direct update for each base', () => {
  const version = '0.9.44'
  const assets = []
  const data = { tag_name: 'v' + version, assets }
  for (let i = 34; i < 44; i++) {
    const name = 'Glom-0.9.' + i + '-to-' + version + '-Delta-x64.exe'
    assets.push(
      { name, size: 1000 + i, state: 'uploaded' },
      { name: name + '.json', size: 255, state: 'uploaded' }
    )
  }
  for (let i = 34; i < 44; i++) {
    const current = '0.9.' + i
    const item = releases.candidate(data, current)
    assert.equal(item.patch.from, current)
    assert.equal(item.patch.version, version)
    assert.equal(item.patch.bytes, 1000 + i)
  }
  assert.equal(releases.candidate(data, version), null)
})

test('Release checks respect all intervals and replace the old timer', (t) => {
  t.mock.timers.enable({ apis: ['setInterval'] })
  let calls = 0
  const schedule = releases.scheduleChecks(() => calls++)
  for (const minutes of [5, 30, 60, 240, 1440]) {
    schedule.reset(minutes)
    const start = calls
    t.mock.timers.tick(minutes * 60000 - 1)
    assert.equal(calls, start)
    t.mock.timers.tick(1)
    assert.equal(calls, start + 1)
  }
  schedule.stop()
  t.mock.timers.tick(1440 * 60000)
  assert.equal(calls, 5)
})
test('Cleanup removes only staged packages, never profiles, unknown files or junction targets', async (t) => {
  const base = await fs.mkdtemp(path.join(os.tmpdir(), 'glom-clean-'))
  t.after(() => fs.rm(base, { recursive: true, force: true }))
  const root = path.join(base, 'updates')
  const dir = await releases.stagingDir(root)
  const local = path.join(base, 'local')
  await fs.mkdir(local)
  const old = 'PingVela-0.9.46-Setup-x64.exe'
  const keep = [path.join(base, 'accounts.v1'), path.join(local, 'history.db'),
    path.join(local, old), path.join(dir, 'notes.txt'), path.join(dir, 'history.db'), path.join(root, old)]
  for (const file of keep) await fs.writeFile(file, 'unchanged')
  const link = path.join(root, 'pv-ABC123')
  await fs.symlink(local, link, 'junction')
  for (const name of [old, old + '.json', 'offline.exe', 'offline.exe.json', 'Glom-0.9.52-to-0.9.53-Delta-x64.exe'])
    await fs.writeFile(path.join(dir, name), 'partial')
  await releases.clean(root)
  await releases.clean(root)
  assert.deepEqual((await fs.readdir(dir)).sort(), ['history.db', 'notes.txt'])
  for (const file of keep) assert.equal(await fs.readFile(file, 'utf8'), 'unchanged')
  await fs.unlink(link)
})
test('Locked installer retries without touching next download', async (t) => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'glom-retry-'))
  t.after(() => fs.rm(root, { recursive: true, force: true }))
  const dir = await releases.stagingDir(root)
  const file = path.join(dir, 'Glom-0.9.53-to-0.9.54-Delta-x64.exe')
  await fs.writeFile(file, 'old')
  const unlink = fs.unlink
  t.mock.method(fs, 'unlink', async (target) => {
    if (target === file) throw Object.assign(Error('locked'), { code: 'EBUSY' })
    return unlink(target)
  }, { times: 1 })
  await releases.clean(root)
  await fs.access(file)
  const active = path.join(await releases.stagingDir(root), path.basename(file))
  await fs.writeFile(active, 'new')
  for (let i = 0; i < 60 && await fs.stat(dir).catch(() => null); i++)
    await new Promise(resolve => setTimeout(resolve, 100))
  await assert.rejects(fs.access(dir), { code: 'ENOENT' })
  assert.equal(await fs.readFile(active, 'utf8'), 'new')
})
