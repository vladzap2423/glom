'use strict'
const path = require('node:path')
const fs = require('node:fs')

// Move the entire profile before Chromium starts, including its encryption metadata.
module.exports = function profilePath(root, packaged) {
  const suffix = packaged ? '' : '-dev'
  const current = path.join(root, 'Glom' + suffix)
  const legacy = path.join(root, 'PingVela' + suffix)
  const hasVault = (dir) => {
    const file = path.join(dir, 'accounts.v1')
    if (fs.existsSync(file)) return true
    if (fs.existsSync(file + '.glom-rollback')) throw Error('STORAGE_MISSING')
    return false
  }
  if (hasVault(current)) return current
  if (!hasVault(legacy)) {
    // Never initialise a replacement vault over orphaned account databases.
    if (packaged) {
      for (const dir of [current, legacy]) {
        const local = path.join(dir, 'local')
        if (fs.existsSync(local) && fs.readdirSync(local).length) throw Error('STORAGE_MISSING')
      }
    }
    return current
  }
  if (packaged) {
    try {
      const source = fs.lstatSync(legacy)
      if (source.isDirectory() && !source.isSymbolicLink()) {
        if (fs.existsSync(current)) {
          const target = fs.lstatSync(current)
          if (!target.isDirectory() || target.isSymbolicLink() || fs.readdirSync(current).length)
            return legacy
          fs.rmdirSync(current)
        }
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
