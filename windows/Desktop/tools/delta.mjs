import fs from 'node:fs'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { installer } from './installer.mjs'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
const root = fileURLToPath(new URL('../', import.meta.url))
const [from, version, base, target] = process.argv.slice(2)
const { newer } = (await import('../app/update.cjs')).default
if (!newer(version, from)) throw Error('version')
const dir = path.resolve(target)
const tmp = fs.mkdtempSync(path.join(root, 'out/delta-'))
const patch = path.join(tmp, 'blocks.bin')
const helper = path.join(tmp, 'apply.exe')
const output = path.resolve(root, '../../releases/PingVela-' + from + '-to-' + version + '-Delta-x64.exe')
const list = fs
  .readdirSync(dir, { recursive: true })
  .filter((n) => fs.lstatSync(path.join(dir, n)).isFile())
const fd = fs.openSync(patch, 'wx')
const write = (b) => fs.writeFileSync(fd, b)
const header = Buffer.alloc(8)
header.write('PVD1')
header.writeUInt32LE(list.length, 4)
write(header)
let total = 0,
  changed = 0
for (const n of list) {
  const file = path.join(base, n)
  const old = fs.existsSync(file) ? fs.openSync(file, 'r') : null
  const next = fs.readFileSync(path.join(dir, n))
  const name = Buffer.from(n.split(path.sep).join('/'))
  const h = Buffer.alloc(38)
  h.writeUInt16LE(name.length)
  h.writeUInt32LE(next.length, 2)
  createHash('sha256').update(next).digest().copy(h, 6)
  write(h)
  write(name)
  const buf = Buffer.alloc(65536)
  for (let i = 0; i < next.length; i += 65536) {
    const b = next.subarray(i, i + 65536)
    const same =
      old !== null &&
      fs.readSync(old, buf, 0, b.length, i) === b.length &&
      b.equals(buf.subarray(0, b.length))
    write(Buffer.from([same ? 0 : 1]))
    total += b.length
    if (!same) {
      write(b)
      changed += b.length
    }
  }
  if (old !== null) fs.closeSync(old)
}
fs.closeSync(fd)
console.log({ total, changed, patch })
execFileSync(
  'go',
  ['build', '-trimpath', '-ldflags=-s -w -H=windowsgui', '-o', helper, 'tools/delta/main.go'],
  { cwd: root, env: { ...process.env, GOOS: 'windows', GOARCH: 'amd64', CGO_ENABLED: '0' } }
)
const check = path.join(tmp, 'check')
fs.mkdirSync(check)
execFileSync(helper, [path.resolve(base), check, patch])
for (const n of list) {
  const hash = (p) =>
    createHash('sha256')
      .update(fs.readFileSync(path.join(p, n)))
      .digest('hex')
  if (hash(check) !== hash(dir)) throw Error(n)
}
await installer({
  dir,
  version,
  output,
  icon: path.resolve(root, 'out/PingVela.ico'),
  delta: { from, helper, patch },
})
// Only remove the scratch directory created by this invocation, never an old build.
if (path.dirname(tmp) === path.join(root, 'out') && /^delta-[a-zA-Z0-9]{6}$/.test(path.basename(tmp)))
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 4 })
console.log(output, fs.statSync(output).size)
