// Windows x64 only. Run the signed full installer twice, without shell registration.
import { createHash } from 'node:crypto'
import { createReadStream } from 'node:fs'
async function digest(file) {
  const h = createHash('sha256')
  for await (const chunk of createReadStream(file)) h.update(chunk)
  return h.digest('hex')
}
import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { cp, mkdtemp, readFile, readdir, rename, rm, stat, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { _electron } from 'playwright-core'
import update from '../app/update.cjs'

assert.equal(process.platform, 'win32')
assert.equal(process.arch, 'x64')
const { version } = JSON.parse(await readFile('package.json'))
const setup = path.resolve('../../releases/PingVela-' + version + '-Setup-x64.exe')
const old = path.resolve('out/windows-clean-0938')
const target = path.resolve(process.env.LOCALAPPDATA, 'Programs/PingVela-Installer-Smoke')
const marker = path.join(target, 'smoke-install.txt')
const source = path.resolve('out/windows')
const direct = 'resources/pingvela-direct.exe'
assert.equal((await update.verify(setup, '0.9.38', true)).version, version)
assert.equal(
  await digest(path.join(source, direct)),
  await digest('../../releases/WinDirect/pingvela-direct.exe')
)
await assert.rejects(stat(target), { code: 'ENOENT' })
await stat(path.join(old, 'resources/app.asar'))
const scratch = await mkdtemp(path.resolve('out/qa-'))
const profile = await mkdtemp(path.join(os.tmpdir(), 'pingvela-setup-test-'))
async function install() {
  await promisify(execFile)(setup, ['/S', '/PVSMOKE'], { windowsHide: true, timeout: 240000 })
  assert.equal(await readFile(marker, 'utf8'), version)
  let count = 0
  for (const file of await readdir(source, { recursive: true })) {
    const src = path.join(source, file)
    if (!(await stat(src)).isFile()) continue
    assert.equal(await digest(src), await digest(path.join(target, file)), file)
    count++
  }
  console.log('Verified files including Direct:', count)
}
// Launch the installed ASAR in plain Electron to avoid writing production shell shortcuts.
async function launch(expected, seed = false) {
  const app = await _electron.launch({
    args: ['--user-data-dir=' + profile, path.join(target, 'resources/app.asar')],
    timeout: 20000,
  })
  try {
    const w = await app.firstWindow()
    assert.equal(await app.evaluate(({ app }) => app.getPath('userData')), profile)
    assert.equal(await app.evaluate(({ app }) => app.getVersion()), expected)
    await w.locator('.login').waitFor({ timeout: 10000 })
    if (seed) {
      await w.evaluate(async () => {
        await window.pingvela.invoke('create', { name: 'Fixture', source: 'MAX' })
        await window.pingvela.invoke('setting', { key: 'density', value: 'compact' })
      })
    }
    return await w
      .evaluate(async () => {
        const state = (await window.pingvela.invoke('get')).result
        return (
          state.profiles.length === 1 &&
          state.profiles[0].name === 'Fixture' &&
          !state.profiles[0].ready &&
          state.settings.density === 'compact'
        )
      })
      .then(Boolean)
  } finally {
    await app.close()
  }
}
try {
  await install()
  await launch(version)
  await rename(target, path.join(scratch, 'clean'))
  console.log('PASS clean install')
  await cp(old, target, { recursive: true, force: false, errorOnExist: true })
  await writeFile(marker, '0.9.38')
  assert.ok(await launch('0.9.38', true))
  await install()
  assert.ok(await launch(version))
  await rename(target, path.join(scratch, 'upgraded'))
  console.log('PASS 0.9.38 upgrade, encrypted blank profile and preferences')
} finally {
  await rm(profile, { recursive: true, force: true })
  await rm(scratch, { recursive: true, force: true })
}
