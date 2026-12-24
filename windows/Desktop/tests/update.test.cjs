'use strict'

const assert = require('node:assert/strict')
const { test } = require('node:test')
const { generateKeyPairSync } = require('node:crypto')
const fs = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const release = require('../app/update.cjs')

// Keep tests independent of all release signing credentials.
async function fixture(t) {
  const tmp = await fs.mkdtemp(path.join(os.tmpdir(), 'pv-обновление '))
  t.after(() => fs.rm(tmp, { recursive: true, force: true }))
  const keys = generateKeyPairSync('ed25519')
  const dir = path.join(tmp, 'Library/Application Support/PingVela-build')
  const key = path.join(dir, 'windows-setup-ed25519.pem')
  const file = path.join(tmp, 'Установщик 1.exe')
  await fs.mkdir(dir, { recursive: true, mode: 0o700 })
  await fs.mkdir(path.join(tmp, 'app'))
  await fs.mkdir(path.join(tmp, 'tools'))
  await fs.writeFile(key, keys.privateKey.export({ format: 'pem', type: 'pkcs8' }), { mode: 0o600 })
  const app = path.join(tmp, 'app/update.cjs')
  const tool = path.join(tmp, 'tools/sign.mjs')
  const moduleSource = await fs.readFile(require.resolve('../app/update.cjs'), 'utf8')
  const publicKey = keys.publicKey.export({ format: 'pem', type: 'spki' }).trim()
  await fs.writeFile(
    app,
    moduleSource.replace(release.publisher.export({ format: 'pem', type: 'spki' }).trim(), publicKey)
  )
  const signer = await fs.readFile(require.resolve('../tools/sign.mjs'), 'utf8')
  await fs.writeFile(tool, signer.replace('homedir(),', JSON.stringify(tmp) + ','))
  await fs.writeFile(file, 'MZ test fixture')
  return { file, key, verify: require(app).verify, sign: (await import(pathToFileURL(tool))).sign }
}

test(
  'Accept a newer offline update, reject rollback and foreign publisher',
  { skip: process.platform === 'win32' },
  async (t) => {
    const { file, key, sign, verify } = await fixture(t)
    await sign({ file, version: '0.10.0' })
    assert.deepEqual(await verify(file, '0.9.25'), { version: '0.10.0' })
    await assert.rejects(verify(file, '0.10.0'), /более новую/)
    await assert.rejects(verify(file, '1.0.0'), /более новую/)
    await assert.rejects(release.verify(file, '0.9.25'), /подлинность/)
    await fs.chmod(key, 0o644)
    await assert.rejects(sign({ file, version: '1.0.0' }), /права доступа/)
  }
)

test(
  'Reject edited metadata, edited file, missing signature and invalid version',
  { skip: process.platform === 'win32' },
  async (t) => {
    const { file, sign, verify } = await fixture(t)
    await assert.rejects(verify(file, '0.9.0'), /подлинность/)
    await assert.rejects(sign({ file, version: '01.2.3' }), /подлинность/)
    await sign({ file, version: '1.2.3' })
    const json = file + '.json'
    const original = JSON.parse(await fs.readFile(json, 'utf8'))
    for (const patch of [
      { version: '2.0.1' },
      { product: 'Other' },
      { sha256: '0'.repeat(64) },
      { signature: '' },
    ]) {
      await fs.writeFile(json, JSON.stringify({ ...original, ...patch }))
      await assert.rejects(verify(file, '1.0.0'), /подлинность/)
    }
    await fs.writeFile(json, JSON.stringify(original))
    await fs.appendFile(file, 'changed')
    await assert.rejects(verify(file, '1.0.0'), /подлинность/)
  }
)
