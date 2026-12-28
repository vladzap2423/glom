const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.4',
  revision: '0b5d691',
  sha256: '4c6aaf0a63dc380bc937e620990c13bca8f6b98b3f934c2a517c25faae90f07c',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'glom-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
