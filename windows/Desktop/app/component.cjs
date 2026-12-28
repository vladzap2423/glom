const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.5',
  revision: '920424e',
  sha256: '8cd970ac984c8f02fe9df0b740c7e28d86a3b4a08ed6635357fb34012c665300',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'glom-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
