'use strict'
const fs = require('node:fs'),
  path = require('node:path')
const { check, safeCode, openDirect, visible, forProfile } = require('./core.cjs')
const { chatPreview } = require('./preview.cjs')
const { conversations, pairedCall } = require('./whatsapp.cjs')
const { openTelegram } = require('../telegram/index.cjs')
const { transcribe } = require('../voice/index.cjs')
const allowed = new Set([
  'messages',
  'send',
  'markRead',
  'upload',
  'download',
  'capabilities',
  'requestHistory',
  'lookupContact',
  'addContact',
  'react',
  'command',
  'draft',
  'saveDraft',
  'setLocalName',
])
const writes = new Set(['send', 'markRead', 'upload', 'addContact', 'react', 'command', 'setLocalName'])
class Service {
  get autoSpeech() {
    const { automatic, lowPower } = this.vault.data.settings
    return automatic && !lowPower
  }
  constructor({ vault, resources, emit, open, notify, resolveProxy }) {
    Object.assign(this, { vault, resources, emit, notify, resolveProxy })
    this.open = open || this.connect
    this.accounts = new Map()
    this.work = new Map()
    this.previewGeneration = 0
    this.voiceJobs = new Map()
    this.russianModel = resources && fs.existsSync(path.join(resources, 'voice-ru'))
    this.queue = Promise.resolve()
    this.dir = path.join(vault.root, 'local')
    fs.mkdirSync(this.dir, { recursive: true })
    for (const p of vault.data.profiles) this.attach(p)
  }
  attach(p) {
    this.accounts.set(p.slot, {
      p,
      rows: [],
      online: false,
      revision: 0,
      pendingIncoming: new Map(),
      controller: new AbortController(),
    })
  }
  get(slot) {
    const a = this.accounts.get(slot)
    check(a, 'INVALID_PROFILE')
    return a
  }
  snapshot() {
    return Array.from(this.accounts.values(), (a) => {
      const { slot, name, color, source, phone, ready } = a.p
      return {
        slot,
        name,
        color,
        source,
        phone,
        ready,
        connected: a.online,
        folders: (a.p.folders || []).map((f) =>
          !a.aliases?.size
            ? f
            : {
                ...f,
                keys: [...new Set(f.keys.map((k) => a.aliases.get(k) || k))],
              }
        ),
        revision: a.revision,
        error: a.error,
        chats: visible(a.p, a.rows),
      }
    })
  }
  publish() {
    this.emit('profiles', this.snapshot())
  }
  async connect(p) {
    const key = Buffer.from(p.key, 'base64')
    try {
      if (p.source === 'Telegram')
        return await openTelegram({
          ...p,
          directory: path.join(this.dir, p.slot),
          resources: path.join(this.resources, 'telegram'),
          key,
        })
      return await openDirect({
        ...p,
        proxyRules:
          p.source === 'WhatsApp' && this.resolveProxy
            ? await this.resolveProxy('https://web.whatsapp.com/')
            : undefined,
        exe: path.join(this.resources, 'glom-direct' + (process.platform === 'win32' ? '.exe' : '')),
        dir: this.dir,
        key,
      })
    } finally {
      key.fill(0)
    }
  }
  async sdk(a, op, input = {}) {
    check(!a.controller.signal.aborted, 'CLOSED')
    const client = (a.client ??= Promise.resolve().then(() => this.open(a.p)))
    let api
    a.inFlight = (a.inFlight || 0) + 1
    try {
      api = await client
      check(!a.controller.signal.aborted, 'CLOSED')
      if (op === 'chats') input = { ...input, contactDetails: true }
      if (a.p.source === 'WhatsApp') {
        if (op === 'chats') return await api.call(op, { ...input, pairAddresses: true })
        const pair = a.pairs?.get(input.key)
        if (pair) return await pairedCall(api, pair, op, input)
        if (op === 'addContact') {
          const result = await api.call(op, input)
          if (a.aliases?.has(result?.key)) result.key = a.aliases.get(result.key)
          return result
        }
      }
      return await api.call(op, input)
    } catch (e) {
      if (
        a.client === client &&
        (!api || ['CLOSED', 'OPEN_FAILED', 'TELEGRAM_UNAVAILABLE'].includes(e.message))
      ) {
        a.client = null
        a.online = false
        a.lastCheck = 0
        a.cursor = null
        client.then((x) => x.close()).catch(() => {})
      }
      throw e
    } finally {
      a.inFlight--
    }
  }
  async auth(slot, input) {
    const a = this.get(slot)
    check(['begin', 'answer', 'poll'].includes(input.op))
    if (input.op === 'begin' && ['phone', 'qr'].includes(input.fields?.method)) a.linking = true
    const state = await this.sdk(a, 'auth', input)
    if (input.fields?.method === 'cancel' || ['ready', 'phone', 'disconnected'].includes(state.step))
      a.linking = false
    check(!a.controller.signal.aborted, 'CLOSED')
    if (state.step === 'ready') {
      a.p.ready = true
      a.online = true
      a.lastCheck = 0
      a.error = null
      this.vault.save()
      this.publish()
      this.tick(a)
    }
    return state
  }
  async refresh(a, keys) {
    if (a.loading) {
      // A simultaneous write must not be acknowledged against an older snapshot.
      a.again = true
      return a.loading
    }
    a.loading = (async () => {
      do {
        a.again = false
        await this.load(a, keys)
        keys = undefined
      } while (a.again && !a.controller.signal.aborted)
    })()
    try {
      await a.loading
    } finally {
      a.loading = null
    }
  }
  async load(a, keys) {
    if (keys?.size && a.loaded) {
      const original = a.rawRows || a.rows
      const patch = await this.sdk(a, 'chats', { keys: [...keys], take: keys.size })
      if (a.controller.signal.aborted) return
      // Older bridges may ignore filters. Never merge unexpected or missing rows.
      if (
        Array.isArray(patch) &&
        patch.length === keys.size &&
        new Set(patch.map((c) => c.key)).size === keys.size &&
        patch.every(
          (c) =>
            keys.has(c.key) &&
            original.some(
              (old) =>
                old.key === c.key && old.peerKey === c.peerKey && (old.lastTime || 0) <= (c.lastTime || 0)
            )
        )
      ) {
        const rows = original.filter((c) => !keys.has(c.key)).concat(patch)
        rows.sort((x, y) => (y.lastTime || 0) - (x.lastTime || 0) || (x.id < y.id ? -1 : x.id > y.id ? 1 : 0))
        return this.applyRows(a, rows, new Set(rows.map((c) => c.key)))
      }
    }
    const rows = [],
      ids = new Set()
    for (let offset = 0; ; offset += 250) {
      const page = await this.sdk(a, 'chats', { take: 250, offset })
      let added = 0
      for (const c of page || [])
        if (!ids.has(c.key)) {
          ids.add(c.key)
          rows.push(c)
          added++
        }
      if (!added || page.length < 250) break
    }
    this.applyRows(a, rows, ids)
  }
  applyRows(a, rows, ids) {
    if (a.controller.signal.aborted) return
    if (a.p.source === 'WhatsApp') {
      rows = conversations(a, rows)
      ids = new Set(rows.map((c) => c.key))
    }
    const previous = new Map(a.rows.map((c) => [c.key, c]))
    rows = rows.map((c) => {
      const old = previous.get(c.key)
      // Direct skips metadata while the MAX connection holds its network lock.
      const prior =
        a.p.source === 'MAX' && c.personal === undefined && old
          ? { personal: old.personal, contactPhone: old.contactPhone }
          : {}
      return { ...prior, ...c, preview: chatPreview(c) }
    })
    a.rows = rows
    for (const key of a.pendingIncoming.keys()) if (!ids.has(key)) a.pendingIncoming.delete(key)
    a.revision++
    const fresh = a.loaded
    a.loaded = true
    this.publish()
    for (const chat of visible(a.p, rows)) {
      const marked = chat.pref.beacon && chat.pref.beacon.head !== chat.lastId
      if (!fresh && !marked) continue
      const old = previous.get(chat.key)
      if (
        !chat.lastId ||
        old?.lastId === chat.lastId ||
        (!chat.unread && !chat.pref.beacon && !this.autoSpeech) ||
        (!marked && chat.lastTime < Math.max(old?.lastTime || 0, (a.started || Date.now()) - 10000))
      )
        continue
      const pending = a.pendingIncoming.get(chat.key)
      a.pendingIncoming.set(chat.key, {
        chat,
        old: pending ? pending.old : old,
        attempts: 0,
        silent: !fresh || chat.lastTime < a.started - 10000,
      })
    }
    this.drainIncoming(a)
  }
  // The chat list can change before the corresponding message reaches the
  // local store. Retry on later polls, even when the change cursor is stable.
  drainIncoming(a) {
    let active = 0
    for (const job of a.pendingIncoming.values()) if (job.running) active++
    for (const [key, job] of a.pendingIncoming) {
      if (active >= 4 || a.controller.signal.aborted) break
      if (job.running) continue
      if (a.rows.find((row) => row.key === key)?.lastId !== job.chat.lastId) {
        a.pendingIncoming.delete(key)
        continue
      }
      active++
      job.running = true
      job.attempts++
      this.incoming(a, job.chat, job.old, job.silent)
        .catch(() => false)
        .then((complete) => {
          if (a.pendingIncoming.get(key) !== job) return
          if (complete || job.attempts >= 4) a.pendingIncoming.delete(key)
          else job.running = false
        })
    }
  }
  async incoming(a, chat, old, silent = false) {
    const key = chat.key
    const generation = this.previewGeneration
    const msgs = await this.call(a.p.slot, 'messages', {
      key,
      take: this.autoSpeech ? Math.min(50, Math.max(8, chat.unread || 0)) : 1,
      localOnly: true,
    })
    const current = a.rows.find((c) => c.key === key)
    if (a.controller.signal.aborted || current?.lastId !== chat.lastId) return true
    if (!msgs?.length) return false
    const latest = msgs[0]
    if (latest.id !== chat.lastId) return false
    // A chat snapshot may precede the local message. Refresh the open view
    // when the body becomes readable even if the provider cursor hasn't moved.
    if (a.pendingIncoming.get(key)?.attempts > 1) {
      a.revision++
      this.publish()
    }
    const pref = a.p.chats[key]
    if (pref?.beacon && pref.beacon.head !== chat.lastId && latest.author !== 'Вы' && !latest.outgoing) {
      pref.beacon = { ...pref.beacon, head: chat.lastId, until: 0 }
      this.vault.save()
      this.publish()
    }
    if (silent) return true
    if (current.unread && latest.author !== 'Вы' && !latest.outgoing && !a.p.chats[key]?.muted)
      this.notify(a.p, current, latest)
    if (generation === this.previewGeneration && this.autoSpeech)
      for (const m of msgs) {
        if (m.id === old?.lastId || m.time < Math.max(old?.lastTime || 0, a.started - 10000)) break
        if (m.author === 'Вы' || m.outgoing) continue
        for (const file of m.files || [])
          if (file.kind === 'voice')
            this.emit('voice', { slot: a.p.slot, key, id: m.id, index: file.index || 0 })
      }
    return true
  }
  async whatsappStatus(a) {
    // Only restore knows whether the stored device is still linked. Poll describes
    // the pairing UI and also reports "disconnected" during an ordinary outage.
    const restore = () => this.sdk(a, 'auth', { op: 'begin', fields: { method: 'restore' } })
    const status = (await this.sdk(a, 'status'))[0]
    if (status?.connected) return { connected: true }
    if (a.linking || a.controller.signal.aborted) return {}
    if (status?.label === 'LOGGED_OUT') return { error: 'LOGIN_REQUIRED' }
    if (['WA_LIMIT', 'WA_REPLACED', 'WA_REJECTED', 'WA_OUTDATED'].includes(status?.label))
      return { error: status.label }
    const link = await restore()
    if (link?.step === 'phone' || link?.error === 'LOGGED_OUT') return { error: 'LOGIN_REQUIRED' }
    if (link?.step === 'ready') return { connected: true }
    if (link?.step !== 'offline') return { error: link?.error }
    // Give native reconnect the first attempt. A stuck helper may still have the
    // old VPN proxy in its environment. Reopen the same slot, never forget/pair.
    const now = Date.now()
    a.retryAt ||= now + 30000
    if (now >= a.retryAt && !a.inFlight && !a.linking && !a.loading && !a.controller.signal.aborted) {
      a.retryDelay = Math.min(300000, (a.retryDelay || 30000) * 2)
      a.retryAt = now + a.retryDelay
      const old = a.client
      a.cursor = null
      a.client = old.then(async client => {
        await client.close()
        check(!a.controller.signal.aborted, 'CLOSED')
        return this.open(a.p)
      })
      const state = await restore()
      if (state?.step === 'phone' || state?.error === 'LOGGED_OUT') return { error: 'LOGIN_REQUIRED' }
      if (state?.step === 'ready') return { connected: true }
    }
    return {}
  }
  async tick(a) {
    if (a.checking || !a.p.ready || a.controller.signal.aborted) return
    clearTimeout(a.nextPoll)
    a.checking = true
    const started = Date.now()
    let delay = 25
    try {
      if (!a.started) a.started = Date.now()
      const fresh = !a.cursor
      const change = await this.sdk(a, 'changes', {
        since: a.cursor || '',
        waitMs: !fresh && this.running ? 1200 : 0,
        details: true,
      })
      if (a.controller.signal.aborted) return
      if (change.changed || fresh) {
        let keys
        const events = change.events
        if (
          !fresh &&
          change.reset === false &&
          a.p.source !== 'Telegram' &&
          Array.isArray(events) &&
          events.length &&
          events.length <= 64 &&
          events.every((e) => ['messages', 'chat', 'read', 'draft'].includes(e.kind))
        ) {
          for (const e of events) forProfile(a.p, e.key)
          keys = new Set(events.map((e) => e.key))
        }
        await this.refresh(a, keys)
        a.cursor = change.cursor
      } else this.drainIncoming(a)
      const whatsapp = a.p.source === 'WhatsApp'
      const interval = whatsapp && !a.online && !a.error ? 3000 : 10000
      if (!a.linking && (!a.lastCheck || Date.now() - a.lastCheck > interval)) {
        const was = a.online,
          err = a.error,
          phone = a.p.phone
        const s = whatsapp ? await this.whatsappStatus(a) : (await this.sdk(a, 'status'))[0]
        if (a.controller.signal.aborted || a.linking) return
        a.online = !!s?.connected
        a.error = whatsapp ? s.error || null : null
        if (whatsapp && a.online) {
          a.retryAt = a.retryDelay = 0
          if (!was && !fresh) await this.refresh(a)
        }
        if (a.online && (!phone || !was || fresh)) {
          const result = await this.sdk(a, 'accountPhone', {}).catch(() => ({}))
          if (a.controller.signal.aborted) return
          if (result?.phone && phone !== result.phone) {
            a.p.phone = result.phone
            this.vault.save()
          }
        } else if (!a.online && !whatsapp) {
          const auth = await this.sdk(a, 'auth', { op: 'poll', fields: {} }).catch(() => ({}))
          if (['phone', 'disconnected', 'qr'].includes(auth.step) || auth.qr) a.error = 'LOGIN_REQUIRED'
          else if (auth.error) a.error = auth.error
        }
        if (a.controller.signal.aborted) return
        a.lastCheck = Date.now()
        if (was !== a.online || err !== a.error || phone !== a.p.phone || fresh) this.publish()
      }
      a.failures = 0
      // A legacy provider may not implement a blocking wait.
      if (!change.changed && !fresh && Date.now() - started < 100) delay = 1200
    } catch (e) {
      if (!a.controller.signal.aborted) {
        a.online = false
        a.error = safeCode(e)
        a.failures = Math.min((a.failures || 0) + 1, 6)
        delay = Math.min(30000, 500 * 2 ** a.failures) + Math.floor(Math.random() * 250)
        this.publish()
      }
    } finally {
      a.checking = false
      if (this.running && !a.controller.signal.aborted) a.nextPoll = setTimeout(() => this.tick(a), delay)
    }
  }
  start() {
    if (this.running) return
    this.running = true
    for (const a of this.accounts.values()) this.tick(a)
  }
  async call(slot, op, input) {
    const a = this.get(slot),
      p = a.p
    check(allowed.has(op), 'INVALID_OPERATION')
    if (!['lookupContact', 'addContact'].includes(op)) forProfile(p, input.key)
    if (input.request?.to) forProfile(p, input.request.to)
    const result = await this.sdk(a, op, input)
    // A verified MAX lookup can create local history before the first server snapshot.
    if (op === 'addContact' && p.source === 'MAX' && result?.ok && result.key) {
      forProfile(p, result.key)
      const pref = (p.chats[result.key] ??= {})
      pref.directContact = true
      this.vault.save()
    }
    if (writes.has(op)) this.refresh(a).catch(() => {})
    if (op === 'messages') return (result || []).filter((m) => m.time > (p.chats[input.key]?.until || 0))
    return result
  }
  clearPreviews() {
    this.previewGeneration++
    for (const job of this.voiceJobs.values()) job.controller.abort()
    this.voiceJobs.clear()
    for (const profile of this.vault.data.profiles) this.vault.clear(profile)
  }
  async avatar(slot, key) {
    const a = this.get(slot),
      p = a.p,
      id = 'avatar:' + key
    forProfile(p, key)
    const cached = this.vault.cache(p, id)
    if (cached && Date.now() - cached.at < 4 * 3600000) return cached.image
    const generation = this.previewGeneration
    const workId = generation + ':' + slot + id
    if (!this.work.has(workId)) {
      this.work.set(
        workId,
        this.sdk(a, 'avatar', { key })
          .then((v) => {
            if (
              a.controller.signal.aborted ||
              generation !== this.previewGeneration ||
              !v?.base64 ||
              v.base64.length > 5500000
            )
              return
            this.vault.cache(p, id, { at: Date.now(), image: v.base64 })
            if (cached && v.base64 !== cached.image) this.emit('avatar', { slot, key, image: v.base64 })
            return v.base64
          })
          .catch(() => null)
          .finally(() => this.work.delete(workId))
      )
    }
    return cached?.image || this.work.get(workId)
  }
  voiceKey(key, id, index, language) {
    const engine = this.russianModel && language === 'ru' ? 'voice-giga-v3' : 'voice'
    return JSON.stringify([engine, key, id, index, language])
  }
  cancelTranscript({ slot, key, id, index, language }) {
    forProfile(this.get(slot).p, key)
    const ref = this.voiceKey(key, id, index, language)
    const job = this.voiceJobs.get(ref)
    if (job) {
      this.voiceJobs.delete(ref)
      job.controller.abort()
    }
  }
  async transcript({
    slot,
    key,
    id,
    index,
    wav,
    language = this.vault.data.settings.language,
    generation = this.previewGeneration,
  }) {
    const a = this.get(slot),
      p = a.p
    forProfile(p, key)
    check(generation === this.previewGeneration && language === this.vault.data.settings.language, 'CLOSED')
    const ref = this.voiceKey(key, id, index, language)
    const text = this.vault.cache(p, ref)
    if (text || !wav) return text || null
    check(wav instanceof Uint8Array && wav.length <= 57600044)
    if (!this.voiceJobs.has(ref)) {
      const controller = new AbortController()
      const signal = AbortSignal.any([a.controller.signal, controller.signal])
      const task = this.queue
        .then(async () => {
          check(
            !signal.aborted &&
              generation === this.previewGeneration &&
              language === this.vault.data.settings.language,
            'CLOSED'
          )
          const result = await transcribe(Buffer.from(wav), {
            resources: path.join(this.resources, 'voice'),
            language,
            signal,
          })
          check(
            !signal.aborted &&
              generation === this.previewGeneration &&
              language === this.vault.data.settings.language,
            'CLOSED'
          )
          check(result?.trim(), 'NO_SPEECH')
          this.vault.cache(p, ref, result)
          return result
        })
        .finally(() => {
          if (this.voiceJobs.get(ref)?.controller === controller) this.voiceJobs.delete(ref)
        })
      this.voiceJobs.set(ref, { controller, task })
      this.queue = task.catch(() => {})
    }
    return this.voiceJobs.get(ref).task
  }
  folder({ slot, id, name, icon, color, noBackground = false, keys, remove, chatKey, folderIds }) {
    const a = this.get(slot),
      p = a.p
    const folders = p.folders || []
    const old = folders.find((f) => f.id === id)
    check(!id || old, 'INVALID_INPUT')
    let next = folders.filter((f) => f !== old)
    if (chatKey !== undefined) {
      forProfile(p, chatKey)
      check(
        a.rows.some((c) => c.key === chatKey),
        'INVALID_CHAT'
      )
      check(
        Array.isArray(folderIds) && folderIds.every((fid) => folders.some((f) => f.id === fid)),
        'INVALID_INPUT'
      )
      const selected = new Set(folderIds)
      next = folders.map((f) => {
        if (selected.has(f.id) === f.keys.includes(chatKey)) return f
        return {
          ...f,
          keys: selected.has(f.id) ? [...f.keys, chatKey] : f.keys.filter((k) => k !== chatKey),
        }
      })
    } else if (remove) check(old, 'INVALID_INPUT')
    else {
      check(
        typeof name === 'string' &&
          name.trim() &&
          name.length <= 48 &&
          /^[A-Za-z0-9]{1,28}$/.test(icon) &&
          /^#[a-f0-9]{6}$/i.test(color) &&
          typeof noBackground === 'boolean' &&
          Array.isArray(keys) &&
          next.length < 50
      )
      const allowed = new Set([...a.rows.map((c) => c.key), ...(old?.keys || [])])
      for (const key of keys) {
        forProfile(p, key)
        check(allowed.has(key), 'INVALID_CHAT')
      }
      const folder = {
        id: id || require('node:crypto').randomUUID(),
        name: name.trim(),
        icon,
        color,
        noBackground,
        keys: [...new Set(keys)],
      }
      next.splice(old ? folders.indexOf(old) : next.length, 0, folder)
    }
    p.folders = next
    try {
      this.vault.save()
    } catch (e) {
      p.folders = folders
      throw e
    }
    this.publish()
  }
  // The main process keeps running when the window is hidden in the tray.
  dueTasks(now = Date.now()) {
    const due = []
    for (const { p, rows } of this.accounts.values()) {
      if (!p.ready) continue
      for (const [key, pref] of Object.entries(p.chats)) {
        const task = pref.beacon
        if (!(task?.until > 0 && task.until <= now)) continue
        const chat = rows.find((c) => c.key === key)
        if (chat) due.push({ p, chat, task, until: task.until })
      }
    }
    if (!due.length) return
    for (const { task } of due) task.until = 0
    try {
      this.vault.save()
    } catch (e) {
      for (const { task, until } of due) task.until = until
      throw e
    }
    this.publish()
    for (const { p, chat } of due) this.notify(p, chat, null, true)
  }
  preference(slot, key, action, value) {
    const a = this.get(slot),
      p = a.p,
      c = a.rows.find((c) => c.key === key)
    check(c, 'INVALID_CHAT')
    const pref = (p.chats[key] ??= {})
    if (action === 'favoriteOrder' || action === 'favoriteInsert') {
      const pinned = this.vault.data.profiles.flatMap(profile =>
        Object.entries(profile.chats).filter(([,x]) => x.pinned))
      const adding = action === 'favoriteInsert'
      if (adding) {
        check(Array.isArray(value) && value.includes(key) && !pref.pinned, 'INVALID_CHAT')
        check(pinned.length < 10, 'FAVORITE_LIMIT')
        pinned.push([key, pref])
      }
      if (value === null) {
        for (const [,x] of pinned) delete x.favoriteRank
      } else {
        const lookup = new Map(pinned)
        check(Array.isArray(value) && value.length >= 2 && value.length <= pinned.length &&
          new Set(value).size === value.length && value.every(id => lookup.has(id)), 'INVALID_CHAT')
        if (adding) pref.pinned = true
        // Only permute the visible subset. Other folders keep their positions.
        const times = new Map([...this.accounts.values()].flatMap(a => a.rows.map(r => [r.key,r.lastTime || 0])))
        pinned.sort(([a,x],[b,y]) => (x.favoriteRank ?? Infinity) - (y.favoriteRank ?? Infinity) ||
          (times.get(b)||0) - (times.get(a)||0))
        const visible = new Set(value)
        let i=0
        pinned.forEach(([id,x],rank) => {
          const next = visible.has(id) ? lookup.get(value[i++]) : x
          next.favoriteRank = rank
        })
      }
    } else if (action === 'pinned' || action === 'favoriteFirst') {
      const prefs = this.vault.data.profiles.flatMap(profile => Object.values(profile.chats))
      if (value && !pref.pinned) check(prefs.filter(x => x.pinned).length < 10, 'FAVORITE_LIMIT')
      if (value && !pref.pinned) {
        const ranks = prefs.filter(x=>x.pinned && Number.isInteger(x.favoriteRank)).map(x=>x.favoriteRank)
        if (ranks.length) pref.favoriteRank = Math.max(...ranks)+1
      }
      if (action === 'favoriteFirst') {
        if (value) {
          for (const other of prefs) delete other.favoriteFirst
          pref.pinned = true
        }
        pref.favoriteFirst = !!value
      } else {
        pref.pinned = !!value
        if (!value) {delete pref.favoriteFirst; delete pref.favoriteRank}
      }
    } else if (action === 'taskNote') {
      check(typeof value === 'string' && value.length <= 1000)
      pref.beacon ??= { head: c.lastId || c.lastTime, until: 0 }
      pref.beacon.note = value
    } else if (action === 'beacon') {
      const custom = Number.isSafeInteger(value) && value > Date.now() && value <= 8640000000000000
      check(custom || ['hour', 'tomorrow', 'done', 'focus'].includes(value))
      const tomorrow = new Date()
      tomorrow.setDate(tomorrow.getDate() + 1)
      tomorrow.setHours(9, 0, 0, 0)
      pref.beacon = {
        ...pref.beacon,
        head: c.lastId || c.lastTime,
        until: custom
          ? value
          : value === 'hour'
            ? Date.now() + 3600000
            : value === 'tomorrow'
              ? tomorrow.getTime()
              : value === 'done'
                ? null
                : 0,
      }
    } else if (action === 'remove') {
      delete pref.beacon
      pref.until = Math.max(Date.now(), c.lastTime || 0)
      delete pref.pinned
      delete pref.favoriteRank
      delete pref.favoriteFirst
      delete pref.archived
      this.sdk(a, 'saveDraft', { key, text: '' }).catch(() => {})
    } else {
      check(['muted', 'archived'].includes(action))
      pref[action] = !!value
    }
    this.vault.save()
    this.publish()
  }
  async remove(slot, { unfinishedOnly = false } = {}) {
    const a = this.get(slot)
    check(!unfinishedOnly || !a.p.ready, 'PROFILE_ALREADY_LINKED')
    clearTimeout(a.nextPoll)
    a.controller.abort()
    if (a.client) await a.client.then((c) => c.close()).catch(() => {})
    this.accounts.delete(slot)
    const data = this.vault.data
    const belongs = (k) => {
      try {
        return JSON.parse(k)[1] === slot
      } catch {
        return false
      }
    }
    if (data.links)
      for (const kind of ['manual', 'blocked'])
        data.links[kind] = data.links[kind].filter((pair) => !pair.some(belongs))
    for (const thread of Object.keys(data.threadDrafts || {}))
      if (JSON.parse(thread).some(belongs)) delete data.threadDrafts[thread]
    this.vault.data.profiles = this.vault.data.profiles.filter((p) => p.slot !== slot)
    this.vault.save()
    this.publish()
    this.vault.clear(a.p)
    fs.rmSync(path.join(this.dir, slot), { recursive: true, force: true, maxRetries: 3 })
  }
  async close() {
    this.running = false
    await Promise.allSettled(
      Array.from(this.accounts.values(), async (a) => {
        clearTimeout(a.nextPoll)
        a.controller.abort()
        if (a.client) await (await a.client).close()
      })
    )
  }
}
module.exports = { Service }
