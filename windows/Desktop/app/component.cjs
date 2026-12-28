const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.2',
  revision: '0fe5a52',
  sha256: '78c9dcadd3ba6977dc10a709eddc88e124853b60834f4ec460ad5d7c1de81544',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'pingvela-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
