const { app } = require('electron')
const path = require('node:path')
const fs = require('node:fs')
const base = process.env.GLOM_SCROLL_TEST === 'base' ? '../out/windows-clean-0948/resources/app.asar/app' : '../app'
const { Vault } = require(base + '/core.cjs')
const { boot } = require(base + '/main.cjs')
const root = process.env.PV_UI_TEMP
if (!root || !path.basename(root).startsWith('glom-test-'))
  throw Error('Missing isolated test directory')
app.setPath('userData', root)
if (process.env.PV_FIXTURE === 'login') {
  const { clipboard } = require('electron')
  // Keep the OS clipboard untouched and advance only the pairing expiry timer.
  let contents = ''
  const schedule = global.setTimeout
  global.pairCopies = 0
  clipboard.writeText = (value) => {
    global.pairCopies++
    contents = value
    global.correctPair = value === 'ABCDEFGH'
    global.setTimeout = (fn, ms, ...args) => {
      if (ms !== 60000) return schedule(fn, ms, ...args)
      global.setTimeout = schedule
      global.expirePair = (replace) => {
        if (replace) contents = 'other'
        fn()
        return contents === (replace ? 'other' : '')
      }
      return { unref() {} }
    }
  }
  clipboard.readText = () => contents
  clipboard.clear = () => {
    contents = ''
  }
}
const storage = {
  isEncryptionAvailable: () => true,
  encryptString: (t) => Buffer.from(t),
  decryptString: (b) => b.toString(),
}
const speech = process.env.PV_VOICE_TEST_JFK && process.env.PV_VOICE_NATIVE
const history = new Map(),
  drafts = new Map()
const desks = [
  'Вера Мельникова',
  'Планирование',
  'Олег Миронов',
  'Команда проекта',
  'Алексей',
  'Дом',
  'Катя Власова',
  'Семейный чат',
  'Надежда',
]
const snippets = [
  'Договорились, до завтра!',
  'Встречаемся в 12, всё в силе',
  'Пришлю вечером',
  'Новая презентация',
  'Отлично получилось',
  'Кто купит молоко?',
  'Спасибо 💚',
  'Суббота всем подходит?',
  'Мы на месте',
]
const now = Date.now() - 40000
global.calls = []
if(process.env.GLOM_CONTACTS){
  const clipboard=require('electron').clipboard
  clipboard.writeText=value=>{global.copied=value}
}
if (process.env.PV_FIXTURE === 'chats') {
  const { Notification } = require('electron')
  Notification.isSupported = () => true
  Notification.prototype.show = function () {
    global.mockNotice = this
  }
}
async function open(p) {
  const key = (n) => JSON.stringify([p.source, p.slot, String(n)])
  const first = p.name === 'Работа' ? 0 : p.name === 'Личный' ? 1 : 2
  const rooms = Array.from({ length: process.env.GLOM_SCROLL_TEST ? 80 : 3 }, (_, i) => {
    const j = i * 3 + first
    const list = Array.from({ length: 108 }, (_, m) => {
      const t = now - 600000 * j - 90000 * m
      const files =
        m === 2
          ? [{ index: 0, kind: 'voice', duration: 8 }]
          : m === 4
            ? [{ index: 0, kind: 'document', size: 752840, name: 'Расписание.pdf' }]
            : []
      const body =
        [
          snippets[j],
          'Супер! Тогда встречаемся у входа.',
          '［Голосовое сообщение］',
          'А во сколько собираемся?',
          '［Расписание.pdf］',
          'Привет! Отправила расписание на выходные.',
        ][m] || 'Сообщение ' + (108 - m) + ' · ' + snippets[(j + m) % snippets.length]
      return {
        key: key(j),
        id: String(108 - m),
        body: m === 5 && process.env.PV_TEST_VIDEO ? 'Видео' : body,
        forwarded: m === 1,
        author: m % 2 ? 'Вы' : desks[j],
        time: t,
        delivery: m % 2 ? 'read' : null,
        files:
          m === 5 && process.env.PV_TEST_VIDEO
            ? [{ index: 0, kind: 'video', size: 50000, duration: 1 }]
            : m === 3
              ? [{ index: 0, kind: 'photo', name: 'Тест' }]
              : files,
        cursor: { t, row: 108 - m },
      }
    })
    if (process.env.PV_TEST_CALLS === '1') {
      const samples = [
        'Аудиозвонок · пропущен',
        'Видеозвонок · 6:40',
        'Аудиозвонок · 1:02:35',
        'Видеозвонок · отменён',
        'Видеозвонок · отклонён',
        'Видеозвонок · обсудим завтра',
        'Звонок',
      ]
      samples.forEach((body, i) => Object.assign(list[i], { body, files: [], forwarded: false }))
    }
    history.set(key(j), list)
    return {
      key: key(j),
      ...(j === 0 ? { personal: true } : {}),
      ...(process.env.GLOM_CONTACTS?{personal:true,contactPhone:j===0||j===1?'+12025550147':''}:{}),
      lastId: '108',
      id: String(j),
      source: p.source,
      title: desks[j] || 'Test ' + j,
      unread: j === 2 ? 3 : 0,
      lastTime: list[0].time,
      preview: snippets[j % snippets.length],
    }
  })
  return {
    close: async () => {},
    call: async (op, x) => {
      global.calls.push([p.name, op, x?.key])
      switch (op) {
        case 'changes':
          if (global.incomingTest && first === 1) {
            global.incomingTest = false
            const c = rooms[0],
              time = Date.now()
            Object.assign(c, { lastId: '109', lastTime: time, unread: 1, preview: 'Тест уведомления' })
            history.get(c.key).unshift({
              key: c.key,
              id: '109',
              author: c.title,
              body: c.preview,
              time,
              cursor: { t: time, row: 109 },
            })
            return { changed: true, cursor: '2' }
          }
          return { changed: !x.since, cursor: x.since || '1' }
        case 'chats':
          return structuredClone(rooms)
        case 'messages': {
          const rows = history.get(x.key)
          if (x.before) await new Promise((r) => setTimeout(r, 80))
          return rows
            .filter((m) => (!x.before || +m.id < x.before.row) && (!x.query || m.body.includes(x.query)))
            .slice(0, x.take)
        }
        case 'status':
          return [{ connected: true }]
        case 'lookupContact':
          return x.phone === '+79910000100'
            ? { ok: true, contactId: 'fixture', title: 'Тестовый контакт' }
            : { ok: false, error: 'INVALID_PHONE' }
        case 'accountPhone':
          return { phone: '+1 202 555 010' + first }
        case 'auth':
          if (p.source === 'WhatsApp' && !p.ready) {
            if (x.op === 'poll') {
              if (!require('electron').BrowserWindow.getAllWindows()[0].isVisible())
                global.trayPoll = true
              return { step: 'wa-link', pairingCode: 'ABCD-EFGH' }
            }
            if (x.fields?.method === 'phone' && x.fields.phone === '+79910000100')
              return { step: 'connecting', wait: true }
          }
          if (p.source === 'Telegram' && x.op === 'begin' && [1, 2].includes(p.apiId)) {
            const stage =
              p.apiId === 1 ? 'initial' : p.apiHash === 'a'.repeat(32) ? 'changed-id' : 'changed-hash'
            return { step: 'phone', error: 'TELEGRAM_CONFIG', note: 'fixture-' + stage }
          }
          if (p.source === 'MAX' && !p.ready) {
            if (x.fields?.method === 'phone')
              return {
                step: 'max-code',
                codeLength: 4,
                retryAfterMs: 1600,
                requestCountLeft: 1,
                fields: [{ id: 'code', label: 'Код подтверждения' }],
              }
            if (x.fields?.resend === 'true') {
              global.resends = (global.resends || 0) + 1
              throw Error('TIMEOUT')
            }
            if (global.resends && x.op === 'poll') {
              global.recoveries = (global.recoveries || 0) + 1
              return {
                step: 'max-code',
                codeLength: 4,
                requestCountLeft: 0,
                resent: true,
                fields: [{ id: 'code', label: 'Код подтверждения' }],
              }
            }
            if (x.fields?.code && x.fields.code !== '0012') throw Error('INVALID_LENGTH')
          }
          if (x.op === 'answer' && x.fields.code)
            return { step: 'max-password', fields: [{ id: 'password', label: 'Пароль MAX' }] }
          if (x.op === 'answer' && x.fields.password === 'fixture-rejected')
            return { step: 'max-password', error: 'MAX_PASSWORD_INVALID', note: 'Проверьте пароль' }
          return {
            step: x.op === 'answer' ? 'ready' : x.fields?.method === 'qr' ? 'qr' : 'max-code',
            fields: [{ id: 'code', label: 'Код подтверждения' }],
            qr: x.fields?.method === 'qr' ? 'testvalue' : null,
          }
        case 'command':
          if (x.request.op === 'forward') {
            const original = history.get(x.key).find((m) => m.id === x.request.id)
            if (!original || !rooms.some((r) => r.key === x.request.to)) throw Error('INVALID_CHAT')
            if (global.rejectForward === x.request.to) throw Error('MAX_FORWARD_REJECTED')
            global.forwards ??= []
            global.forwards.push(x.request.to)
            return { receipt: 'accepted' }
          }
          throw Error('UNSUPPORTED')
        case 'draft':
          return { text: drafts.get(x.key) || '' }
        case 'saveDraft':
          drafts.set(x.key, x.text)
          return {}
        case 'react': {
          const message = history.get(x.key).find(m => m.id === x.id)
          message.reactions = [{emoji: x.emoji, count: 1}]
          return {reactions: message.reactions}
        }
        case 'send': {
          const t = Date.now()
          history.get(x.key).unshift({
            author: 'Вы',
            time: t,
            body: x.text,
            key: x.key,
            delivery: 'accepted',
            id: '109',
            cursor: { t, row: 109 },
          })
          return { receipt: 'accepted' }
        }
        case 'markRead':
          rooms.find((r) => r.key === x.key).unread = 0
          return { ok: true }
        case 'download':
          if (x.id === '106' && process.env.GLOM_SCROLL_TEST && process.env.GLOM_TEST_SILENCE)
            return { base64: fs.readFileSync(process.env.GLOM_TEST_SILENCE).toString('base64') }
          if (x.id === '103' && process.env.PV_TEST_VIDEO)
            return { base64: fs.readFileSync(process.env.PV_TEST_VIDEO).toString('base64') }
          if (x.id === '105')
            return {
              base64: fs.readFileSync(path.join(__dirname, '../out/ui/icon.png')).toString('base64'),
            }
          if (speech) return { base64: fs.readFileSync(process.env.PV_VOICE_TEST_JFK).toString('base64') }
          throw Error('NOT_FOUND')
        case 'avatar':
          if (process.env.GLOM_INITIALS) return {}
          return {
            base64: fs.readFileSync(path.join(__dirname, '../out/ui/icon.png')).toString('base64'),
          }
        default:
          throw Error('UNSUPPORTED')
      }
    },
  }
}
app
  .whenReady()
  .then(async () => {
    if (!fs.existsSync(path.join(root, 'accounts.v1')) && process.env.PV_FIXTURE === 'chats') {
      const vault = new Vault(root, storage)
      for (const [name, source] of [
        ['Работа', 'MAX'],
        ['Личный', 'WhatsApp'],
        ['Семья', process.env.GLOM_CONTACTS?'Telegram':'MAX'],
      ]) {
        const p = vault.add({ name, source, apiId:42,apiHash:'a'.repeat(32) })
        p.ready = true
        const ref = JSON.stringify([
          'voice',
          JSON.stringify([source, p.slot, String(vault.data.profiles.length - 1)]),
          '106',
          0,
          'ru',
        ])
        if (!speech) vault.cache(p, ref, 'Пример расшифровки голосового сообщения.')
      }
      if (speech) vault.data.settings.language = 'en'
      vault.data.settings.theme = 'dark'
      vault.data.settings.notify = false
      vault.save()
    }
    if (speech) {
      const voice = path.join(root, 'voice')
      fs.mkdirSync(voice, { recursive: true })
      const checksums = require('../voice/checksums.json')
      for (const name of Object.keys(checksums)) {
        const dest = path.join(voice, name)
        if (name.endsWith('.exe')) {
          fs.copyFileSync(process.env.PV_VOICE_NATIVE, dest)
          checksums[name] = require('node:crypto')
            .createHash('sha256')
            .update(fs.readFileSync(dest))
            .digest('hex')
        } else fs.copyFileSync(path.resolve(__dirname, '../../../releases/WinVoice', name), dest)
      }
    }
    await boot({ root, storage, open, resources: root })
  })
  .catch(() => app.exit(3))
