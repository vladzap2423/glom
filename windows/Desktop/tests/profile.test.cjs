const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const profilePath = require('../app/profile.cjs')

test('Glom reuses existing vault paths and keeps dev separate without moving data', (t) => {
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
