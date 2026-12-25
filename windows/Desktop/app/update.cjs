'use strict'

const fs = require('node:fs/promises')
const path = require('node:path')
const { createHash, createPublicKey, verify: verifySignature } = require('node:crypto')

const publisher = createPublicKey(`-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAIrR3WTtnJONKn8SABY1oxCXh3mmMpWGRHsW9NDeOLhw=
-----END PUBLIC KEY-----`)
const releaseKey = createPublicKey(`-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA0w7sOtXmsfPDAE/JcONrAo3mvPl2h+Enz0tl9uhy/fQ=
-----END PUBLIC KEY-----`)
const product = 'PingVela-Windows-x64'
const invalid = () => new Error('Не удалось проверить подлинность обновления PingVela.')

function versionParts(version) {
  if (typeof version !== 'string' || !/^(?:0|[1-9]\d{0,4})(?:\.(?:0|[1-9]\d{0,4})){2}$/.test(version))
    throw invalid()
  const parts = version.split('.').map(Number)
  if (parts.some((value) => value > 65535)) throw invalid()
  return parts
}

function payload(version, sha256, from) {
  versionParts(version)
  if (typeof sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(sha256)) throw invalid()
  if (from !== undefined) {
    if (!newer(version, from)) throw invalid()
    return Buffer.from(JSON.stringify({ product: product + '-delta', from, version, sha256 }))
  }
  return Buffer.from(JSON.stringify({ product, version, sha256 }))
}

async function digest(file) {
  if (
    !path.isAbsolute(file) ||
    path.extname(file).toLowerCase() !== '.exe' ||
    !(await fs.lstat(file)).isFile()
  )
    throw invalid()
  const handle = await fs.open(file, 'r')
  try {
    const hash = createHash('sha256')
    for await (const chunk of handle.createReadStream({ autoClose: false })) hash.update(chunk)
    return hash.digest('hex')
  } finally {
    await handle.close()
  }
}

function newer(version, currentVersion) {
  const current = versionParts(currentVersion),
    next = versionParts(version)
  const different = next.findIndex((value, i) => value !== current[i])
  return different >= 0 && next[different] > current[different]
}
function validSignature(data, online = false, from) {
  const { version, sha256, signature } = data
  return (
    data.product === (from === undefined ? product : product + '-delta') &&
    data.from === from &&
    Object.keys(data).length === (from === undefined ? 4 : 5) &&
    typeof signature === 'string' &&
    /^[A-Za-z0-9+/]{85}[AQgw]==$/.test(signature) &&
    (online ? [releaseKey] : [publisher, releaseKey]).some((key) =>
      verifySignature(null, payload(version, sha256, from), key, Buffer.from(signature, 'base64'))
    )
  )
}
async function verify(file, currentVersion, online = false, from) {
  try {
    const meta = file + '.json'
    const stat = await fs.lstat(meta)
    if (!stat.isFile() || stat.size > 4096) throw invalid()
    const data = JSON.parse(await fs.readFile(meta, 'utf8'))
    if (!validSignature(data, online, from) || (await digest(file)) !== data.sha256) throw invalid()
    if (newer(data.version, currentVersion)) return { version: data.version }
  } catch {
    throw invalid()
  }
  throw new Error('Выберите более новую версию PingVela.')
}

module.exports = { verify, digest, payload, publisher, releaseKey, newer, validSignature }
