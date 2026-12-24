'use strict'

const fs = require('node:fs/promises')
const path = require('node:path')
const { createHash, createPublicKey, verify: verifySignature } = require('node:crypto')

const publisher = createPublicKey(`-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAIrR3WTtnJONKn8SABY1oxCXh3mmMpWGRHsW9NDeOLhw=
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

function payload(version, sha256) {
  versionParts(version)
  if (typeof sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(sha256)) throw invalid()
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

async function verify(file, currentVersion) {
  try {
    const meta = file + '.json'
    const stat = await fs.lstat(meta)
    if (!stat.isFile() || stat.size > 4096) throw invalid()
    const data = JSON.parse(await fs.readFile(meta, 'utf8'))
    const { version, sha256, signature } = data
    if (
      data.product !== product ||
      Object.keys(data).length !== 4 ||
      typeof signature !== 'string' ||
      !/^[A-Za-z0-9+/]{85}[AQgw]==$/.test(signature)
    )
      throw invalid()
    if (!verifySignature(null, payload(version, sha256), publisher, Buffer.from(signature, 'base64')))
      throw invalid()
    if ((await digest(file)) !== sha256) throw invalid()
    const current = versionParts(currentVersion)
    const next = versionParts(version)
    const different = next.findIndex((value, i) => value !== current[i])
    if (different >= 0 && next[different] > current[different]) return { version }
  } catch {
    throw invalid()
  }
  throw new Error('Выберите более новую версию PingVela.')
}

module.exports = { verify, digest, payload, publisher }
