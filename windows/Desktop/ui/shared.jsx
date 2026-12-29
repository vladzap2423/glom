import { Viewer } from './Viewer'
import { useEffect, useRef, useState } from 'react'
import { X, Minus, Square, Copy, Check, LoaderCircle } from 'lucide-react'
export const { subscribe } = window.glom
export async function invoke(name, payload) {
  const { result, error } = await window.glom.invoke(name, payload)
  if (error) throw Error(error)
  return result
}
export const sdk = (slot, op, input = {}) => invoke('call', { slot, op, input })
export const services = ['MAX', 'WhatsApp', 'Telegram']
export const palette = [
  '#1482ef',
  '#20b969',
  '#289cd9',
  '#9362da',
  '#14b897',
  '#ed8657',
  '#d7518a',
  '#607bcf',
  '#b98d25',
  '#4b9eb2',
]
export function errorText(e) {
  const code = e?.message || e
  const msg = {
    FAVORITE_LIMIT: 'Максимум 10 избранных чатов. Сначала открепите один из них.',
    CONTACT_UNAVAILABLE: 'Контакт не найден или его настройки ограничивают поиск.',
    CONTACT_CHANGED: 'Данные контакта изменились. Повторите поиск.',
    CONTACT_OFFLINE: 'Для добавления контакта нужно восстановить соединение.',
    CONTACT_REJECTED: 'Мессенджер отклонил добавление контакта.',
    CONTACT_LIMIT: 'Слишком много запросов. Повторите позже.',
    INVALID_PHONE: 'Введите номер с кодом страны.',
    WA_PROXY: 'Проверьте настройки прокси Windows. Поддерживаются HTTP, HTTPS и SOCKS5.',
    WA_CONNECT: 'Не удалось подключиться к WhatsApp. Проверьте сеть и прокси Windows.',
    NOT_AUTHORIZED: 'Войдите в аккаунт ещё раз.',
    TELEGRAM_CONFIG: 'Проверьте API ID и API Hash.',
    NO_SPEECH: 'Не удалось разобрать речь.',
    INVALID_INPUT: 'Проверьте введённые данные.',
    MAX_FORWARD_SOURCE: 'Исходное сообщение недоступно. Обновите переписку.',
    MAX_FORWARD_TARGET: 'Чат получателя недоступен. Обновите список чатов.',
    MAX_LIMIT: 'Слишком много запросов к MAX. Попробуйте позже.',
    MAX_FORWARD_MISSING: 'MAX не нашёл сообщение или чат.',
    MAX_FORWARD_FORMAT: 'MAX не принял формат пересылки.',
    MAX_FORWARD_DENIED: 'MAX запретил эту пересылку.',
    MAX_FORWARD_REJECTED: 'MAX отклонил пересылку без уточнения причины.',
    SEND_UNCONFIRMED: 'Отправка не подтверждена. Проверьте чат перед повтором.',
    INVALID_CHAT: 'Чат недоступен для этого аккаунта.',
    TOO_LARGE: 'Можно отправить файл до 24 МБ.',
    CLOSED: 'Связь с аккаунтом прервалась. Проверьте историю перед повтором.',
    MAX_VERIFY_CANCEL: 'Проверка закрыта. Можно открыть её ещё раз.',
    MAX_VERIFY_NETWORK: 'Не удалось загрузить проверку MAX. Повторите или войдите по QR-коду.',
    UPDATE_NETWORK: 'Не удалось получить обновление с GitHub. Повторите позже.',
    UPDATE_INVALID: 'Обновление не прошло проверку. Выберите более новую версию с файлом подписи рядом.',
    BUSY: 'Идёт синхронизация. Попробуйте ещё раз.',
    OFFLINE: 'Нет связи с мессенджером.',
    LOGIN_REQUIRED: 'Нужно войти снова.',
    MAX_NUMBER: 'Проверьте номер с кодом страны.',
    MAX_PASSWORD: 'Проверьте пароль MAX.',
    MAX_READ_CONNECTION: 'Нет связи с MAX. Отметка будет повторена после подключения.',
    TELEGRAM_PASSWORD_HASH_INVALID: 'Неверный пароль Telegram.',
    TELEGRAM_PHONE_CODE_INVALID: 'Код Telegram не подходит.',
    NOT_FOUND: 'Контакт не найден.',
    cooldown: 'Запрос уже отправлен. Подождите 30 секунд.',
    invalid_cursor: 'Сначала обновите историю чата.',
  }[code]
  return (
    msg || 'Не удалось выполнить действие.' + (/^[A-Z_0-9]{2,64}$/.test(code) ? ' (' + code + ')' : '')
  )
}
export const date = (n) => new Date(n)
export const clock = (t) =>
  t ? date(t).toLocaleTimeString('ru', { hour: '2-digit', minute: '2-digit' }) : ''
export function stamp(t) {
  return !t
    ? ''
    : date(t).toDateString() === new Date().toDateString()
      ? clock(t)
      : date(t).toLocaleDateString('ru', { day: 'numeric', month: 'short' }).replace('.', '')
}
export function duration(sec) {
  return Math.floor(sec / 60) + ':' + String(Math.floor(sec % 60) || 0).padStart(2, '0')
}
export const own = (m) => m.outgoing === true || m.author === 'Вы'
export const accountName = (p) => [p.name, p.phone].filter(Boolean).join(' · ')
export const chatTitle = (c) => c.nickname || c.title || 'Без имени'
export const toast = (text) => window.dispatchEvent(new CustomEvent('notice', { detail: text }))
export const fail = (e) => toast(errorText(e))
export function Button({ title, children, className = '', ...opts }) {
  return (
    <button type="button" className={'icon ' + className} title={title} aria-label={title} {...opts}>
      {children}
    </button>
  )
}
export const Spin = () => <LoaderCircle className="spin" />
export function Logo({ p, size = 40 }) {
  const c = p.color || palette[services.indexOf(p.source)]
  return (
    <span className="logo" style={{ width: size, height: size, '--c': c }}>
      <img src={p.source.toLowerCase() + '.svg'} alt={p.source} />
    </span>
  )
}
export function Brand() {
  return (
    <span className="brand">
      <svg aria-hidden="true" className="brandMark" viewBox="0 0 64 64">
        <path d="M53 18 44 25Q40 19 32 19C14 19 14 44 32 44Q41 44 43 37H31V28H55V33Q55 54 32 54H27L15 61V48C1 36 8 8 32 8Q46 8 53 18Z" />
      </svg>
      Glom
    </span>
  )
}
export function Chrome({ frame, login }) {
  return (
    <header
      className={'chrome ' + (login ? 'over' : '')}
      onDoubleClick={(e) => {
        if (e.target === e.currentTarget) invoke('frame', 'max')
      }}
    >
      {!login && <Brand />}
      <div className="controls">
        <Button title="Свернуть" onClick={() => invoke('frame', 'min')}>
          <Minus />
        </Button>
        <Button
          title={frame.max || frame.full ? 'Восстановить' : 'Развернуть'}
          onClick={() => invoke('frame', 'max')}
        >
          {frame.max || frame.full ? <Copy /> : <Square />}
        </Button>
        <Button title="Закрыть" className="close" onClick={() => invoke('frame', 'close')}>
          <X />
        </Button>
      </div>
    </header>
  )
}
const pending = [],
  avatars = new Map(),
  visibleAvatars = new WeakMap()
const refreshMs = 15 * 60 * 1000
let avatarLimit = 240
export function setAvatarBudget(low) {
  avatarLimit = low ? 60 : 240
  while (avatars.size > avatarLimit) avatars.delete(avatars.keys().next().value)
}
const avatarObserver = new IntersectionObserver((entries) => {
  for (const entry of entries) visibleAvatars.get(entry.target)?.(entry.isIntersecting)
})
function rememberAvatar(key, image) {
  avatars.delete(key)
  if (avatars.size >= avatarLimit) avatars.delete(avatars.keys().next().value)
  avatars.set(key, { image, at: Date.now() })
}
let loading = 0
function next() {
  if (pending.length && loading < 3) {
    const job = pending.shift()
    if (!job.active) return next()
    loading++
    invoke('avatar', job.data)
      .then((image) => {
        if (image && job.active) job.done(image)
      })
      .catch(() => {})
      .finally(() => {
        loading--
        next()
      })
  }
}
subscribe((name, val) => {
  if (name === 'clear') avatars.clear()
  if (name === 'avatar') rememberAvatar(val.key, val.image)
})
export function Avatar({ c, p, size = 45, viewable = false, badge = true }) {
  const [large, zoom] = useState(false)
  const ref = useRef(),
    key = c.key,
    title = chatTitle(c)
  const [image, setImage] = useState(avatars.get(key)?.image)
  useEffect(() => {
    let job, timer, visible = false
    const node = ref.current
    setImage(avatars.get(key)?.image)
    function update(img) {
      rememberAvatar(key, img)
      if (visible) setImage(img)
    }
    function load() {
      const cached = avatars.get(key)
      const remaining = cached && refreshMs - (Date.now() - cached.at)
      if (remaining > 0) {
        setImage(cached.image)
        timer = setTimeout(load, remaining)
        return
      }
      job = { active: true, data: { key, slot: p.slot }, done: update }
      pending.push(job)
      next()
      timer = setTimeout(load, refreshMs)
    }
    visibleAvatars.set(node, (show) => {
      visible = show
      clearTimeout(timer)
      if (job) job.active = false
      if (!show) return
      if (avatars.has(key)) load()
      else timer = setTimeout(load, 100)
    })
    avatarObserver.observe(node)
    const unsub = subscribe((name, v) => {
      if (name === 'avatar' && key === v.key && p.slot === v.slot) update(v.image)
      if (name === 'clear') {
        if (job) job.active = false
        setImage(null)
      }
    })
    return () => {
      avatarObserver.unobserve(node)
      visibleAvatars.delete(node)
      clearTimeout(timer)
      unsub()
      if (job) job.active = false
    }
  }, [key, p.connected])
  const initials =
    title
      .replace(/[^\p{L}\p{N} ]/gu, '')
      .trim()
      .split(/\s+/)
      .slice(0, 2)
      .map((s) => s[0])
      .join('')
      .toUpperCase() || '•'
  const hue = [...title].reduce((n, ch) => ((n * 31) % 360) + ch.codePointAt(0), 0) % 360
  return (
    <span
      ref={ref}
      className="avatar"
      {...(viewable && image
        ? {
            role: 'button',
            tabIndex: 0,
            title: 'Открыть фото контакта',
            onClick: (e) => {
              e.stopPropagation()
              zoom(true)
            },
            onKeyDown: (e) => {
              if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault()
                zoom(true)
              }
            },
          }
        : {})}
      style={{ width: size, height: size, fontSize: size * 0.35, '--h': hue }}
    >
      {image ? (
        <img
          className="face"
          alt=""
          src={'data:image/jpeg;base64,' + image}
          onError={() => setImage(null)}
        />
      ) : (
        initials
      )}
      {large && image && (
        <Viewer src={'data:image/jpeg;base64,' + image} title={title} close={() => zoom(false)} />
      )}
      {badge && (
        <span className="badge" title={accountName(p)}>
          <Logo p={p} size={size * 0.39} />
        </span>
      )}
    </span>
  )
}
export function Toggle({ label, description, value, onChange, disabled }) {
  return (
    <label className="setting">
      <span>
        {label}
        {description && <small>{description}</small>}
      </span>
      <input
        type="checkbox"
        role="switch"
        checked={!!value}
        disabled={disabled}
        onChange={(e) => onChange(e.target.checked)}
      />
    </label>
  )
}
export function Dialog({ title, close, children, wide = false }) {
  const ref = useRef()
  useEffect(() => {
    const d = ref.current
    d.showModal()
    return () => d.close()
  }, [])
  return (
    <dialog
      ref={ref}
      className={wide ? 'wide' : ''}
      onCancel={(e) => {
        e.preventDefault()
        close()
      }}
      onClick={(e) => {
        if (e.target === ref.current) close()
      }}
    >
      <div className="panel">
        <div className="panelTitle">
          <h2>{title}</h2>
          <Button title="Закрыть диалог" onClick={close}>
            <X />
          </Button>
        </div>
        {children}
      </div>
    </dialog>
  )
}
export function Confirm({ title, text, action, accept, close, danger = true }) {
  const [busy, set] = useState(false),
    [err, error] = useState('')
  return (
    <Dialog title={title} close={close}>
      <p>{text}</p>
      {err && <p className="error">{err}</p>}
      <div className="actions">
        <button className="ghost" onClick={close}>
          Отмена
        </button>
        <button
          className={danger ? 'danger' : 'primary'}
          disabled={busy}
          onClick={async () => {
            set(true)
            try {
              await accept()
              close()
            } catch (e) {
              error(errorText(e))
              set(false)
            }
          }}
        >
          {action}
        </button>
      </div>
    </Dialog>
  )
}
