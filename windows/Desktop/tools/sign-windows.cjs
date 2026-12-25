const fs = require('node:fs'),
  crypto = require('node:crypto')
const [file, version, from] = process.argv.slice(2)
const u = require('../app/update.cjs')
const key = crypto.createPrivateKey({
  key: Buffer.from(fs.readFileSync(0, 'utf8').trim(), 'base64'),
  format: 'der',
  type: 'pkcs8',
})
;(async () => {
  const payload = u.payload(version, await u.digest(file), from)
  const data = { ...JSON.parse(payload), signature: crypto.sign(null, payload, key).toString('base64') }
  if (!u.validSignature(data, true, from)) throw Error('Wrong signing key')
  fs.writeFileSync(file + '.json', JSON.stringify(data) + '\n', { flag: 'wx' })
  await u.verify(file, from || '0.0.0', true, from)
})()
