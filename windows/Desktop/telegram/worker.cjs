'use strict'
// A single account per native process. The only protocol channel is fork's private IPC.
const path = require('node:path')
const { createTransport, failure, tdError } = require('./transport.cjs')

function connect() {
  const native = require('./tdl.node')
  native.loadTdjson(path.join(__dirname, process.platform === 'win32' ? 'tdjson.dll' : 'libtdjson.dylib'))
  native.tdnExecute(JSON.stringify({ '@type': 'setLogStream', log_stream: { '@type': 'logStreamEmpty' } }))
  native.tdnExecute(JSON.stringify({ '@type': 'setLogVerbosityLevel', new_verbosity_level: 0 }))
  native.tdnInit(1)
  const client = native.tdnCreateClientId()
  const pending = new Map()
  let sequence = 0
  let closed = false
  let resolveClosed
  const finished = new Promise(resolve => { resolveClosed = resolve })

  function invoke(method, fields = {}) {
    if (closed) return Promise.reject(failure('CLOSED'))
    return new Promise((resolve, reject) => {
      const id = ++sequence
      const timer = setTimeout(() => {
        pending.delete(id)
        reject(failure(['sendMessage', 'forwardMessages'].includes(method) ? 'SEND_UNCONFIRMED' : 'TIMEOUT'))
      }, 60000)
      pending.set(id, { resolve, reject, timer })
      native.tdnSend(client, JSON.stringify({ '@type': method, '@extra': id, ...fields }))
    })
  }
  async function receive(update) {
    native.tdnRef()
    try {
      while (!closed) {
        const raw = await native.tdnReceive()
        if (!raw) continue
        const packet = JSON.parse(raw)
        const id = packet['@extra']
        if (id == null) {
          update(packet)
          closed = packet.authorization_state?.['@type'] === 'authorizationStateClosed'
        } else {
          const request = pending.get(id)
          if (!request) continue
          pending.delete(id)
          clearTimeout(request.timer)
          if (packet['@type'] === 'error') request.reject(tdError(packet))
          else request.resolve(packet)
        }
      }
    } finally {
      native.tdnUnref()
      for (const request of pending.values()) {
        clearTimeout(request.timer)
        request.reject(failure('CLOSED'))
      }
      resolveClosed()
    }
  }
  return { invoke, receive, finished }
}

let telegram, native, closing
function exit() { process.exit(0) }
function shutdown() {
  if (closing) return closing
  closing = (async () => {
    if (!native) return
    await telegram.close().catch(() => {})
    await native.finished
  })()
  return closing
}
process.on('disconnect', () => {
  setTimeout(exit, 8000).unref()
  shutdown().finally(exit)
})
process.on('uncaughtException', exit)
process.on('unhandledRejection', exit)
process.on('message', async ({ id, op, input }) => {
  const response = { id }
  try {
    if (op === 'open' && !native) {
      native = connect()
      telegram = createTransport(native.invoke, input)
      native.receive(telegram.update).catch(exit)
      await telegram.initialize()
      response.result = true
    } else if (op === 'close') {
      await shutdown()
      response.result = true
    } else {
      response.result = await telegram.call(op, input)
    }
  } catch (error) {
    response.error = error?.safeCode || 'TELEGRAM_ERROR'
  }
  if (process.connected) process.send(response, op === 'close' ? exit : () => {})
})
