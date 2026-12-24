'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { stage, cleanup } = require('../tools/installed.cjs')

test('Development launcher rejects missing or unrelated installs without touching the source', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pv-dev-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const out = path.join(root, 'out')
  assert.throws(() => stage(root, out), /app\.asar/)
  fs.writeFileSync(path.join(root, 'app.asar'), 'unknown')
  assert.throws(() => stage(root, out), /SHA-256/)
  assert.deepEqual(fs.readdirSync(root), ['app.asar'])
})

test('Installed runtime uses only verified binaries and repository scripts', (t) => {
  const source = process.env.PV_INSTALLED_RESOURCES
  if (!source) return t.skip('Requires the original Windows 0.9.27 release')
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pv-dev-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const folder = stage(source, root)
  assert.equal(fs.existsSync(path.join(folder, 'app.asar')), false)
  for (const script of ['telegram/transport.cjs', 'telegram/worker.cjs', 'agents/stdio.cjs']) {
    assert.deepEqual(
      fs.readFileSync(path.join(folder, script)),
      fs.readFileSync(path.resolve(__dirname, '..', script))
    )
  }
  cleanup(folder)
  assert.deepEqual(fs.readdirSync(root), [])
})
