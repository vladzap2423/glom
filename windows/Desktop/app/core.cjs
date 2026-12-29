'use strict'
const fs = require('node:fs'),
  path = require('node:path'),
  crypto = require('node:crypto')
const { spawn } = require('node:child_process')
const { createInterface } = require('node:readline')
const COLORS = ['#1482ef', '#9362da', '#14b897', '#ed8657', '#d7518a', '#607bcf', '#b98d25', '#4b9eb2']
const defaults = {
  updateMinutes: 5,
  theme: 'system',
  accent: '#c1fa45',
  density: 'normal',
  chatWidth: 'min',
  favoriteRows: 3,
  wallpaper: 'orbit',
  wallIntensity: 45,
  outlineGlow: true,
  lowPower: false,
  autoContacts: true,
  incomingColor: 'default',
  outgoingColor: 'default',
  notify: true,
  preview: true,
  sound: true,
  tray: true,
  startup: false,
  automatic: true,
  cacheDays: 30,
  cacheLimit: 256,
  language: 'ru',
  autoRead: true,
  autoPhoto: true,
  enter: true,
  scale: 100,
}
const hash = (v) => crypto.createHash('sha256').update(v).digest('hex')
const atomic = (file, data, verify) => {
  const tmp = file + '.' + crypto.randomUUID() + '.tmp'
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 })
  try {
    fs.writeFileSync(tmp, data, { mode: 0o600, flag: 'wx', flush: true })
    if (verify) verify(fs.readFileSync(tmp))
    fs.renameSync(tmp, file)
  } finally {
    fs.rmSync(tmp, { force: true })
  }
}
function check(flag, code = 'INVALID_INPUT') {
  if (!flag) throw Error(code)
}
function safeCode(err) {
  return /^[A-Z][A-Z_0-9]{0,63}$/.test(err?.message) ? err.message : 'OPERATION_FAILED'
}
class Vault {
  constructor(root, storage) {
    check(storage.isEncryptionAvailable(), 'STORAGE_UNAVAILABLE')
    this.root = root
    this.file = path.join(root, 'accounts.v1')
    this.storage = storage
    this.pending = path.join(root, 'mcp.pending')
    if (fs.existsSync(this.file)) {
      // Fail closed on a copied/corrupt vault. Never create a fresh key over it.
      const encrypted = fs.readFileSync(this.file)
      this.data = JSON.parse(storage.decryptString(encrypted))
      check(this.data.v === 1 && Array.isArray(this.data.profiles), 'STORAGE_ERROR')
      if (!Object.hasOwn(this.data, 'glomVault') && !fs.existsSync(this.pending)) {
        this.migrate(encrypted)
      } else if (this.data.glomVault === 1) this.discardRollback()
    } else this.data = { v: 1, glomVault: 1, profiles: [], settings: {}, agents: {} }
    this.data.settings = { ...defaults, ...this.data.settings }
    delete this.data.settings.updateMode
    this.interrupted = fs.existsSync(this.pending)
    if (this.interrupted) this.data.agents = {}
  }
  migrate(original) {
    // Keep v1 readable by 0.9.46/47. Re-seal the vault using Windows safeStorage,
    // never regenerate the keys used by Direct, TDLib, history or media.
    const next = { ...this.data, glomVault: 1 }
    const plain = JSON.stringify(next)
    const backup = this.file + '.glom-rollback'
    let replaced = false
    try {
      const sealed = this.storage.encryptString(plain)
      atomic(backup, original, (bytes) => check(bytes.equals(original), 'STORAGE_ERROR'))
      atomic(this.file, sealed, (bytes) => {
        check(this.storage.decryptString(bytes) === plain, 'STORAGE_ERROR')
        check(fs.readFileSync(this.file).equals(original), 'STORAGE_CHANGED')
      })
      replaced = true
      check(this.storage.decryptString(fs.readFileSync(this.file)) === plain, 'STORAGE_ERROR')
      this.data = next
    } catch {
      if (replaced) fs.renameSync(backup, this.file)
      // A locked file or full disk should not prevent reading a valid old profile.
      if (!fs.readFileSync(this.file).equals(original)) throw Error('STORAGE_CHANGED')
    }
    this.discardRollback()
  }
  discardRollback() {
    // Never auto-restore an older copy after logout or token revocation.
    try { fs.unlinkSync(this.file + '.glom-rollback') } catch {}
  }
  saveAgents(next) {
    // A crash or failed DPAPI write must not revive the previous client's
    // credentials on restart. Never put tokens in the marker itself.
    try {
      atomic(this.pending, Buffer.from('pending'))
      Object.assign(this.data.agents, next)
      if (!next.token) delete this.data.agents.token
      this.save()
      fs.unlinkSync(this.pending)
      this.interrupted = false
    } catch {
      this.interrupted = true
      for (const key of Object.keys(this.data.agents)) delete this.data.agents[key]
      try {
        this.save()
      } catch {}
      throw Error('STORAGE_ERROR')
    }
  }
  save() {
    atomic(this.file, this.storage.encryptString(JSON.stringify(this.data)))
  }
  add({ source, name, apiId, apiHash }) {
    check(['MAX', 'WhatsApp', 'Telegram'].includes(source))
    const p = {
      slot: crypto.randomUUID(),
      key: crypto.randomBytes(32).toString('base64'),
      source,
      name:
        String(name || source)
          .trim()
          .slice(0, 48) || source,
      phone: '',
      chats: {},
      ready: false,
    }
    if (source === 'Telegram') {
      check(
        Number.isInteger(+apiId) && +apiId > 0 && +apiId < 2147483648 && /^[a-f0-9]{32}$/i.test(apiHash),
        'TELEGRAM_CONFIG'
      )
      p.apiId = +apiId
      p.apiHash = apiHash
    }
    const colors = this.data.profiles.map((x) => x.color)
    const base = { MAX: COLORS[0], WhatsApp: '#20b969', Telegram: '#289cd9' }[source]
    p.color = [base, ...COLORS].find((x) => !colors.includes(x)) || base
    this.data.profiles.push(p)
    this.save()
    return p
  }
  cacheDir(p) {
    return path.join(this.root, 'previews', p.slot)
  }
  cache(p, id, value) {
    const filename = path.join(this.cacheDir(p), hash(id))
    const key = crypto.createHmac('sha256', Buffer.from(p.key, 'base64')).update('preview/v1').digest()
    try {
      if (value === undefined) {
        const data = fs.readFileSync(filename)
        const decipher = crypto.createDecipheriv('aes-256-gcm', key, data.subarray(0, 12))
        decipher.setAAD(Buffer.from(id))
        decipher.setAuthTag(data.subarray(12, 28))
        return JSON.parse(Buffer.concat([decipher.update(data.subarray(28)), decipher.final()]))
      }
      const iv = crypto.randomBytes(12),
        cipher = crypto.createCipheriv('aes-256-gcm', key, iv)
      cipher.setAAD(Buffer.from(id))
      const b = Buffer.concat([cipher.update(JSON.stringify(value)), cipher.final()])
      atomic(filename, Buffer.concat([iv, cipher.getAuthTag(), b]))
      return value
    } catch {
      return undefined
    } finally {
      key.fill(0)
    }
  }
  clear(p) {
    fs.rmSync(this.cacheDir(p), { force: true, recursive: true })
  }
}
// Direct uses Go's HTTP transport, which doesn't read Windows proxy settings.
function whatsappProxy(rules = 'DIRECT') {
  const first = rules.split(';')[0].trim()
  if (first === 'DIRECT') return {}
  const match = /^(PROXY|HTTPS|SOCKS5) ([a-z0-9._-]+|\[[a-f0-9:]+\]):(\d{1,5})$/i.exec(first)
  check(match && +match[3] > 0 && +match[3] <= 65535, 'WA_PROXY')
  const scheme = { PROXY: 'http', HTTPS: 'https', SOCKS5: 'socks5' }[match[1].toUpperCase()]
  return { HTTPS_PROXY: `${scheme}://${match[2]}:${match[3]}` }
}
async function openDirect({ exe, dir, slot, source, key, proxyRules }) {
  const proxy = source === 'WhatsApp' ? whatsappProxy(proxyRules) : {}
  const child = spawn(exe, [], {
    stdio: ['pipe', 'pipe', 'ignore'],
    windowsHide: true,
    cwd: path.dirname(exe),
    env: {
      ...proxy,
      ...Object.fromEntries(
        [
          'SystemRoot',
          'WINDIR',
          'TEMP',
          'TMP',
          'PATH',
          'HOME',
          'USERPROFILE',
          'LOCALAPPDATA',
          'LANG',
          'TZ',
        ]
          .filter((k) => process.env[k])
          .map((k) => [k, process.env[k]])
      ),
    },
  })
  const pending = new Map()
  let seq = 0,
    dead = false,
    closing
  const stop = () => {
    dead = true
    for (const x of pending.values()) {
      clearTimeout(x.timer)
      x.reject(Error('CLOSED'))
    }
    pending.clear()
    if (child.exitCode === null && !child.killed) child.kill()
  }
  child.once('error', stop)
  child.once('exit', stop)
  child.stdin.on('error', stop)
  child.stdout.on('error', stop)
  createInterface({ input: child.stdout }).on('line', (line) => {
    let res
    try {
      res = JSON.parse(line)
    } catch {
      return stop()
    }
    const x = pending.get(res.rid)
    if (!x) return stop()
    pending.delete(res.rid)
    clearTimeout(x.timer)
    if (res.error) x.reject(Error(res.error))
    else x.resolve(res.result)
  })
  function exchange(data) {
    return new Promise((resolve, reject) => {
      check(!dead, 'CLOSED')
      check(pending.size < 64, 'BUSY')
      const rid = ++seq
      const raw = JSON.stringify({ ...data, rid }) + '\n'
      check(Buffer.byteLength(raw) < 36 * 1024 * 1024, 'TOO_LARGE')
      pending.set(rid, { resolve, reject, timer: setTimeout(stop, data.op === 'close' ? 6000 : 120000) })
      child.stdin.write(raw)
    })
  }
  child.stdin.write(key)
  try {
    await exchange({ op: 'open', dir, source, slot })
  } catch (err) {
    stop()
    throw err
  }
  return {
    call: (op, input = {}) => (closing ? Promise.reject(Error('CLOSED')) : exchange({ op, input })),
    close: () =>
      (closing ??= exchange({ op: 'close' })
        .catch(() => {})
        .finally(stop)),
  }
}
function visible(p, rows) {
  return rows.flatMap((chat) => {
    const pref = p.chats[chat.key] || {}
    if (pref.until && (chat.lastTime || 0) <= pref.until) return []
    return [{ ...chat, slot: p.slot, pref }]
  })
}
function challenge(link) {
  check(
    typeof link === 'string' &&
      link.length <= 16384 &&
      /^https:\/\/id\.vk\.(ru|com)\/not_robot_captcha\?[^#\s]+$/i.test(link),
    'MAX_VERIFY_URL'
  )
  const url = new URL(link),
    q = url.searchParams
  const unique = (k) => q.getAll(k).length === 1
  check(
    url.pathname === '/not_robot_captcha' &&
      unique('domain') &&
      q.get('domain') === 'web.max.ru' &&
      unique('session_token') &&
      q.get('session_token') &&
      (!q.has('origin') || (unique('origin') && q.get('origin') === url.origin)),
    'MAX_VERIFY_URL'
  )
  for (const [k, v] of Object.entries({
    origin: url.origin,
    variant: 'block',
    scheme: 'light',
    autofocus: '1',
  }))
    if (!q.has(k)) link += '&' + k + '=' + encodeURIComponent(v)
  return link
}
function forProfile(p, key) {
  let x
  try {
    x = JSON.parse(key)
  } catch {}
  check(
    Array.isArray(x) &&
      x.length === 3 &&
      x[0] === p.source &&
      x[1] === p.slot &&
      typeof x[2] === 'string',
    'INVALID_CHAT'
  )
}
module.exports = {
  whatsappProxy,
  openDirect,
  Vault,
  visible,
  check,
  safeCode,
  challenge,
  forProfile,
  COLORS,
  defaults,
  hash,
}
