'use strict'
const fs = require('node:fs/promises')
const path = require('node:path')
const day = 86400000
// Only hashed application cache entries. Never traverse arbitrary profile
// directories, Telegram managed files, offline restores or pending uploads.
async function cacheUsage(vault, mode = 'report', now = Date.now()) {
  const { settings, profiles } = vault.data
  const result = { previews: 0, media: 0, removed: 0 }
  const entries = []
  const safeDir = async (dir) => (await fs.lstat(dir).catch(() => null))?.isDirectory()
  for (const p of profiles) {
    if (!/^[a-z0-9-]+$/i.test(p.slot)) continue
    for (const kind of ['previews', 'media']) {
      const base = path.join(vault.root, kind === 'media' ? 'local' : 'previews')
      const slot = path.join(base, p.slot)
      if (!(await safeDir(base)) || !(await safeDir(slot))) continue
      const dir = kind === 'media' ? path.join(slot, 'media') : slot
      if (
        kind === 'media' &&
        (p.source === 'Telegram' ||
          !(await safeDir(dir)) ||
          (await fs
            .lstat(path.join(slot, '.restored'))
            .catch((e) => (e.code === 'ENOENT' ? null : true))))
      )
        continue
      for (const name of await fs.readdir(dir).catch(() => [])) {
        if (!/^[a-f0-9]{64}$/.test(name)) continue
        const file = path.join(dir, name),
          stat = await fs.lstat(file).catch(() => null)
        if (!stat?.isFile()) continue
        result[kind] += stat.size
        entries.push({ kind, file, size: stat.size, time: stat.mtimeMs })
      }
    }
  }
  if (mode === 'report') return result
  const limit = (settings.cacheLimit || 256) * 1048576
  for (const e of entries.sort((a, b) => a.time - b.time)) {
    const days = e.kind === 'media' ? Math.min(settings.cacheDays || 7, 7) : (settings.cacheDays ?? 30)
    if (
      mode !== 'clear' &&
      !(days && now - e.time >= days * day) &&
      result.previews + result.media <= limit
    )
      continue
    try {
      const current = await fs.lstat(e.file)
      if (!current.isFile() || current.mtimeMs !== e.time || current.size !== e.size) continue
      await fs.unlink(e.file)
      result[e.kind] -= e.size
      result.removed += e.size
    } catch {}
  }
  return result
}
module.exports = { cacheUsage }
