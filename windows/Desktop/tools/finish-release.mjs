import fs from 'node:fs/promises'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { createReadStream } from 'node:fs'
import { fileURLToPath } from 'node:url'
import update from '../app/update.cjs'
import component from '../app/component.cjs'
const root = fileURLToPath(new URL('../', import.meta.url)),
  out = path.join(root, 'out')
const releases = path.resolve(root, '../../releases')
const json = async (file) => JSON.parse(await fs.readFile(file, 'utf8'))
const { version } = await json(path.join(root, 'package.json'))
const index = path.join(root, 'tools/delta-bases.json')
const bases = await json(index)
const notes = (await json(path.join(root, 'tools/release-notes.json')))[version]
if (!notes?.length) throw Error('Missing release notes')
const target = await fs.realpath(process.argv[2])
const ids = Object.keys(bases).filter((v) => update.newer(version, v))
for (const v of ids) {
  const exe = path.join(releases, 'PingVela-' + v + '-to-' + version + '-Delta-x64.exe')
  if ((await update.verify(exe, v, true, v)).version !== version) throw Error('Wrong delta')
}
const core = component.verifyCore(path.join(target, 'resources'))
async function manifest(dir) {
  if (!(await fs.lstat(dir)).isDirectory()) throw Error('Invalid base')
  const hash = createHash('sha256')
  for (const name of (await fs.readdir(dir, { recursive: true })).sort()) {
    const file = path.join(dir, name),
      s = await fs.lstat(file)
    if (s.isDirectory()) continue
    if (!s.isFile()) throw Error('Unexpected base entry')
    hash.update(JSON.stringify([name, s.size]))
    for await (const chunk of createReadStream(file)) hash.update(chunk)
  }
  return hash.digest('hex')
}
const folder = 'windows-clean-' + version.replaceAll('.', '')
const dest = path.join(out, folder)
const expected = await manifest(target)
try {
  await fs.stat(dest)
} catch (e) {
  if (e.code !== 'ENOENT') throw e
  await fs.cp(target, dest, { recursive: true, force: false, errorOnExist: true })
}
if ((await manifest(dest)) !== expected) throw Error('Base verification failed')
await fs.writeFile(dest + '.sha256', expected)
bases[version] = folder
const sorted = Object.keys(bases).sort((a, b) => a.localeCompare(b, 'en', { numeric: true }))
const retired = sorted.slice(0, -5)
const kept = Object.fromEntries(sorted.slice(-5).map((v) => [v, bases[v]]))
const body = [
  'Windows x64 · PingVela Core ' + core.version + ' (' + core.revision + ')',
  'Прямое обновление с ' + ids.join(', ') + '.',
  '',
  ...notes.map((n) => '- ' + n),
].join('\n')
await fs.writeFile(path.join(releases, 'PingVela-' + version + '.md'), body)
await fs.writeFile(index + '.tmp', JSON.stringify(kept, null, 2) + '\n')
await fs.rename(index + '.tmp', index)
// Only prune builds generated here, unchanged since their checksums were recorded.
for (const v of retired) {
  const name = bases[v]
  if (!/^windows-clean-[0-9]+$/.test(name) || Object.values(kept).includes(name)) continue
  const dir = path.join(out, name)
  const digest = await fs.readFile(dir + '.sha256', 'utf8').catch(() => null)
  if (digest && digest === (await manifest(dir))) {
    await fs.rm(dir, { recursive: true })
    await fs.unlink(dir + '.sha256')
  }
}
for (const f of await fs.readdir(out, { withFileTypes: true })) {
  if (
    !f.isFile() ||
    !/^((dev-stderr|live[0-9]+|go[0-9]+)\.log|unit[0-9]+\.txt|packaged\.png)$/.test(f.name)
  )
    continue
  const file = path.join(out, f.name)
  if (Date.now() - (await fs.stat(file)).mtimeMs > 7 * 86400000) await fs.unlink(file)
}
console.log('Verified', version, ids.length, 'signed deltas')
