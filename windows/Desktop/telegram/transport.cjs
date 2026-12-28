'use strict'
const path = require('node:path')
const fs = require('node:fs/promises')
const { createHash, randomUUID } = require('node:crypto')
const { release } = require('node:os')

const type = data => data?.['@type']
const td = (name, args = {}) => ({ '@type': name, ...args })
const formatted = text => td('formattedText', { text, entities: [] })
const failure = safeCode => Object.assign(Error(safeCode), { safeCode })
const source = 'Telegram'
const commands = ['edit', 'deleteMessage', 'pin', 'typing', 'forward', 'sendLocation', 'sendContact']
const maxBytes = 24 * 1024 * 1024

function tdError({ code, message }) {
  // Native errors may contain PII or file paths. Never relay their free text.
  const allowed = ['PHONE_NUMBER_INVALID', 'PHONE_NUMBER_BANNED', 'PHONE_CODE_INVALID',
    'PHONE_CODE_EXPIRED', 'PASSWORD_HASH_INVALID', 'EMAIL_INVALID', 'EMAIL_CODE_INVALID',
    'API_ID_INVALID', 'API_ID_PUBLISHED_FLOOD', 'CHAT_WRITE_FORBIDDEN', 'USER_PRIVACY_RESTRICTED',
    'MESSAGE_NOT_MODIFIED', 'MESSAGE_TOO_LONG', 'USER_IS_BLOCKED', 'USERNAME_NOT_OCCUPIED']
  const error = allowed.includes(message) ? message : ({
    401: 'NOT_AUTHORIZED', 403: 'FORBIDDEN', 404: 'NOT_FOUND', 429: 'RATE_LIMITED',
    500: 'TELEGRAM_SERVER_ERROR', 502: 'OFFLINE'
  })[code] || 'TELEGRAM_ERROR'
  return failure(error)
}
function check(condition, code = 'INVALID_INPUT') {
  if (!condition) throw failure(code)
}
function identifier(raw) {
  const value = Number(raw)
  check(value > 0 && Number.isSafeInteger(value) && String(value) === String(raw))
  return value
}
function body(text, max = 4000) {
  check(typeof text === 'string' && text.trim() && text.length <= max)
  return text
}
function number(phone) {
  const value = String(phone || '').replace(/[()\s-]/g, '')
  check(/^\+?[1-9]\d{6,14}$/.test(value), 'INVALID_PHONE')
  return value.startsWith('+') ? value : '+' + value
}
function loginForm(state) {
  const form = (step, id, label) => ({ step, fields: [{ id, label }] })
  switch (type(state)) {
    case 'authorizationStateReady': return { step: 'ready', wait: false }
    case 'authorizationStateWaitPhoneNumber': return { ...form('phone', 'phone', 'Телефон'), canQr: true }
    case 'authorizationStateWaitCode': return form('code', 'code', 'Код из Telegram')
    case 'authorizationStateWaitEmailAddress': return form('email', 'email', 'Электронная почта')
    case 'authorizationStateWaitEmailCode': return form('emailCode', 'code', 'Код из письма')
    case 'authorizationStateWaitPassword': return form('password', 'password', 'Облачный пароль')
    case 'authorizationStateWaitOtherDeviceConfirmation':
      return { step: 'qr', wait: true, qr: state.link }
    case 'authorizationStateClosed':
    case 'authorizationStateClosing':
    case 'authorizationStateLoggingOut': throw failure('CLOSED')
    default: throw failure('TELEGRAM_AUTH_UNSUPPORTED')
  }
}
function loginAction(step, fields) {
  switch (step) {
    case 'phone':
      if (fields.method === 'qr' || fields.qr === 'true') return ['requestQrCodeAuthentication', { other_user_ids: [] }]
      if (fields.phone) return ['setAuthenticationPhoneNumber', { phone_number: number(fields.phone) }]
      break
    case 'code':
      if (fields.code) return ['checkAuthenticationCode', { code: body(fields.code, 128).trim() }]
      break
    case 'email':
      if (fields.email) return ['setAuthenticationEmailAddress', { email_address: body(fields.email, 254).trim() }]
      break
    case 'emailCode':
      if (fields.code) return ['checkAuthenticationEmailCode', {
        code: td('emailAddressAuthenticationCode', { code: body(fields.code, 128).trim() })
      }]
      break
    case 'password':
      if (fields.password) {
        check(typeof fields.password === 'string' && fields.password.length <= 2048)
        return ['checkAuthenticationPassword', { password: fields.password }]
      }
  }
}

function attachment(content) {
  const media = {
    messagePhoto: ['photo', 'photo', 'photo'],
    messageDocument: ['document', 'document', 'document'],
    messageAudio: ['audio', 'audio', 'audio'],
    messageVoiceNote: ['voice', 'voice_note', 'voice'],
    messageVideo: ['video', 'video', 'video'],
    messageVideoNote: ['video', 'video_note', 'video'],
    messageAnimation: ['animation', 'animation', 'animation'],
    messageSticker: ['sticker', 'sticker', 'sticker']
  }[type(content)]
  if (!media || content.is_secret) return
  const [kind, field, key] = media
  const item = content[field]
  const file = kind === 'photo' ? item?.sizes?.at(-1)?.photo : item?.[key]
  if (!file?.id) return
  return { file, info: { kind, index: 0, name: item.file_name || '', duration: item.duration || 0,
    size: file.size || file.expected_size || null, mimeType: item.mime_type || (kind === 'photo' ? 'image/jpeg' : '') } }
}

function preview(content) {
  if (!content) return ''
  if (type(content) === 'messageCall') {
    const label = content.is_video ? 'Видеозвонок' : 'Аудиозвонок'
    const status = { callDiscardReasonMissed: 'пропущен', callDiscardReasonDeclined: 'отклонён',
      callDiscardReasonBusy: 'занято', callDiscardReasonDisconnected: 'соединение прервано' }[type(content.discard_reason)]
    if (status) return label + ' · ' + status
    const seconds = content.duration
    if (!Number.isInteger(seconds) || seconds <= 0) return label
    const pad = n => String(n).padStart(2, '0')
    const mins = Math.floor(seconds / 60)
    const time = mins >= 60 ? Math.floor(mins / 60) + ':' + pad(mins % 60) : mins
    return label + ' · ' + time + ':' + pad(seconds % 60)
  }
  return content.text?.text || content.caption?.text || content.poll?.question?.text ||
    content.emoji || content.sticker?.emoji || content.document?.file_name ||
    (content.contact && [content.contact.first_name, content.contact.phone_number].join(' · ')) ||
    (content.location && [content.location.latitude, content.location.longitude].join(', ')) ||
    ({ messagePhoto: 'Фото', messageAudio: 'Аудио', messageVideo: 'Видео',
      messageVoiceNote: 'Голосовое сообщение', messageVideoNote: 'Видеосообщение',
      messageAnimation: 'Анимация', messageSticker: 'Стикер' })[type(content)] || ''
}

async function download(invoke, files, file) {
  check(file?.id > 0, 'NOT_FOUND')
  check(Math.max(file.size || 0, file.expected_size || 0) <= maxBytes, 'TOO_LARGE')
  const { local, size } = await invoke('downloadFile', {
    file_id: file.id, priority: 16, offset: 0, limit: maxBytes + 1, synchronous: true
  })
  check(size <= maxBytes, 'TOO_LARGE')
  check(local?.is_downloading_completed && local.path, 'DOWNLOAD_FAILED')
  const name = await fs.realpath(local.path)
  const relative = path.relative(await fs.realpath(files), name)
  check(relative && !relative.startsWith('..') && !path.isAbsolute(relative), 'INVALID_PATH')
  const handle = await fs.open(name, 'r')
  try {
    const stat = await handle.stat()
    check(stat.isFile() && stat.size <= maxBytes, 'TOO_LARGE')
    const bytes = Buffer.alloc(stat.size)
    let offset = 0
    while (offset < stat.size) {
      const { bytesRead } = await handle.read(bytes, offset, stat.size - offset)
      check(bytesRead > 0, 'DOWNLOAD_FAILED')
      offset += bytesRead
    }
    return { base64: bytes.toString('base64') }
  } finally { await handle.close() }
}

function prepare(input) {
  const { name, base64, duration = 0, caption = '', kind = 'document' } = input
  check(typeof name === 'string' && name.length && name.length <= 160 && Buffer.byteLength(name) <= 240 &&
    !/[/\\:<>"|?*\u0000-\u001f]|^[. ]|[. ]$|^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)/i.test(name))
  check(typeof base64 === 'string' && base64.length <= maxBytes / 3 * 4, 'TOO_LARGE')
  const bytes = Buffer.from(base64, 'base64')
  check(bytes.length && bytes.toString('base64') === base64)
  check(Number.isInteger(duration) && duration >= 0 && duration <= 86400)
  check(typeof caption === 'string' && caption.length <= 1024)
  const formats = {
    document: ['Document', 'document'], photo: ['Photo', 'photo'],
    audio: ['Audio', 'audio'], video: ['Video', 'video'], voice: ['VoiceNote', 'voice_note']
  }
  check(Object.hasOwn(formats, kind))
  if (kind === 'voice') {
    const start = 27 + bytes[26]
    check(duration && bytes.toString('ascii', 0, 4) === 'OggS' && bytes[4] === 0 &&
      (bytes[5] & 2) && bytes[26] > 0 && bytes[27] >= 19 && bytes.length >= start + 19 &&
      bytes.toString('ascii', start, start + 8) === 'OpusHead' && bytes[start + 9] === 1)
  }
  if (kind === 'photo') check(bytes.length <= 10 * 1024 * 1024, 'TOO_LARGE')
  const [suffix, field] = formats[kind]
  function content(filename) {
    const media = td('input' + suffix, { [field]: td('inputFileLocal', { path: filename }) })
    if (kind === 'document') media.disable_content_type_detection = true
    if (['video', 'audio', 'voice'].includes(kind)) media.duration = duration
    if (kind === 'voice') media.waveform = ''
    return td('inputMessage' + suffix, { [field]: media, caption: formatted(caption) })
  }
  return { name, bytes, content }
}

function createTransport(invoke, config) {
  const account = config.slot.toLowerCase()
  const chatKey = id => JSON.stringify([source, account, String(id)])
  function chatId(key) {
    let value
    try { value = Number(JSON.parse(key)?.[2]) } catch {}
    check(Number.isSafeInteger(value) && value && key === chatKey(value))
    return value
  }
  const database = path.join(config.directory, 'database')
  const files = path.join(config.directory, 'files')
  const uploads = path.join(config.directory, 'uploads')
  // Keep local-only preferences in TDLib's encrypted per-chat client_data.
  // A Telegram cloud draft would also change the draft on the user's phone.
  const preferences = new Map()
  const pendingChats = new Map()
  let saving = Promise.resolve()
  function local(chat, migrate = true) {
    if (!preferences.has(chat.id)) {
      let data
      try { data = JSON.parse(chat.client_data || '{}') } catch {}
      const old = data?.pingvela
      preferences.set(chat.id, data?.glom || old || {})
      if (migrate && old && typeof old === 'object' && !Array.isArray(old) && !data.glom)
        saveLocal(chat.id, {}).catch(() => {})
    }
    return preferences.get(chat.id)
  }
  function saveLocal(chat_id, patch) {
    const operation = saving.then(async () => {
      const chat = await invoke('getChat', { chat_id })
      const data = JSON.parse(chat.client_data || '{}')
      if (!data || typeof data !== 'object' || Array.isArray(data)) throw Error('STORAGE_ERROR')
      const current = data.glom || data.pingvela || local(chat, false)
      const next = { ...current, ...patch }
      if (JSON.stringify(next) !== JSON.stringify(current) || (data.pingvela && !data.glom)) {
        data.glom = next
        delete data.pingvela
        await invoke('setChatClientData', { chat_id, client_data: JSON.stringify(data) })
        preferences.set(chat_id, next)
        signal()
      }
    })
    saving = operation.catch(() => {})
    return operation
  }
  const locallyRead = new Map()
  const waiters = new Set()
  const sends = new Map()
  const instance = randomUUID()
  let cursor = instance + ':0'
  let revision = 0
  let connection = ''
  let authState
  let closed = false
  let authenticating = false
  let loadingChats
  let fullyLoaded = false

  function signal() {
    cursor = instance + ':' + (++revision)
    for (const resolve of waiters) resolve()
    waiters.clear()
  }
  async function changes({ since, waitMs = 0 }) {
    if (since === cursor && waitMs > 0) {
      await new Promise(resolve => {
        function done() {
          clearTimeout(timer)
          waiters.delete(done)
          resolve()
        }
        const timer = setTimeout(done, Math.min(waitMs, 30000))
        waiters.add(done)
      })
    }
    return { cursor, changed: since !== cursor }
  }

  const contactUsers = new Map()
  function update(packet) {
    if (type(packet) === 'updateUser' && packet.user) {
      const {id,phone_number,usernames,is_self,type:userType}=packet.user
      const previous=contactUsers.get(id)
      contactUsers.set(id,{id,phone_number,usernames,is_self,type:userType})
      if(previous && (previous.phone_number!==phone_number ||
        previous.usernames?.active_usernames?.[0]!==usernames?.active_usernames?.[0])) signal()
    }
    const name = type(packet)
    if (name === 'updateConnectionState') connection = type(packet.state)
    if (name === 'updateAuthorizationState') {
      authState = packet.authorization_state
      if (type(authState) === 'authorizationStateClosed') {
        closed = true
        for (const complete of sends.values()) complete(null)
      }
    }
    if (name === 'updateMessageSendSucceeded' || name === 'updateMessageSendFailed') {
      const key = packet.message.chat_id + ':' + packet.old_message_id
      const complete = sends.get(key)
      if (complete) complete(packet)
      else if (submitting && earlyResults.size < 256) earlyResults.set(key, packet)
    }
    if (name === 'updateChatLastMessage' && locallyRead.get(packet.chat_id) !== packet.last_message?.id) {
      locallyRead.delete(packet.chat_id)
    }
    if (/^update(AuthorizationState|ConnectionState|NewChat|NewMessage|Message|DeleteMessages|Chat(Read|Last|Position|Photo|Title|Draft)|User$)/.test(name)) {
      signal()
    }
  }

  async function initialize() {
    const { apiId, apiHash, key } = config
    config = null
    await fs.mkdir(files, { recursive: true, mode: 0o700 })
    const initial = await invoke('getAuthorizationState')
    check(type(initial) === 'authorizationStateWaitTdlibParameters', 'TELEGRAM_INIT')
    await invoke('setTdlibParameters', {
      database_directory: database, files_directory: files, database_encryption_key: key,
      use_file_database: true, use_chat_info_database: true, use_message_database: true,
      use_secret_chats: false, api_id: apiId, api_hash: apiHash, system_language_code: 'ru',
      device_model: 'Glom Desktop', system_version: 'Windows ' + release(), application_version: '1.0'
    })
    authState = await invoke('getAuthorizationState')
  }
  async function auth({ op = 'state', fields = {} }) {
    if (op === 'forget' || op === 'logout') {
      await invoke('logOut')
      preferences.clear()
      pendingChats.clear()
      return { wait: true }
    }
    let state = await invoke('getAuthorizationState')
    if (['answer', 'begin'].includes(op)) {
      check(!authenticating, 'BUSY')
      authenticating = true
      try {
        const action = loginAction(loginForm(state).step, fields)
        if (action) {
          await invoke(...action)
          state = await invoke('getAuthorizationState')
        }
      } catch (error) {
        return { source, ...loginForm(authState || state), error: error.safeCode || 'TELEGRAM_ERROR' }
      } finally { authenticating = false }
    }
    authState = state
    const form = loginForm(state)
    return { source, ...form, stage: form.step }
  }
  function status() {
    const ready = type(authState) === 'authorizationStateReady'
    const labels = {
      connectionStateReady: 'Подключено', connectionStateUpdating: 'Обновляем чаты…',
      connectionStateWaitingForNetwork: 'Нет связи · ждём сеть'
    }
    const label = ready ? labels[connection] || 'Подключаемся к Telegram…' : 'Требуется вход'
    return [{ source, label, time: null, connected: ready && ['connectionStateReady', 'connectionStateUpdating'].includes(connection) }]
  }

  function chatRecord(chat) {
    const last = chat.last_message
    return { source, account, key: chatKey(chat.id), id: String(chat.id), title: chat.title,
      nickname: local(chat).nickname || null, hasGap: false,
      unread: last && locallyRead.get(chat.id) === last.id ? 0 : chat.unread_count || 0,
      lastId: last ? String(last.id) : null, lastTime: last ? last.date * 1000 : null,
      preview: last ? preview(last.content) : null }
  }
  function loadMore(chat_list, limit) {
    if (fullyLoaded || loadingChats) return
    loadingChats = invoke('loadChats', { chat_list, limit }).then(() => signal(), error => {
      if (error.safeCode === 'NOT_FOUND') fullyLoaded = true
    }).finally(() => { loadingChats = null })
  }
  async function chats(input) {
    if (input.source && input.source !== source) return []
    const offset = input.offset || 0
    check(Number.isSafeInteger(offset) && offset >= 0 && offset <= 100000)
    const take = Math.min(input.take || 100, 250)
    const query = (input.query || '').trim().toLowerCase()
    const chat_list = td('chatListMain')
    const limit = offset + take
    let ids = (await invoke('getChats', { chat_list, limit })).chat_ids
    // getChats is local. loadChats may block offline or return fewer than
    // requested. Its updates wake the service, which asks for the next page.
    if (ids.length < limit && !input.localOnly) loadMore(chat_list, Math.min(100, limit - ids.length))
    if (query) {
      const hits = await invoke('searchChats', { query, limit })
      ids = [...new Set([...hits.chat_ids, ...ids])]
    }
    if (pendingChats.size) {
      for (const id of ids) pendingChats.delete(id)
      ids = [...pendingChats.keys(), ...ids]
    }
    const selected = query || input.unread ? ids : ids.slice(offset, offset + take)
    const list = await Promise.all(selected.map(chat_id => invoke('getChat', { chat_id })))
    const rows = list.map(chatRecord)
    if(input.contactDetails) await Promise.all(list.map(async (chat,i)=>{
      const direct=type(chat.type)==='chatTypePrivate'
      rows[i].personal=direct
      if(!direct) return
      const user_id=chat.type.user_id
      const user=contactUsers.get(user_id) || await invoke('getUser',{user_id}).catch(()=>null)
      if(!user || user.id!==user_id)return
      if(!contactUsers.has(user_id))contactUsers.set(user_id,user)
      if(type(user.type)==='userTypeBot'||user.is_self){rows[i].personal=false;return}
      rows[i].contactPhone=user.phone_number||''
      rows[i].username=user.usernames?.active_usernames?.[0]||''
    }))
    if (!query && !input.unread) return rows
    return rows.filter(row => (!input.unread || row.unread) &&
      [row.title, row.nickname].some(value => value?.toLowerCase().includes(query))).slice(offset, offset + take)
  }
  async function messageRows(messages, search) {
    const rooms = new Map()
    const people = new Map()
    for (const message of messages) {
      const id = message.chat_id
      if (!rooms.has(id)) rooms.set(id, invoke('getChat', { chat_id: id }).catch(() => null))
      const sender = message.sender_id
      if (message.is_outgoing) continue
      if (sender?.user_id && !people.has(sender.user_id)) {
        const name = invoke('getUser', { user_id: sender.user_id })
          .then(user => [user.first_name, user.last_name].filter(Boolean).join(' ')).catch(() => '')
        people.set(sender.user_id, name)
      }
      if (sender?.chat_id && !rooms.has(sender.chat_id)) {
        rooms.set(sender.chat_id, invoke('getChat', { chat_id: sender.chat_id }).catch(() => null))
      }
    }
    return Promise.all(messages.map(async message => {
      const chat = await rooms.get(message.chat_id)
      const sender = message.sender_id
      const author = message.is_outgoing ? 'Вы' : (await people.get(sender?.user_id)) ||
        (await rooms.get(sender?.chat_id))?.title || message.author_signature || chat?.title || source
      const row = { key: chatKey(message.chat_id), id: String(message.id), time: message.date * 1000,
        body: preview(message.content), author }
      if (search) return { ...row, account, source, title: chat?.title || source }
      if (message.forward_info) row.forwarded = true
      const media = attachment(message.content)
      const reactions = message.interaction_info?.reactions?.reactions || []
      const reply = message.reply_to
      row.reply = reply?.message_id && reply.chat_id === message.chat_id ? String(reply.message_id) : null
      row.cursor = { t: row.time, row: message.id }
      row.files = media && !message.self_destruct_type ? [media.info] : []
      row.reactions = reactions.filter(r => r.type?.emoji).map(r => ({
        emoji: r.type.emoji, count: r.total_count, chosen: r.is_chosen
      }))
      row.outgoing = !!message.is_outgoing
      if (message.is_outgoing) {
        if (message.sending_state) row.delivery = type(message.sending_state) === 'messageSendingStateFailed' ? 'failed' : 'pending'
        else if (chat?.last_read_outbox_message_id >= message.id &&
          ['chatTypePrivate', 'chatTypeBasicGroup'].includes(type(chat.type))) row.delivery = 'read'
        else row.delivery = 'accepted'
      }
      return row
    }))
  }
  async function history(chat_id, input) {
    const take = Math.min(input.take || 60, 100)
    check(Number.isInteger(take) && take > 0)
    const query = input.query || ''
    // searchChatMessages can contact Telegram. A local MCP query must stay in
    // this process, even when it needs to inspect several pages of cached rows.
    const localQuery = input.localOnly === true && query ? body(query).trim().toLowerCase() : ''
    const before = input.before ? identifier(input.before.row) : 0
    if (input.after != null) {
      check(input.localOnly === true && !query && !before &&
        Number.isSafeInteger(input.after.row) && input.after.row >= 0)
      const { messages } = await invoke('getChatHistory', {
        chat_id, from_message_id: input.after.row, offset: input.after.row ? -Math.min(99, take) : 0,
        limit: Math.min(100, take + 1), only_local: true
      })
      const newer = messages.filter(m => m.chat_id === chat_id && m.id > input.after.row)
      return messageRows(newer.reverse().slice(0, take), false)
    }
    let cursor = before
    const result = []
    // getChatHistory can return just the last message at first. Continue from it
    // using the inclusive Telegram boundary, dropping that boundary exactly once.
    while (result.length < take) {
      const limit = localQuery ? 100 : Math.min(100, take - result.length + (cursor ? 1 : 0))
      const packet = query && !localQuery
        ? await invoke('searchChatMessages', { chat_id, query, from_message_id: cursor, offset: 0, limit })
        : await invoke('getChatHistory', { chat_id, from_message_id: cursor, offset: 0, limit,
          only_local: input.localOnly === true })
      const previous = cursor
      for (const message of packet.messages) {
        if (message.chat_id !== chat_id || (cursor && message.id >= cursor)) continue
        cursor = message.id
        if (localQuery && !preview(message.content).toLowerCase().includes(localQuery)) continue
        result.push(message)
        if (result.length === take) break
      }
      if (previous === cursor || (input.localOnly && !localQuery)) break
    }
    return messageRows(result, false)
  }

  // TDLib first returns a temporary message ID. The server confirmation arrives
  // separately and only the update carries the permanent ID.
  const earlyResults = new Map()
  let submitting = 0
  async function submit(method, params) {
    let packet
    submitting++
    try {
      const result = await invoke(method, params)
      const msg = method === 'forwardMessages' ? result.messages?.[0] : result
      check(msg?.chat_id === params.chat_id && msg.id > 0, 'SEND_FAILED')
      if (!msg.sending_state) packet = { message: msg }
      else {
        check(type(msg.sending_state) === 'messageSendingStatePending', 'SEND_FAILED')
        const key = msg.chat_id + ':' + msg.id
        const completion = earlyResults.get(key) || new Promise(resolve => {
          const timer = setTimeout(() => {
            sends.delete(key)
            resolve(null)
          }, 60000)
          sends.set(key, result => {
            clearTimeout(timer)
            sends.delete(key)
            resolve(result)
          })
        })
        packet = await completion
      }
    } finally {
      if (--submitting === 0) earlyResults.clear()
    }
    check(packet, 'SEND_UNCONFIRMED')
    check(!packet.error && !packet.message.sending_state, 'SEND_FAILED')
    signal()
    return { note: 'Sent', id: String(packet.message.id), receipt: 'accepted' }
  }
  async function send(chat_id, input, content) {
    const params = { chat_id, input_message_content: content }
    if (input.reply != null) {
      params.reply_to = td('inputMessageReplyToMessage', { message_id: identifier(input.reply) })
    }
    return submit('sendMessage', params)
  }
  async function upload(chat_id, input) {
    const { name, bytes, content } = prepare(input)
    await fs.mkdir(uploads, { mode: 0o700, recursive: true })
    const staging = await fs.mkdtemp(path.join(uploads, 'send-'))
    const file = path.join(staging, name)
    let keep = false
    try {
      await fs.writeFile(file, bytes, { flag: 'wx', mode: 0o600 })
      return await send(chat_id, input, content(file))
    } catch (error) {
      // A pending upload can resume when TDLib reconnects or reopens its database.
      keep = ['SEND_UNCONFIRMED', 'CLOSED'].includes(error.safeCode)
      throw error
    } finally {
      if (!keep) await fs.rm(staging, { recursive: true, force: true }).catch(() => {})
    }
  }

  async function command(chat_id, request) {
    check(request && commands.includes(request.op), 'UNSUPPORTED')
    const message = () => ({ chat_id, message_id: identifier(request.id) })
    switch (request.op) {
      case 'edit': {
        const fields = message()
        const edited = await invoke('editMessageText', { ...fields,
          input_message_content: td('inputMessageText', { text: formatted(body(request.text)) }) })
        check(edited.id === fields.message_id && edited.chat_id === chat_id, 'EDIT_FAILED')
        break
      }
      case 'deleteMessage':
        await invoke('deleteMessages', { chat_id, message_ids: [identifier(request.id)], revoke: true })
        break
      case 'pin':
        await invoke('pinChatMessage', { ...message(), disable_notification: true, only_for_self: false })
        break
      case 'typing':
        await invoke('sendChatAction', { chat_id, action: td('chatActionTyping') })
        break
      case 'forward':
        return submit('forwardMessages', { chat_id: chatId(request.to), from_chat_id: chat_id,
          message_ids: [identifier(request.id)] })
      case 'sendLocation': {
        const { latitude, longitude } = request
        check(Number.isFinite(latitude) && Math.abs(latitude) <= 90 &&
          Number.isFinite(longitude) && Math.abs(longitude) <= 180)
        return send(chat_id, {}, td('inputMessageLocation', { location: td('location', { latitude, longitude }) }))
      }
      case 'sendContact':
        return send(chat_id, {}, td('inputMessageContact', {
          contact: td('contact', { phone_number: number(request.phone), first_name: body(request.name, 128).trim() })
        }))
    }
    signal()
    return { note: 'Done' }
  }

  async function contact(op, input) {
    const username = (input.username || '').trim().replace(/^@/, '')
    const name = (input.name || '').trim()
    check(name.length <= 80 && !/[\u0000-\u001f]/.test(name), 'INVALID_NAME')
    check(!username || (!input.phone && /^[a-zA-Z0-9_]{3,32}$/.test(username)))
    const phone = username ? '' : number(input.phone)
    let user
    try {
      if (username) {
        const chat = await invoke('searchPublicChat', { username })
        check(type(chat.type) === 'chatTypePrivate', 'CONTACT_UNAVAILABLE')
        user = await invoke('getUser', { user_id: chat.type.user_id })
      } else {
        user = await invoke('searchUserByPhoneNumber', { phone_number: phone, only_local: false })
      }
    } catch (e) {
      if (['NOT_FOUND', 'USERNAME_NOT_OCCUPIED', 'CONTACT_UNAVAILABLE', 'PHONE_NUMBER_INVALID'].includes(e.safeCode)) {
        return { ok: false, error: 'CONTACT_UNAVAILABLE' }
      }
      throw e
    }
    check(user.id > 0 && type(user.type) !== 'userTypeDeleted', 'CONTACT_UNAVAILABLE')
    const ref = createHash('sha256').update((phone || username.toLowerCase()) + '\0' + chatKey(user.id)).digest('hex')
    const title = [user.first_name, user.last_name].filter(Boolean).join(' ') || phone || '@' + username
    if (op === 'lookupContact') return { ok: true, contactId: ref, title }
    if (op === 'addContact') {
      if (input.contactId !== ref) return { ok: false, error: 'CONTACT_CHANGED' }
      await invoke('addContact', { user_id: user.id, share_phone_number: false,
        contact: td('importedContact', { phone_number: phone, first_name: name || title, last_name: '' }) })
    }
    const result = await invoke('createPrivateChat', { user_id: user.id, force: true })
    check(result.type?.user_id === user.id, 'CONTACT_CHANGED')
    if (!result.last_message) pendingChats.set(result.id, true)
    signal()
    return { ...chatRecord(result), contactId: ref, ok: true }
  }

  async function call(op, input = {}) {
    check(!closed, 'CLOSED')
    check(input && typeof input === 'object')
    if (op === 'auth') return auth(input)
    if (op === 'status') return status()
    if (op === 'changes') return changes(input)
    if (op === 'accountPhone') {
      if (type(authState) !== 'authorizationStateReady') return {}
      const me = await invoke('getMe')
      return me.phone_number ? { phone: number(me.phone_number) } : {}
    }
    if (op === 'chats' && type(authState) !== 'authorizationStateReady') return []
    check(type(authState) === 'authorizationStateReady', 'NOT_AUTHORIZED')
    if (['lookupContact', 'addContact', 'startChat'].includes(op)) return contact(op, input)
    if (op === 'chats') return chats(input)
    if (op === 'search') {
      const result = await invoke('searchMessages', { query: body(input.query), offset: '',
        limit: Math.max(1, Math.min(100, input.take || 60)) })
      return messageRows(result.messages, true)
    }
    const chat_id = chatId(input.key)
    switch (op) {
      case 'messages': return history(chat_id, input)
      case 'avatar': {
        const chat = await invoke('getChat', { chat_id })
        return download(invoke, files, chat.photo?.small)
      }
      case 'download': {
        check((input.index ?? 0) === 0)
        const message = await invoke('getMessage', { chat_id, message_id: identifier(input.id) })
        check(message.chat_id === chat_id && !message.self_destruct_type, 'NOT_FOUND')
        return download(invoke, files, attachment(message.content)?.file)
      }
      case 'capabilities': return commands
      case 'command': return command(chat_id, input.request)
      case 'setLocalName': {
        check(typeof input.name === 'string' && [...input.name.trim()].length <= 80 && !/[\u0000-\u001f]/.test(input.name))
        await saveLocal(chat_id, { nickname: input.name.trim() })
        return { ok: true }
      }
      case 'draft': {
        await saving
        return { text: local(await invoke('getChat', { chat_id })).draft || '' }
      }
      case 'saveDraft': {
        check(typeof input.text === 'string' && input.text.length <= 4000)
        await saveLocal(chat_id, { draft: input.text })
        return { text: input.text }
      }
      case 'upload': return upload(chat_id, input)
      case 'send': return send(chat_id, input, td('inputMessageText', { text: formatted(body(input.text)) }))
      case 'react': {
        const method = input.remove ? 'removeMessageReaction' : 'addMessageReaction'
        await invoke(method, { chat_id, message_id: identifier(input.id),
          reaction_type: td('reactionTypeEmoji', { emoji: body(input.emoji, 32) }) })
        return { note: 'Done' }
      }
      case 'markRead': {
        const last = (await invoke('getChat', { chat_id })).last_message?.id
        check((!last && input.lastId == null) || String(last) === input.lastId, 'CHANGED_CHAT')
        if (input.remote === true && last) {
          await invoke('viewMessages', { chat_id, message_ids: [last],
            source: td('messageSourceChatHistory'), force_read: true })
        }
        if (last) locallyRead.set(chat_id, last)
        signal()
        return { ok: true }
      }
      default: throw failure('UNSUPPORTED')
    }
  }
  async function close() {
    if (closed) return
    closed = true
    signal()
    await saving
    preferences.clear()
    await invoke('close')
  }
  return { initialize, call, update, close }
}

module.exports = { createTransport, failure, tdError }
