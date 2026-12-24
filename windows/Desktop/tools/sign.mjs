import { createPrivateKey, sign as signBytes, verify } from 'node:crypto'
import { lstat, rename, rm, writeFile, readFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import path from 'node:path'
import update from '../app/update.cjs'

// Provisioned once, outside the source and build trees. A missing key must
// fail the build: creating a replacement would break existing installations.
export async function sign({ file, version }) {
  const dir = path.join(homedir(), 'Library/Application Support/PingVela-build')
  const key = path.join(dir, 'windows-setup-ed25519.pem')
  for (const entry of [dir, key]) {
    const stat = await lstat(entry)
    if (
      stat.uid !== process.getuid() ||
      stat.mode & 0o077 ||
      (entry === dir ? !stat.isDirectory() : !stat.isFile() || stat.nlink !== 1)
    ) {
      throw new Error('Проверьте владельца и права доступа к ключу подписи PingVela.')
    }
  }
  const bytes = await readFile(key)
  let privateKey
  try {
    privateKey = createPrivateKey(bytes)
  } finally {
    bytes.fill(0)
  }
  if (privateKey.asymmetricKeyType !== 'ed25519') throw new Error('Неверный тип ключа PingVela.')
  const content = update.payload(version, await update.digest(file))
  const signature = signBytes(null, content, privateKey)
  if (!verify(null, content, update.publisher, signature))
    throw new Error('Ключ подписи PingVela не совпадает.')
  const json = { ...JSON.parse(content), signature: signature.toString('base64') }
  const tmp = file + '.json.' + process.pid
  await writeFile(tmp, JSON.stringify(json, null, 2) + '\n', { flag: 'wx' })
  try {
    await rename(tmp, file + '.json')
  } finally {
    await rm(tmp, { force: true })
  }
}
