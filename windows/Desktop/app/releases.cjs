'use strict'
const fs = require('node:fs/promises')
const path = require('node:path')
const { newer, verify, validSignature } = require('./update.cjs')
const repo = 'vladzap2423/pingvela-releases'
const latest = 'https://api.github.com/repos/' + repo + '/releases/latest'
const maxBytes = 1024 ** 3

function candidate(data, current) {
  if (data.draft || data.prerelease || !/^v[0-9]+\.[0-9]+\.[0-9]+$/.test(data.tag_name)) return null
  const version = data.tag_name.slice(1)
  if (!newer(version, current)) return null
  const name = 'PingVela-' + version + '-Setup-x64.exe'
  const base = 'https://github.com/' + repo + '/releases/download/v' + version + '/' + name
  function size(suffix, limit) {
    const item = data.assets.find((a) => a.name === name + suffix && a.state === 'uploaded')
    if (!item || !Number.isSafeInteger(item.size) || item.size <= 0 || item.size > limit)
      throw Error('UPDATE_INVALID')
    return item.size
  }
  const item = { version, name, base }
  if (data.assets.some((a) => a.name === name)) {
    item.bytes = size('', maxBytes)
    item.meta = size('.json', 4096)
  }
  const patch = 'PingVela-' + current + '-to-' + version + '-Delta-x64.exe'
  const asset = (n) => data.assets.find((a) => a.name === n && a.state === 'uploaded')?.size
  const bytes = asset(patch),
    meta = asset(patch + '.json')
  if (
    Number.isSafeInteger(bytes) &&
    bytes > 0 &&
    bytes < (item.bytes || maxBytes) &&
    Number.isSafeInteger(meta) &&
    meta > 0 &&
    meta <= 4096
  )
    item.patch = {
      name: patch,
      base: base.slice(0, -name.length) + patch,
      bytes,
      meta,
      version,
      from: current,
    }
  return item.bytes || item.patch ? item : null
}
async function read(fetch, url, limit, consume, timeout = 30000) {
  const response = await fetch(url, {
    credentials: 'omit',
    cache: 'no-store',
    signal: AbortSignal.timeout(timeout),
  })
  if (response.status !== 200) throw Error('UPDATE_NETWORK')
  let total = 0
  const chunks = []
  for await (const chunk of response.body) {
    total += chunk.length
    if (total > limit) throw Error('UPDATE_INVALID')
    if (consume) await consume(chunk, total)
    else chunks.push(chunk)
  }
  if (consume) {
    if (total !== limit) throw Error('UPDATE_INVALID')
  } else return JSON.parse(Buffer.concat(chunks).toString('utf8'))
}
async function checkRelease(fetch, current, fullOnly = false) {
  const data = await read(fetch, latest, 1024 ** 2)
  let item = candidate(data, current)
  // Missed a delta-only release? Find the newest signed step from this version.
  if (
    !item &&
    !data.draft &&
    !data.prerelease &&
    /^v[0-9.]+$/.test(data.tag_name) &&
    newer(data.tag_name.slice(1), current)
  ) {
    const list = await read(fetch, latest.replace('/latest', '?per_page=30'), 4 * 1024 ** 2)
    for (const entry of list) {
      const step = candidate(entry, current)
      if (step && (!item || newer(step.version, item.version))) item = step
    }
    if (!item) throw Error('UPDATE_NO_BASE')
  }
  if (!item) return null
  let full = null
  if (item.bytes) {
    const info = await read(fetch, item.base + '.json', item.meta)
    if (!validSignature(info, true) || info.version !== item.version) throw Error('UPDATE_INVALID')
    full = { ...item, info }
  }
  if (!fullOnly && item.patch) {
    try {
      const meta = await read(fetch, item.patch.base + '.json', item.patch.meta)
      if (meta.version === item.version && validSignature(meta, true, current))
        return { ...item.patch, info: meta, full }
    } catch {
      /* A full signed installer is still available. */
    }
  }
  if (!full) throw Error(fullOnly ? 'UPDATE_NO_BASE' : 'UPDATE_INVALID')
  return full
}
async function download(fetch, item, current, root, progress) {
  await fs.mkdir(root, { recursive: true })
  const dir = await fs.mkdtemp(path.join(root, 'pv-'))
  const dest = path.join(dir, item.name)
  try {
    const stream = await fs.open(dest, 'wx')
    try {
      let last = -1
      await read(
        fetch,
        item.base,
        item.bytes,
        async (chunk, total) => {
          await stream.writeFile(chunk)
          const pct = Math.floor((100 * total) / item.bytes)
          if (pct !== last) progress((last = pct))
        },
        30 * 60000
      )
    } finally {
      await stream.close()
    }
    await fs.writeFile(dest + '.json', JSON.stringify(item.info), { flag: 'wx' })
    const verified = await verify(dest, current, true, item.from).catch(() => {
      throw Error('UPDATE_INVALID')
    })
    if (verified.version !== item.version) throw Error('UPDATE_INVALID')
    return dest
  } catch (e) {
    await fs.rm(dir, { recursive: true, force: true })
    throw e
  }
}
async function downloadBest(fetch, item, current, root, progress, fallback) {
  try {
    return await download(fetch, item, current, root, progress)
  } catch (e) {
    if (!item.full) throw e
    fallback(item.full)
    return download(fetch, item.full, current, root, progress)
  }
}
async function clean(root) {
  for (const d of await fs.readdir(root, { withFileTypes: true }).catch(() => [])) {
    if (!d.isDirectory() || !/^pv-[a-zA-Z0-9]{6}$/.test(d.name)) continue
    const dir = path.join(root, d.name)
    for (const name of await fs.readdir(dir)) {
      if (/^PingVela-[0-9.]+-(?:Setup|to-[0-9.]+-Delta)-x64\.exe(\.json)?$/.test(name))
        await fs.unlink(path.join(dir, name)).catch(() => {})
    }
    await fs.rmdir(dir).catch(() => {})
  }
}
// A marker is written only after download and verification. Never trust a saved path.
async function remember(root, item, file) {
  const dir = path.basename(path.dirname(file))
  const data = JSON.stringify({ name: path.basename(file), dir })
  await fs.writeFile(path.join(root, 'ready.tmp'), data, { flag: 'wx' })
  await fs.rename(path.join(root, 'ready.tmp'), path.join(root, 'ready.json'))
}
async function resume(root, current) {
  try {
    const { name, dir } = JSON.parse(await fs.readFile(path.join(root, 'ready.json'), 'utf8'))
    if (
      !/^pv-[a-zA-Z0-9]{6}$/.test(dir) ||
      !/^PingVela-[0-9.]+-(?:Setup|to-[0-9.]+-Delta)-x64\.exe$/.test(name)
    )
      return
    const folder = path.join(root, dir)
    if (!(await fs.lstat(folder)).isDirectory()) return
    const file = path.join(folder, name)
    const from = name.includes('-Delta-') ? current : undefined
    const { version } = await verify(file, current, true, from)
    return { file, item: { name, version, from, bytes: (await fs.stat(file)).size } }
  } catch {
    return null
  }
}
async function forget(root) {
  for (const f of ['ready.json', 'ready.tmp']) await fs.unlink(path.join(root, f)).catch(() => {})
}
module.exports = { remember, resume, forget, candidate, checkRelease, download, downloadBest, clean }
