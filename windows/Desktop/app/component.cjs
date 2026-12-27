const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.0',
  revision: 'dbe961b',
  sha256: 'db7c978eb059df50f616e5ac3b97630f3997b1cfc58dca03053671d51c8d2248',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'pingvela-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
