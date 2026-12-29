const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.7',
  revision: 'bb625db',
  sha256: 'c668cccdab519801baa7f8b76a66151688ab7e6499f303d2365a03ffeefb80c1',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'glom-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
