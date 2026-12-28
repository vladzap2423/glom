const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.3',
  revision: 'ed2e99f',
  sha256: '53bdc5f618cb560eca0597574f586e129d6c30b0c0ba31da413557dcaacdb61b',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'pingvela-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
