'use strict'
const path = require('node:path')
const fs = require('node:fs')

// Move the entire profile before Chromium starts, including its encryption metadata.
module.exports = function profilePath(root, packaged) {
  const suffix = packaged ? '' : '-dev'
  const current = path.join(root, 'Glom' + suffix)
  const legacy = path.join(root, 'PingVela' + suffix)
  const hasVault = (dir) => fs.existsSync(path.join(dir, 'accounts.v1'))
  if (hasVault(current) || !hasVault(legacy)) return current
  if (packaged && !fs.existsSync(current)) {
    try {
      const source = fs.lstatSync(legacy)
      if (source.isDirectory() && !source.isSymbolicLink()) {
        fs.renameSync(legacy, current)
        return current
      }
    } catch {
      // Another launch may have moved the profile, or Windows may still lock it.
      if (hasVault(current)) return current
    }
  }
  return legacy
}
