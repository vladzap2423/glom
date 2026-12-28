const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const profilePath = require('../app/profile.cjs')

test('Glom moves the complete profile once, retaining Chromium keys and history', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'glom-move-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const old = path.join(root, 'PingVela')
  const current = path.join(root, 'Glom')
  fs.mkdirSync(path.join(old, 'local'), { recursive: true })
  const files = ['accounts.v1', 'Local State', 'local/history']
  for (const file of files) fs.writeFileSync(path.join(old, file), file)
  assert.equal(profilePath(root, true), current)
  assert.equal(profilePath(root, true), current)
  assert.equal(fs.existsSync(old), false)
  for (const file of files) assert.equal(fs.readFileSync(path.join(current, file), 'utf8'), file)
})

test('Glom avoids merging existing profiles and keeps dev separate', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'glom-profile-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  for (const suffix of ['', '-dev']) {
    const current = path.join(root, 'Glom' + suffix)
    const previous = path.join(root, 'PingVela' + suffix)
    assert.equal(profilePath(root, !suffix), current)
    for (const dir of [previous, current]) fs.mkdirSync(dir)
    const old = path.join(previous, 'accounts.v1')
    fs.writeFileSync(old, 'fixture')
    assert.equal(profilePath(root, !suffix), previous)
    fs.writeFileSync(path.join(current, 'accounts.v1'), 'second')
    assert.equal(profilePath(root, !suffix), current)
    assert.equal(fs.readFileSync(old, 'utf8'), 'fixture')
  }
})
