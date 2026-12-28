'use strict'
const path = require('node:path')
const fs = require('node:fs')

// Keep existing profiles in place. Chromium encryption metadata belongs with the vault.
module.exports = function profilePath(root, packaged) {
  const suffix = packaged ? '' : '-dev'
  const current = path.join(root, 'Glom' + suffix)
  const legacy = path.join(root, 'PingVela' + suffix)
  const hasVault = (dir) => fs.existsSync(path.join(dir, 'accounts.v1'))
  return !hasVault(current) && hasVault(legacy) ? legacy : current
}
