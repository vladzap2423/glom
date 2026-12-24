'use strict'
// Also used by the Electron main process. No dependencies outside Node built-ins.
const net = require('node:net')
const crypto = require('node:crypto')
const { once } = require('node:events')
function credentials(token) {
  if (typeof token !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(token)) throw Error('MCP_TOKEN')
  const key = Buffer.from(token, 'base64')
  if (key.length !== 32 || key.toString('base64') !== token) throw Error('MCP_TOKEN')
  const label = crypto
    .createHmac('sha256', key)
    .update('io.pingvela.mcp.pipe.v1')
    .digest('hex')
    .slice(0, 32)
  const endpoint = process.platform === 'win32' ? '\\\\.\\pipe\\pingvela-' + label : '/tmp/pv-' + label
  return { key, endpoint }
}

// One request per connection. Each side encrypts its frame with a fresh IV.
// Binding both frames to a fresh server challenge prevents replay of past sends.
function frame(key, challenge, direction, payload) {
  const iv = crypto.randomBytes(12)
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv)
  cipher.setAAD(Buffer.concat([challenge, Buffer.from(direction)]))
  const ciphertext = Buffer.concat([cipher.update(payload), cipher.final()])
  const size = Buffer.alloc(4)
  size.writeUInt32BE(ciphertext.length + 28)
  return Buffer.concat([size, iv, ciphertext, cipher.getAuthTag()])
}

async function read(socket, length) {
  while (true) {
    const bytes = socket.read(length)
    if (bytes) return bytes
    if (socket.destroyed || socket.readableEnded) throw Error('MCP_CLOSED')
    await new Promise((resolve, reject) => {
      function done() {
        socket.off('readable', done)
        socket.off('end', done)
        socket.off('close', done)
        if (socket.destroyed || socket.readableEnded) reject(Error('MCP_CLOSED'))
        else resolve()
      }
      socket.once('readable', done)
      socket.once('end', done)
      socket.once('close', done)
    })
  }
}

async function receive(socket, key, challenge, direction, max) {
  const size = (await read(socket, 4)).readUInt32BE()
  if (size <= 28 || size > max + 28) throw Error('MCP_SIZE')
  const data = await read(socket, size)
  const cipher = crypto.createDecipheriv('aes-256-gcm', key, data.subarray(0, 12))
  cipher.setAAD(Buffer.concat([challenge, Buffer.from(direction)]))
  cipher.setAuthTag(data.subarray(-16))
  return Buffer.concat([cipher.update(data.subarray(12, -16)), cipher.final()])
}

async function request({ endpoint, key }, data) {
  if (data.length > 65536) throw Error('MCP_SIZE')
  const socket = net.createConnection(endpoint)
  socket.on('error', () => socket.destroy())
  const timer = setTimeout(() => socket.destroy(), 30000)
  try {
    await once(socket, 'connect')
    const challenge = await read(socket, 32)
    socket.write(frame(key, challenge, 'request', data))
    return await receive(socket, key, challenge, 'response', 4 * 1024 * 1024)
  } finally {
    clearTimeout(timer)
    socket.destroy()
  }
}

async function run() {
  const auth = credentials(process.env.PINGVELA_MCP_TOKEN)
  delete process.env.PINGVELA_MCP_TOKEN
  let pending = Buffer.alloc(0)
  for await (const chunk of process.stdin) {
    pending = Buffer.concat([pending, chunk])
    let end
    while ((end = pending.indexOf(10)) >= 0) {
      if (end > 65536) throw Error('MCP_SIZE')
      const line = pending.subarray(0, end)
      pending = pending.subarray(end + 1)
      if (!line.length) continue
      let id = null,
        reply
      try {
        const input = JSON.parse(line)
        if (input?.id === undefined && typeof input?.method === 'string') continue
        if (typeof input?.id === 'string' || Number.isSafeInteger(input?.id)) id = input.id
        reply = await request(auth, line)
      } catch {
        reply = JSON.stringify({
          jsonrpc: '2.0',
          id,
          error: {
            code: -32000,
            message: 'Open PingVela and check local MCP access. Do not retry sends automatically.',
          },
        })
      }
      if (!process.stdout.write(reply + '\n')) await once(process.stdout, 'drain')
    }
    if (pending.length > 65536) throw Error('MCP_SIZE')
  }
}

if (require.main === module) {
  process.stdout.on('error', () => process.exit(1))
  run().catch(() => {
    process.exitCode = 1
    process.stdin.destroy()
  })
}

module.exports = { credentials, frame, receive, request }
