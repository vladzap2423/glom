'use strict'
const {
  app,
  net,
  session,
  ipcMain,
  Menu,
  Tray,
  BrowserWindow,
  WebContentsView,
  Notification,
  nativeImage,
  shell,
  dialog,
  safeStorage,
  clipboard,
} = require('electron')
const { spawn } = require('node:child_process'),
  crypto = require('node:crypto'),
  fs = require('node:fs'),
  path = require('node:path')
const { pathToFileURL } = require('node:url')
const { Vault, safeCode, check, challenge, defaults } = require('./core.cjs')
const { Service } = require('./service.cjs')
const { messagePreview } = require('./preview.cjs')
const { createAgentServer } = require('../agents/index.cjs')
const { verify } = require('./update.cjs')
const appid = 'io.glom.desktop'
function verifyMAX(parent, url) {
  const link = challenge(url)
  return new Promise((resolve, reject) => {
    const w = new BrowserWindow({
      parent,
      modal: true,
      width: 530,
      height: 624,
      minWidth: 370,
      minHeight: 420,
      maximizable: false,
      frame: false,
      autoHideMenuBar: true,
      title: 'Проверка MAX',
      backgroundColor: '#181f21',
      webPreferences: {
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
        preload: path.join(__dirname, 'challenge.cjs'),
      },
    })
    const view = new WebContentsView({
      webPreferences: {
        partition: 'verification-' + crypto.randomUUID(),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
        preload: path.join(__dirname, 'verify.cjs'),
      },
    })
    const wc = view.webContents
    const allowed = (u) => {
      try {
        const a = new URL(link),
          b = new URL(u)
        return (
          a.origin === b.origin &&
          a.pathname === b.pathname &&
          a.searchParams.get('session_token') === b.searchParams.get('session_token') &&
          challenge(u)
        )
      } catch {
        return false
      }
    }
    const end = (t) => {
      if (t) resolve(t)
      else reject(Error('MAX_VERIFY_CANCEL'))
      if (!w.isDestroyed()) w.destroy()
    }
    const handler = (event, t) => {
      if (event.sender === wc && event.senderFrame === wc.mainFrame && allowed(wc.getURL())) end(t)
    }
    wc.session.setPermissionRequestHandler((_, __, cb) => cb(false))
    wc.session.setPermissionCheckHandler(() => false)
    wc.session.on('will-download', (e) => e.preventDefault())
    wc.setWindowOpenHandler(() => ({ action: 'deny' }))
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    w.webContents.on('will-navigate', (e) => e.preventDefault())
    for (const name of ['will-navigate', 'will-redirect'])
      wc.on(name, (e, u) => {
        if (!allowed(u)) e.preventDefault()
      })
    const bounds = () => {
      const [width, height] = w.getContentSize()
      view.setBounds({ x: 0, y: 46, width, height: height - 46 })
    }
    w.contentView.addChildView(view)
    bounds()
    view.setVisible(false)
    w.on('resize', bounds)
    let current = 0
    async function load() {
      const i = ++current
      view.setVisible(false)
      w.webContents.send('max-status', 'Загружаем проверку…')
      try {
        await wc.loadURL(link)
        if (i === current && !w.isDestroyed()) {
          view.setVisible(true)
          wc.focus()
        }
      } catch {
        if (i === current && !w.isDestroyed())
          w.webContents.send(
            'max-status',
            'Проверка не загрузилась. Нажмите «Обновить» или закройте окно и войдите по QR-коду.'
          )
      }
    }
    const reload = (e) => {
      if (e.sender === w.webContents) load()
    }
    ipcMain.on('max-reload', reload)
    ipcMain.on('max-proof', handler)
    w.once('closed', () => {
      ipcMain.removeListener('max-proof', handler)
      ipcMain.removeListener('max-reload', reload)
      if (!wc.isDestroyed()) wc.close()
      reject(Error('MAX_VERIFY_CANCEL'))
    })
    wc.on('render-process-gone', () => end(null))
    w.loadFile(path.join(__dirname, 'challenge.html'))
      .then(load)
      .catch(() => end(null))
  })
}
async function boot({
  root = app.getPath('userData'),
  storage = safeStorage,
  resources = process.resourcesPath,
  open,
} = {}) {
  const ui = path.join(__dirname, '../out/ui')
  const file = path.join(ui, 'index.html'),
    url = pathToFileURL(file).href
  const vault = new Vault(root, storage)
  let cacheQueue = Promise.resolve()
  const maintain = (mode) => {
    const scan = cacheQueue.then(() => require('./cache.cjs').cacheUsage(vault, mode))
    cacheQueue = scan.catch(() => {})
    return scan
  }
  const { settings, agents } = vault.data
  let win,
    tray,
    quitting = false,
    closeStarted = false,
    focusedKeys = new Set(),
    atEnd = false,
    update
  const alerts = new Set()
  const send = (name, val) => {
    if (win && !win.isDestroyed()) win.webContents.send('state', name, val)
  }
  const releases = require('./releases.cjs')
  const onlineUpdates = app.isPackaged && process.platform === 'win32' && process.arch === 'x64' && !open
  const releaseRoot = path.join(root, 'updates')
  const current = require('../package.json').version
  const fetchRelease = (url, options) => net.fetch(url, options)
  let checked = false
  const schedule = releases.scheduleChecks(() => checkRelease().catch(() => {}))
  let available = null,
    checking = null,
    installing = false,
    percent = null
  const releaseState = () => ({
    checked,
    version: available?.version,
    percent,
    bytes: available?.bytes,
    delta: !!available?.from,
  })
  const publishRelease = () => send('release', releaseState())
  async function checkRelease() {
    if (!onlineUpdates || installing || closeStarted) return releaseState()
    if (!checking)
      checking = releases
        .checkRelease(fetchRelease, current, process.argv.includes('--pv-full-update'))
        .then((item) => {
          checked = true
          available = item
          publishRelease()
          return releaseState()
        })
        .catch((e) => {
          throw Error(e.message === 'UPDATE_NO_BASE' ? 'UPDATE_NO_BASE' : 'UPDATE_NETWORK')
        })
        .finally(() => {
          checking = null
        })
    return checking
  }
  async function installRelease(version) {
    if (checking) await checking
    check(
      onlineUpdates && !closeStarted && !installing && !update && available && available.version === version,
      'UPDATE_INVALID'
    )
    installing = true
    percent = 0
    publishRelease()
    try {
      const dest = await releases.downloadBest(
        fetchRelease,
        available,
        current,
        releaseRoot,
        (n) => {
          percent = n
          publishRelease()
        },
        (full) => {
          available = full
          percent = 0
          publishRelease()
        }
      )
      if (closeStarted) return
      await verify(dest, current, true, available.from)
      update = dest
      app.quit()
    } catch (e) {
      installing = false
      percent = null
      publishRelease()
      throw Error(e.message === 'UPDATE_INVALID' ? 'UPDATE_INVALID' : 'UPDATE_NETWORK')
    }
  }
  function show(key) {
    if (!win || win.isDestroyed()) return
    if (win.isMinimized()) win.restore()
    win.show()
    win.focus()
    if (key) send('open', key)
  }
  const icon = nativeImage.createFromPath(path.join(ui, 'icon.png'))
  function emit(name, val) {
    if (name === 'profiles') {
      let n = 0
      for (const p of val) for (const c of p.chats) if (!c.pref.muted) n += Number(c.unread || 0)
      tray?.setToolTip(n ? 'Glom · Непрочитанных ' + n : 'Glom')
      if (process.platform === 'win32' && win && !win.isDestroyed())
        win.setOverlayIcon(n ? badge(n) : null, n ? String(n) : '')
    }
    send(name, val)
  }
  function badge(n) {
    // Windows shell overlay. The label is also announced by the tray tooltip.
    const b = Buffer.alloc(32 * 32 * 4)
    for (let y = 0; y < 32; y++)
      for (let x = 0; x < 32; x++) {
        const i = 4 * (32 * y + x),
          d = Math.hypot(x - 15.5, y - 15.5)
        if (d <= 15) {
          b[i] = d > 13 ? 230 : 103
          b[i + 1] = d > 13 ? 255 : 116
          b[i + 2] = d > 13 ? 250 : 238
          b[i + 3] = 255
        }
      }
    return nativeImage.createFromBitmap(b, { width: 32, height: 32 })
  }
  function notify(p, c, m, reminder = false) {
    if (!reminder && visible()) send('messagePulse', { slot: p.slot })
    if (
      !settings.notify ||
      !Notification.isSupported() ||
      (!reminder && win?.isFocused() && focusedKeys.has(c.key) && atEnd)
    )
      return
    if (!reminder) send('incoming', { key: c.key, slot: p.slot })
    const note = new Notification({
      title: settings.preview ? c.title : 'Glom',
      body: reminder
        ? 'Задачи · Пора вернуться к переписке'
        : settings.preview
          ? p.name + ' · ' + messagePreview(m.body, m.files?.[0]?.kind).slice(0, 170)
          : 'Новое сообщение',
      silent: !settings.sound,
      icon,
    })
    // Some Windows notification backends never emit close for expired toasts.
    if (alerts.size >= 64) alerts.delete(alerts.values().next().value)
    alerts.add(note)
    note.once('failed', () => alerts.delete(note))
    note.once('close', () => alerts.delete(note))
    note.once('click', () => {
      alerts.delete(note)
      if (reminder) {
        show()
        send('task', { slot: p.slot, key: c.key })
      } else show(c.key)
    })
    note.show()
  }
  const svc = new Service({
    vault,
    resources,
    emit,
    notify,
    open,
    resolveProxy: (url) => session.defaultSession.resolveProxy(url),
  })
  const agent = createAgentServer({
    snapshot: () =>
      svc
        .snapshot()
        .filter((a) => a.ready)
        .map((a) => ({ ...a, chats: a.chats.map(({ pref, ...c }) => c) })),
    call: (slot, op, input) => svc.call(slot, op, input),
  })
  const agentState = () => ({
    running: agent.running,
    exists: !!agents.token,
    auto: !!agents.auto,
    directSend: !!agents.directSend,
    node: path.join(resources, 'telegram', 'node.exe'),
    script: path.join(resources, 'agents', 'stdio.cjs'),
  })
  let agentError = vault.interrupted,
    changingAccess = false
  if (agents.auto && agents.token)
    try {
      await agent.start(agents)
    } catch {
      agentError = true
    }
  // Keep tray state explicit even when Chromium throttles background rendering.
  const visible = () => !!win && !win.isDestroyed() && !win.isMinimized() && win.isVisible()
  const focused = () => visible() && win.isFocused()
  function menu() {
    tray.setContextMenu(
      Menu.buildFromTemplate([
        { label: 'Открыть Glom', click: () => show() },
        {
          label: 'Уведомления',
          type: 'checkbox',
          checked: settings.notify,
          click: (i) => {
            settings.notify = i.checked
            vault.save()
            send('settings', settings)
          },
        },
        {
          label: 'Настройки',
          click: () => {
            show()
            send('preferences')
          },
        },
        { type: 'separator' },
        { label: 'Выйти из Glom', click: () => app.quit() },
      ])
    )
  }
  function create() {
    win = new BrowserWindow({
      width: 1220,
      height: 820,
      minWidth: 890,
      minHeight: 610,
      show: false,
      frame: false,
      thickFrame: false,
      roundedCorners: true,
      hasShadow: true,
      icon,
      title: 'Glom',
      backgroundColor: '#000000',
      webPreferences: {
        preload: path.join(__dirname, 'preload.cjs'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
        webviewTag: false,
        backgroundThrottling: true,
        spellcheck: false,
        devTools: !app.isPackaged,
      },
    })
    win.setMenu(null)
    const wc = win.webContents
    wc.setWindowOpenHandler(() => ({ action: 'deny' }))
    wc.on('will-navigate', (e) => e.preventDefault())
    wc.on('will-attach-webview', (e) => e.preventDefault())
    win.on('close', (e) => {
      if (quitting) return
      e.preventDefault()
      if (settings.tray) win.hide()
      else app.quit()
    })
    for (const e of [
      'maximize',
      'unmaximize',
      'focus',
      'blur',
      'show',
      'hide',
      'restore',
      'minimize',
      'enter-full-screen',
      'leave-full-screen',
    ])
      win.on(e, () =>
        send('frame', {
          visible: visible(),
          focused: focused(),
          max: win.isMaximized(),
          full: e === 'enter-full-screen' || (e !== 'leave-full-screen' && win.isFullScreen()),
        })
      )
    win.once('ready-to-show', () => {
      if (!process.argv.includes('--tray') || !vault.data.profiles.some((p) => p.ready)) show()
    })
    wc.on('render-process-gone', () => {
      if (!quitting) win.reload()
    })
    win.loadFile(file)
  }
  const okMedia = (wc, permission, detail) =>
    wc === win?.webContents &&
    permission === 'media' &&
    wc.getURL() === url &&
    !(detail.mediaTypes || []).includes('video') &&
    detail.mediaType !== 'video'
  session.defaultSession.setPermissionRequestHandler((wc, p, cb, d) => cb(okMedia(wc, p, d)))
  session.defaultSession.setPermissionCheckHandler((wc, p, _, d) => okMedia(wc, p, d))
  session.defaultSession.on('will-download', (e) => e.preventDefault())
  Menu.setApplicationMenu(null)
  if (process.platform === 'win32' && app.isPackaged) {
    const file = path.join(
      app.getPath('appData'),
      'Microsoft',
      'Windows',
      'Start Menu',
      'Programs',
      'Glom.lnk'
    )
    shell.writeShortcutLink(file, 'create', {
      target: process.execPath,
      description: 'Glom',
      appUserModelId: appid,
      icon: process.execPath,
      iconIndex: 0,
    })
  }
  tray = new Tray(icon.resize({ width: 32, height: 32 }))
  tray.setToolTip('Glom')
  tray.on('click', () => show())
  menu()
  app.on('activate', () => show())
  app.on('second-instance', () => show())
  // A separate modal surface leaves the chat's normal and maximized bounds untouched.
  let viewer
  function openViewer(data) {
    check(!viewer && !closeStarted && typeof data.title === 'string', 'BUSY')
    check(
      data.video
        ? data.bytes instanceof Uint8Array && data.bytes.length <= 36 * 1024 * 1024
        : typeof data.src === 'string' &&
            data.src.length <= 48 * 1024 * 1024 &&
            /^data:image\/(png|jpeg|webp|gif);base64,/.test(data.src)
    )
    const bounds = require('electron').screen.getDisplayMatching(win.getBounds()).bounds
    const child = new BrowserWindow({
      ...bounds,
      parent: win,
      modal: true,
      show: false,
      fullscreen: true,
      frame: false,
      thickFrame: false,
      backgroundColor: '#000000',
      autoHideMenuBar: true,
      webPreferences: {
        preload: path.join(__dirname, 'preload.cjs'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
        webviewTag: false,
        devTools: !app.isPackaged,
        autoplayPolicy: 'no-user-gesture-required',
      },
    })
    child.setMenu(null)
    child.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    child.webContents.on('will-navigate', (e) => e.preventDefault())
    child.webContents.once('render-process-gone', () => {
      if (!child.isDestroyed()) child.destroy()
    })
    return new Promise((resolve, reject) => {
      viewer = { child, data }
      child.once('closed', () => {
        const result = viewer?.result
        viewer = null
        resolve(result)
      })
      child.once('ready-to-show', () => {
        if (!child.isDestroyed()) child.show()
      })
      child.loadFile(file, { hash: 'viewer' }).catch(() => {
        reject(Error('MEDIA_UNAVAILABLE'))
        if (!child.isDestroyed()) child.destroy()
      })
    })
  }
  async function handle(name, p) {
    switch (name) {
      case 'checkRelease':
        return checkRelease()
      case 'installRelease':
        return installRelease(p.version)
      case 'get':
        return {
          profiles: svc.snapshot(),
          links: vault.data.links,
          settings,
          version: current,
          core: require('./component.cjs').core,
          release: releaseState(),
          agent: { ...agentState(), error: agentError },
          frame: { visible: visible(), focused: focused(), max: win.isMaximized(), full: win.isFullScreen() },
        }
      case 'viewerOpen':
        return openViewer(p)
      case 'viewerDismiss':
        viewer?.child.destroy()
        return
      case 'frame':
        switch (p) {
          case 'close':
            win.close()
            break
          case 'min':
            win.minimize()
            break
          case 'max':
            if (win.isFullScreen()) win.setFullScreen(false)
            else if (win.isMaximized()) win.unmaximize()
            else win.maximize()
            break
          case 'full':
            win.setFullScreen(!win.isFullScreen())
            break
          case 'quit':
            app.quit()
            break
        }
        return
      case 'threadDraft': {
        const keys = JSON.parse(p.thread)
        check(
          Array.isArray(keys) &&
            keys.length >= 2 &&
            keys.length <= 3 &&
            keys.every((k) => typeof k === 'string' && k.length < 2048)
        )
        const drafts = (vault.data.threadDrafts ??= {})
        if (p.text === undefined) return drafts[p.thread] || {}
        check(typeof p.text === 'string' && p.text.length <= 100000 && keys.includes(p.to))
        if (p.text) drafts[p.thread] = { text: p.text, to: p.to }
        else delete drafts[p.thread]
        vault.save()
        return
      }
      case 'contactLinks': {
        const { manual, blocked } = p
        for (const pairs of [manual, blocked])
          check(
            Array.isArray(pairs) &&
              pairs.length <= 10000 &&
              pairs.every(
                (pair) =>
                  Array.isArray(pair) &&
                  pair.length === 2 &&
                  pair.every((k) => typeof k === 'string' && k.length < 2048)
              )
          )
        const old = vault.data.links
        vault.data.links = { manual, blocked }
        try {
          vault.save()
        } catch (e) {
          vault.data.links = old
          throw e
        }
        return vault.data.links
      }
      case 'view':
        focusedKeys = new Set([p.key, ...(p.keys || []).slice(0, 3)])
        atEnd = !!p.bottom
        return
      case 'create': {
        const a = vault.add(p)
        svc.attach(a)
        svc.publish()
        return a.slot
      }
      case 'folder':
        return svc.folder(p)
      case 'profile': {
        const a = svc.get(p.slot).p
        if (p.color && /^#[a-f0-9]{6}$/i.test(p.color)) a.color = p.color
        if (p.name?.trim()) a.name = p.name.trim().slice(0, 48)
        vault.save()
        svc.publish()
        return
      }
      case 'discard':
        return svc.remove(p.slot, { unfinishedOnly: true })
      case 'remove':
        return svc.remove(p.slot)
      case 'auth':
        return svc.auth(p.slot, p.input)
      case 'verify':
        return svc.auth(p.slot, { op: 'answer', fields: { captchaToken: await verifyMAX(win, p.url) } })
      case 'call':
        if (p.op === 'markRead')
          check(focused() && atEnd && focusedKeys.has(p.input.key) && settings.autoRead, 'NOT_VISIBLE')
        return svc.call(p.slot, p.op, p.input)
      case 'avatar':
        return svc.avatar(p.slot, p.key)
      case 'voiceCache':
        return { generation: svc.previewGeneration, text: await svc.transcript({ ...p, wav: null }) }
      case 'cancelTranscript':
        return svc.cancelTranscript(p)
      case 'transcript':
        return svc.transcript(p)
      case 'pref':
        return svc.preference(p.slot, p.key, p.action, p.value)
      case 'refresh': {
        const a = svc.get(p.slot)
        a.lastCheck = 0
        svc.tick(a)
        return svc.refresh(a)
      }
      case 'setting': {
        check(Object.hasOwn(defaults, p.key) && typeof p.value === typeof defaults[p.key])
        const colors = ['default', 'mint', 'blue', 'purple', 'rose', 'sand', 'gray']
        const options = {
          cacheDays: [1, 7, 30, 90, 0],
          cacheLimit: [64, 128, 256, 512, 1024],
          incomingColor: colors,
          outgoingColor: colors,
          updateMinutes: releases.intervals,
          accent: Object.keys(require('./accents.cjs')),
          theme: ['system', 'dark', 'light'],
          density: ['normal', 'compact'],
          wallpaper: ['off', 'orbit', 'quiet', 'sparks'],
          favoriteRows: [1, 2, 3, 4, 5],
          chatWidth: ['icons', 'min', 'max'],
          language: ['auto', 'ru', 'en'],
          scale: [90, 100, 110, 120],
        }
        if (p.key === 'wallIntensity') check(Number.isInteger(p.value) && p.value >= 0 && p.value <= 100)
        if (options[p.key]) check(options[p.key].includes(p.value))
        if (p.key === 'startup')
          app.setLoginItemSettings({ openAtLogin: p.value, name: 'Glom', args: ['--tray'] })
        settings[p.key] = p.value
        if (['cacheDays', 'cacheLimit'].includes(p.key)) await maintain('auto')
        vault.save()
        menu()
        send('settings', settings)
        if (onlineUpdates && p.key === 'updateMinutes') schedule.reset(p.value)
        return
      }
      case 'cacheUsage':
        return maintain('report')
      case 'clear':
        svc.clearPreviews()
        send('clear')
        return maintain('clear')
      case 'agent': {
        check(focused(), 'NOT_VISIBLE')
        if (p.action === 'copy') {
          check(agents.token)
          const t = agents.token
          clipboard.writeText(t)
          setTimeout(() => {
            if (clipboard.readText() === t) clipboard.clear()
          }, 60000).unref()
        } else {
          check(!changingAccess && ['auto', 'on', 'off', 'renew', 'direct', 'revoke'].includes(p.action))
          const active = agent.running
          check(active || p.action !== 'direct')
          const next = { ...agents }
          if (p.action === 'auto') {
            check(active || !p.value)
            next.auto = p.value === true
          }
          if (p.action === 'off') next.auto = false
          if (p.action === 'renew' || (p.action === 'on' && !next.token))
            next.token = crypto.randomBytes(32).toString('base64')
          if (p.action === 'direct') next.directSend = p.value === true
          if (p.action === 'revoke') {
            delete next.token
            next.auto = false
            next.directSend = false
          }
          changingAccess = true
          try {
            // stop() invalidates the listener synchronously. Commit before reopening.
            const stopping = p.action === 'auto' ? undefined : agent.stop()
            vault.saveAgents(next)
            await stopping
            if (p.action === 'on' || (active && ['direct', 'renew'].includes(p.action)))
              await agent.start(agents)
            agentError = false
          } catch (e) {
            await agent.stop()
            agentError = true
            throw e
          } finally {
            changingAccess = false
          }
        }
        return agentState()
      }
      case 'copyPair': {
        check(focused() && typeof p === 'string' && /^[a-z0-9 -]{6,24}$/i.test(p))
        const code = p.replace(/[ -]/g, '')
        check(code.length === 8)
        clipboard.writeText(code)
        setTimeout(() => {
          if (clipboard.readText() === code) clipboard.clear()
        }, 60000).unref()
        return
      }
      case 'copy':
        check(focused() && typeof p === 'string' && p.length <= 100000)
        clipboard.writeText(p)
        return
      case 'external': {
        const u = new URL(p)
        check(['https:', 'http:'].includes(u.protocol) && !u.username && !u.password)
        return shell.openExternal(u.href)
      }
      case 'save': {
        const name =
          String(p.name || 'Вложение')
            .replace(/[\u202A-\u202E\u2066-\u2069]/g, '')
            .replace(/[\x00-\x1f<>:"/\\|?*]/g, '_')
            .replace(/^[. ]+|[. ]+$/g, '') || 'Вложение'
        const result = await dialog.showSaveDialog(win, {
          defaultPath: path.join(app.getPath('downloads'), name),
        })
        if (result.canceled) return false
        const media = await svc.call(p.slot, 'download', { key: p.key, id: p.id, index: p.index })
        await fs.promises.writeFile(result.filePath, Buffer.from(media.base64, 'base64'))
        return true
      }
      case 'upgrade': {
        check(!installing && !update, 'BUSY')
        const result = await dialog.showOpenDialog(win, {
          title: 'Установить обновление Glom',
          filters: [{ name: 'Установщик Glom', extensions: ['exe'] }],
          properties: ['openFile'],
        })
        if (result.canceled) return
        const src = result.filePaths[0],
          dir = await releases.stagingDir(releaseRoot)
        const dest = path.join(dir, 'offline.exe')
        try {
          for (const ext of ['', '.json']) await fs.promises.copyFile(src + ext, dest + ext)
          const info = await verify(dest, app.getVersion())
          const yes = await dialog.showMessageBox(win, {
            message: 'Установить Glom ' + info.version + '?',
            detail: 'Приложение закроется. Ваши профили и история сохранятся.',
            buttons: ['Установить', 'Отмена'],
            cancelId: 1,
          })
          if (!yes.response) {
            update = dest
            app.quit()
            return
          }
        } catch {
          throw Error('UPDATE_INVALID')
        } finally {
          if (!update) await fs.promises.rm(dir, { recursive: true, force: true })
        }
        return
      }
      default:
        throw Error('INVALID_OPERATION')
    }
  }
  ipcMain.handle('glom', async (event, name, p) => {
    try {
      if (viewer && event.sender === viewer.child.webContents) {
        check(
          event.senderFrame === event.sender.mainFrame && event.senderFrame.url === url + '#viewer',
          'INVALID_ORIGIN'
        )
        if (name === 'viewerData') {
          const result = viewer.data
          viewer.data = null
          return { result }
        }
        check(name === 'viewerExit', 'INVALID_OPERATION')
        viewer.result = p
        viewer.child.destroy()
        return {}
      }
      check(
        event.sender === win.webContents &&
          event.senderFrame === win.webContents.mainFrame &&
          event.senderFrame.url === url,
        'INVALID_ORIGIN'
      )
      return { result: await handle(name, p) }
    } catch (e) {
      return { error: safeCode(e) }
    }
  })
  app.on('before-quit', (e) => {
    if (quitting) return
    e.preventDefault()
    if (closeStarted) return
    closeStarted = true
    viewer?.child.destroy()
    Promise.race([
      Promise.allSettled([agent.stop(), svc.close()]),
      new Promise((res) => setTimeout(res, 8000)),
    ]).finally(() => {
      quitting = true
      tray.destroy()
      if (update) {
        const child = spawn(update, installing ? ['/S', '/PVUPDATE'] : [], {
          detached: true,
          windowsHide: installing,
          stdio: 'ignore',
          cwd: path.dirname(update),
        })
        child.once('error', () =>
          dialog.showErrorBox(
            'Glom',
            'Не удалось запустить установщик. Откройте Glom и повторите обновление.'
          )
        )
        child.unref()
      }
      app.quit()
    })
  })
  // Clean previous staging directories before accepting new downloads.
  if (onlineUpdates) await releases.clean(releaseRoot).catch(() => {})
  create()
  svc.start()
  if (onlineUpdates) {
    if (!closeStarted) {
      schedule.reset(settings.updateMinutes)
      app.once('before-quit', schedule.stop)
      checkRelease().catch(() => {})
    }
  }
  const clean = () => maintain('auto').catch(() => {})
  clean()
  const taskTimer = setInterval(() => {
    try {
      svc.dueTasks()
    } catch {
      console.warn('Не удалось обработать напоминание')
    }
  }, 5000)
  taskTimer.unref()
  app.once('before-quit', () => clearInterval(taskTimer))
  const cleanupTimer = setInterval(clean, 15 * 60 * 1000)
  cleanupTimer.unref()
  app.once('before-quit', () => clearInterval(cleanupTimer))
}
module.exports = { boot }
function launch(devResources) {
  app.setAppUserModelId(appid)
  if (!app.requestSingleInstanceLock()) app.quit()
  else
    app
      .whenReady()
      .then(() => boot({ resources: app.isPackaged ? process.resourcesPath : devResources }))
      .catch((err) => {
        dialog.showErrorBox(
          'Glom',
          'Не удалось открыть приложение. Проверьте доступ к локальному профилю Windows. Данные сохранены. (' +
            safeCode(err) +
            ')'
        )
        app.quit()
      })
}

module.exports.launch = launch
