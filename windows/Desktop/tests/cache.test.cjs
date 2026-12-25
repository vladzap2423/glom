const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')
const { cacheUsage } = require('../app/cache.cjs')
test('Cache maintenance respects age, quota, restored archives, and unrelated files', async (t) => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-caches-'))
  t.after(() => fs.rm(root, { recursive: true, force: true, maxRetries: 5 }))
  const vault = {
    root,
    data: { profiles: [{ slot: 'a' }, { slot: 'b' }], settings: { cacheDays: 30, cacheLimit: 64 } },
  }
  async function file(name, age) {
    const full = path.join(root, name)
    await fs.mkdir(path.dirname(full), { recursive: true })
    await fs.writeFile(full, 'test')
    const time = new Date(Date.now() - age * 86400000)
    await fs.utimes(full, time, time)
    return full
  }
  const hash = 'a'.repeat(64)
  const kept = [
    await file('local/a/messages.db', 50),
    await file('local/a/media/unknown', 50),
    await file('local/b/.restored', 20),
    await file('local/b/media/' + hash, 90),
    await file('accounts.v1', 20),
  ]
  await file('local/a/media/' + hash, 8)
  await file('previews/a/' + hash, 10)
  assert.deepEqual(await cacheUsage(vault), { media: 4, previews: 4, removed: 0 })
  assert.deepEqual(await cacheUsage(vault, 'auto'), { media: 0, previews: 4, removed: 4 })
  vault.data.settings.cacheLimit = 5 / 1048576
  await file('local/a/media/' + hash, 1)
  assert.deepEqual(await cacheUsage(vault, 'auto'), { media: 4, previews: 0, removed: 4 })
  assert.equal((await cacheUsage(vault, 'clear')).removed, 4)
  for (const name of kept) assert.equal(await fs.readFile(name, 'utf8'), 'test')
})
