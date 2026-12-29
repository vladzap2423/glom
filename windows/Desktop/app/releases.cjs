'use strict'
const fs = require('node:fs/promises')
const path = require('node:path')
const { newer, verify, validSignature } = require('./update.cjs')
const repo = 'vladzap2423/glom-releases'
const latest = 'https://api.github.com/repos/' + repo + '/releases/latest'
const maxBytes = 1024 ** 3

function candidate(data, current) {
  if (data.draft || data.prerelease || !/^v[0-9]+\.[0-9]+\.[0-9]+$/.test(data.tag_name)) return null
  const version = data.tag_name.slice(1)
  if (!newer(version, current)) return null
  const name = 'Glom-' + version + '-Setup-x64.exe'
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
  const patch = 'Glom-' + current + '-to-' + version + '-Delta-x64.exe'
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
  const dir = await stagingDir(root)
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
    await cleanStage(root, dir).catch(() => {})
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
async function stagingDir(root) {
  await fs.mkdir(root, { recursive: true })
  if (!(await fs.lstat(root)).isDirectory()) throw Error('UPDATE_INVALID')
  return fs.mkdtemp(path.join(root, 'pv-'))
}

// Never recurse into an update folder or follow a junction into profile data.
const packageFile = /^(?:(?:Glom|PingVela)-\d+\.\d+\.\d+-(?:Setup|to-\d+\.\d+\.\d+-Delta)-x64|offline)\.exe(?:\.json)?$/i
const retryDelays = [3000, 15000, 60000]
async function cleanStage(root, dir, attempt = 0) {
  if (!(await fs.lstat(root)).isDirectory() || !(await fs.lstat(dir)).isDirectory()) return
  let retry = false
  for (const file of await fs.readdir(dir, { withFileTypes: true })) {
    if (!file.isFile() || !packageFile.test(file.name)) continue
    try {
      await fs.unlink(path.join(dir, file.name))
    } catch (e) {
      if (e.code !== 'ENOENT') retry = true
    }
  }
  if (!retry) await fs.rmdir(dir).catch(() => {})
  // Only retry this old directory. A new download may already be running.
  else if (attempt < retryDelays.length) {
    setTimeout(() => cleanStage(root, dir, attempt + 1).catch(() => {}), retryDelays[attempt]).unref()
  }
}
async function clean(root) {
  if (!(await fs.lstat(root).catch(() => null))?.isDirectory()) return
  for (const name of ['ready.json', 'ready.tmp']) {
    const file = path.join(root, name)
    if ((await fs.lstat(file).catch(() => null))?.isFile()) await fs.unlink(file).catch(() => {})
  }
  for (const d of await fs.readdir(root, { withFileTypes: true })) {
    if (d.isDirectory() && /^pv-[a-zA-Z0-9]{6}$/.test(d.name))
      await cleanStage(root, path.join(root, d.name)).catch(() => {})
  }
}
const intervals = [5, 30, 60, 240, 1440]
function scheduleChecks(check) {
  let timer
  function stop() {
    clearInterval(timer)
    timer = undefined
  }
  function reset(minutes) {
    stop()
    timer = setInterval(check, (intervals.includes(minutes) ? minutes : 5) * 60000)
    timer.unref()
  }
  return { reset, stop }
}
module.exports = { intervals, scheduleChecks, candidate, checkRelease, download, downloadBest, stagingDir, clean }
