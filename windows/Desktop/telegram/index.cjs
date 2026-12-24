'use strict'
const { fork } = require('node:child_process')
const path = require('node:path')
const fs = require('node:fs/promises')

async function openTelegram({ resources, directory, slot, key, apiId, apiHash }) {
  if (!Buffer.isBuffer(key) || key.length !== 32 || !path.isAbsolute(directory) ||
      !path.isAbsolute(resources) || !/^[a-zA-Z0-9_-]{1,80}$/.test(slot) ||
      !Number.isInteger(apiId) || apiId < 1 || apiId > 2147483647 ||
      !/^[a-f0-9]{32}$/i.test(apiHash)) throw Error('TELEGRAM_CONFIG')
  const databaseKey = Buffer.from(key)
  let child
  try {
    await fs.mkdir(directory, { recursive: true, mode: 0o700 })
    const env = {}
    for (const name of ['SystemRoot', 'WINDIR', 'TEMP', 'TMP', 'LANG']) {
      if (process.env[name]) env[name] = process.env[name]
    }
    child = fork(path.join(resources, 'worker.cjs'), [], {
      cwd: resources, execPath: process.platform === 'win32' ? path.join(resources, 'node.exe') : process.execPath,
      execArgv: [], env, windowsHide: true, silent: true, serialization: 'json'
    })
  } catch {
    databaseKey.fill(0)
    throw Error('TELEGRAM_UNAVAILABLE')
  }
  child.stdout.resume()
  child.stderr.resume()
  let sequence = 0
  let closing, closed = false
  const pending = new Map()
  function stop() {
    closed = true
    for (const request of pending.values()) request.reject(Error('CLOSED'))
    pending.clear()
  }
  child.once('error', stop)
  child.once('exit', stop)
  child.once('disconnect', stop)
  child.on('message', ({ id, result, error }) => {
    const request = pending.get(id)
    if (!request) return
    pending.delete(id)
    if (error) request.reject(Error(/^[A-Z][A-Z_0-9]{0,63}$/.test(error) ? error : 'PROVIDER_ERROR'))
    else request.resolve(result)
  })
  function request(op, input) {
    if (closed || !child.connected) return Promise.reject(Error('CLOSED'))
    if (pending.size >= 100 && op !== 'close') return Promise.reject(Error('BUSY'))
    return new Promise((resolve, reject) => {
      const id = ++sequence
      pending.set(id, { resolve, reject })
      try {
        child.send({ id, op, input }, err => { if (err) stop() })
      } catch {
        pending.delete(id)
        reject(Error('INVALID_INPUT'))
      }
    })
  }
  async function shutdown() {
    if (child.exitCode != null || child.signalCode != null) return
    const exited = new Promise(resolve => child.once('exit', resolve))
    const timeout = setTimeout(() => child.kill(), 10000)
    try {
      await request('close', {}).catch(() => {})
      await exited
    } finally { clearTimeout(timeout) }
  }
  function close() { return closing ??= shutdown() }
  async function call(op, input = {}) {
    if (closing || closed) throw Error('CLOSED')
    if (op === 'open' || op === 'close') throw Error('UNSUPPORTED')
    return request(op, input)
  }
  const startup = setTimeout(() => child.kill(), 30000)
  try {
    await request('open', { slot, directory, apiId, apiHash, key: databaseKey.toString('base64') })
    return { call, close }
  } catch (error) {
    await close()
    throw error
  } finally {
    clearTimeout(startup)
    databaseKey.fill(0)
  }
}

module.exports = { openTelegram }
