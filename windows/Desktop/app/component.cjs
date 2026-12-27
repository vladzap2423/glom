const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
// The version identifies the exact Direct binary built from mobile/ at this revision.
const core = {
  version: '1.0.1',
  revision: '03e8522',
  sha256: 'f73679eec5662b7d3021243f78bf772ec1b86752dcf73a14635c0aee7ba57a74',
}
function verifyCore(dir) {
  const bytes = fs.readFileSync(path.join(dir, 'pingvela-direct.exe'))
  if (createHash('sha256').update(bytes).digest('hex') !== core.sha256) throw Error('CORE_MISMATCH')
  return core
}
module.exports = { core, verifyCore }
