const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.6',
  revision: '2ccd787',
  sha256: '4e4df5195f335236487c26465a64e09aca922085d1c9a60d33a251492cadddf7',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'glom-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
