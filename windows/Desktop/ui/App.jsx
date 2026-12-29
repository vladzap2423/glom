import { PhoneInput, validPhone } from './PhoneInput'
import { ChatFolders, FolderStack, FolderEditor, FolderMenu, Count } from './Folders'
import { Beacon, taskTab } from './Beacon'
import { ListChecks } from 'lucide-react'
import { FullViewer } from './Viewer'
import { contacts, channels, thread } from './contacts.mjs'
import { AmbientPattern } from './Wallpaper'
import { Favorites } from './Favorites'
import { setAvatarBudget } from './shared'
import { createRoot } from 'react-dom/client'
import { useEffect, useRef, useState } from 'react'
import {
  EyeOff,
  Eye,
  FolderPlus,
  Inbox,
  Search,
  Plus,
  Settings as Gear,
  SquarePen,
  Pin,
  PinOff,
  Star,
  Bell,
  BellOff,
  Pencil,
  Trash2,
  X,
  RefreshCw,
  MessageCircle,
  SlidersHorizontal,
  ArrowRight,
  ArrowUpCircle,
  ChevronLeft,
  Check,
  LockKeyhole,
} from 'lucide-react'
import {
  invoke,
  subscribe,
  sdk,
  accountName,
  chatTitle,
  errorText,
  fail,
  toast,
  stamp,
  Spin,
  Logo,
  Avatar,
  Button,
  Dialog,
  Confirm,
  Chrome,
} from './shared'
import { Chat } from './Chat'
import { useIncoming } from './Media'
import { Login } from './Login'
import { Settings } from './Settings'
import './ui.css'
import './favorites.css'
import { GlomOrbit } from './GlomOrbit'
function Contact({ profiles, slot, close, choose }) {
  const [id, pick] = useState(slot || profiles[0].slot),
    [phone, set] = useState(''),
    [name, title] = useState(''),
    [found, result] = useState(null),
    [error, err] = useState(''),
    [busy, wait] = useState(false)
  const p = profiles.find((a) => a.slot === id)
  const canLookup = validPhone(phone) || (p?.source === 'Telegram' && /^@[a-zA-Z0-9_]{3,32}$/.test(phone))
  async function submit(e) {
    e.preventDefault()
    if (!canLookup) return
    err('')
    wait(true)
    try {
      const who = phone.startsWith('@') ? { username: phone.slice(1) } : { phone }
      const r = await sdk(id, found ? 'addContact' : 'lookupContact', {
        ...who,
        contactId: found?.contactId,
        name,
      })
      if (!r.ok) throw Error(r.error)
      if (found) {
        await invoke('refresh', { slot: id })
        choose(r.key, id)
        close()
      } else {
        result(r)
        title(r.title || '')
      }
    } catch (e) {
      err(errorText(e))
    } finally {
      wait(false)
    }
  }
  return (
    <Dialog title="Новый чат" close={close}>
      <form className="fields" onSubmit={submit}>
        <label>
          Аккаунт
          <select
            value={id}
            disabled={busy}
            onChange={(e) => {
              pick(e.target.value)
              if (phone.startsWith('@')) set('')
              result(null)
              title('')
              err('')
            }}
          >
            {profiles.map((a) => (
              <option key={a.slot} value={a.slot}>
                {[a.source, a.name?.trim().toLowerCase() === a.source.toLowerCase() ? '' : a.name, a.phone]
                  .filter(Boolean)
                  .join(' · ')}
              </option>
            ))}
          </select>
        </label>
        <label>
          {p?.source === 'Telegram' ? 'Телефон или @имя' : 'Номер телефона'}
          <PhoneInput
            autoFocus
            username={p?.source === 'Telegram'}
            value={phone}
            onValue={(next) => {
              set(next)
              result(null)
              title('')
              err('')
            }}
            disabled={busy}
          />
        </label>
        {found && (
          <label>
            Имя контакта
            <input value={name} onChange={(e) => title(e.target.value)} maxLength={80} />
          </label>
        )}
        {error && <span className="error">{error}</span>}
        <button className="primary" disabled={!canLookup || busy || !p?.connected}>
          {busy ? (
            <Spin />
          ) : !p?.connected ? (
            'Нет соединения'
          ) : found ? (
            'Добавить контакт и открыть чат'
          ) : (
            'Найти контакт'
          )}
        </button>
      </form>
    </Dialog>
  )
}
function Rename({ chat, close }) {
  const [name, set] = useState(chatTitle(chat)),
    [err, error] = useState('')
  return (
    <Dialog title="Имя в Glom" close={close}>
      <form
        className="fields"
        onSubmit={async (e) => {
          e.preventDefault()
          try {
            await sdk(chat.slot, 'setLocalName', { key: chat.key, name })
            close()
          } catch (e) {
            error(errorText(e))
          }
        }}
      >
        <input value={name} autoFocus onChange={(e) => set(e.target.value)} maxLength={80} />
        <small>Оставьте поле пустым, чтобы вернуть исходное имя.</small>
        {err && <p className="error">{err}</p>}
        <button className="primary">Сохранить</button>
      </form>
    </Dialog>
  )
}
function ProfileButton({ p, index, active, select, menu }) {
  const [top, position] = useState(null)
  const name = accountName(p)
  const status = p.connected
    ? 'В сети'
    : p.error === 'LOGIN_REQUIRED'
      ? 'Нужен вход'
      : p.error
        ? 'Нет связи'
        : 'Подключение…'
  const show = (e) =>
    position(Math.min(innerHeight - 108, Math.max(42, e.currentTarget.getBoundingClientRect().top - 14)))
  return (
    <button
      className={'profile ' + (active ? 'current' : '')}
      aria-label={name + ' · ' + status}
      onContextMenu={(e) => {
        position(null)
        menu(e, p)
      }}
      onClick={() => {
        position(null)
        select()
      }}
      onMouseEnter={show}
      onMouseLeave={() => position(null)}
      onFocus={(e) => {
        if (e.currentTarget.matches(':focus-visible')) show(e)
      }}
      onBlur={() => position(null)}
      onKeyDown={(e) => {
        if (e.key === 'Escape') position(null)
      }}
    >
      <Logo p={p} />
      <Count chats={p.chats} />
      {top !== null && (
        <span className="profileHint" role="tooltip" style={{ top }}>
          <strong>
            {p.name}
            {index < 9 && <kbd>Ctrl+{index + 1}</kbd>}
          </strong>
          <span>{p.phone || 'Номер не указан'}</span>
          <small>
            <i className={'dot ' + (p.connected ? 'online' : '')} /> {status}
          </small>
        </span>
      )}
    </button>
  )
}
const widths = ['icons', 'min', 'max']
function saveWidth(value) {
  return invoke('setting', { key: 'chatWidth', value }).catch(fail)
}
function ListDivider({ width, preview }) {
  const drag = useRef(null)
  const index = widths.indexOf(width)
  function target(e) {
    const { x, start } = drag.current
    const dx = e.clientX - x
    const step = Math.abs(dx) < 36 ? 0 : Math.abs(dx) > 250 ? 2 : 1
    return widths[Math.max(0, Math.min(2, start + Math.sign(dx) * step))]
  }
  return (
    <div
      className="listDivider"
      role="separator"
      aria-orientation="vertical"
      aria-label="Ширина списка чатов"
      tabIndex={0}
      aria-valuemin={0}
      aria-valuemax={2}
      aria-valuenow={index}
      aria-valuetext={['Только иконки', 'Минимальная', 'Максимальная'][index]}
      title="Перетащите или нажмите, чтобы изменить ширину списка"
      onKeyDown={(e) => {
        const next = {
          ArrowLeft: Math.max(0, index - 1),
          ArrowRight: Math.min(2, index + 1),
          Home: 0,
          End: 2,
          Enter: (index + 1) % 3,
        }[e.key]
        if (typeof next === 'number') {
          e.preventDefault()
          saveWidth(widths[next])
        }
      }}
      onPointerDown={(e) => {
        if (e.button !== 0 || !e.isPrimary) return
        e.currentTarget.setPointerCapture(e.pointerId)
        drag.current = { x: e.clientX, start: index }
      }}
      onPointerMove={(e) => {
        if (drag.current && e.isPrimary) preview(target(e))
      }}
      onPointerUp={(e) => {
        if (!drag.current || !e.isPrimary) return
        const next =
          Math.abs(e.clientX - drag.current.x) < 5 ? widths[(drag.current.start + 1) % 3] : target(e)
        drag.current = null
        preview(next)
        saveWidth(next).finally(() => preview(null))
      }}
      onLostPointerCapture={() => {
        if (drag.current) {
          drag.current = null
          preview(null)
        }
      }}
    />
  )
}
function App() {
  const [previewWidth, preview] = useState(null)
  const focusSearch = useRef(false)
  function openSearch() {
    if (input.current?.closest('[data-width="icons"]') == null) input.current?.focus()
    else if (input.current) {
      focusSearch.current = true
      saveWidth('min')
    }
  }
  const [state, init] = useState(null),
    [profileList, profiles] = useState([]),
    [release, setRelease] = useState(null),
    [settings, prefs] = useState(null),
    [agent, setAgent] = useState(null),
    [frame, windowState] = useState({}),
    [folderId, folderPick] = useState(''),
    [folderMenu, openFolderMenu] = useState(null),
    [folderChat, setFolderChat] = useState(null),
    [folderEdit, editFolder] = useState(null),
    [incoming, alertChat] = useState(null),
    [tab, route] = useState(''),
    [selected, pick] = useState(''),
    [q, search] = useState(''),
    [filter, mode] = useState('all'),
    [login, auth] = useState(null),
    [config, configure] = useState(false),
    [beacon, showBeacon] = useState(false),
    [contact, add] = useState(false),
    [menu, pop] = useState(null),
    [prompt, confirm] = useState(null),
    [edit, rename] = useState(null),
    [note, show] = useState(''),
    [refresh, reload] = useState(false)
  const input = useRef(),
    timer = useRef(),
    loginSequence = useRef(0)
  const ready = profileList.filter((p) => p.ready)
  const account = ready.find((p) => p.slot === tab)
  const rows = ready.flatMap((p) => p.chats.map((c) => ({ ...c, p })))
  const taskCount = rows.filter((c) => taskTab(c) === 0).length
  const [rules, setRules] = useState({ manual: [], blocked: [] })
  const saveLinks = async (next) => setRules(await invoke('contactLinks', next))
  const all = !account
  const directory = all ? contacts(rows, rules, settings?.autoContacts) : rows
  const chat =
    directory.find((c) =>
      channels(c).some((x) => x.key === selected || (selected && x.alternateKey === selected))
    ) || rows.find((c) => c.key === selected || (selected && c.alternateKey === selected))
  useEffect(() => {
    if (chat && !chat.channels && selected !== chat.key) pick(chat.key)
  }, [selected, chat?.key])
  useEffect(() => setAvatarBudget(settings?.lowPower), [settings?.lowPower])
  const width = previewWidth || settings?.chatWidth || 'min'
  const icons = width === 'icons'
  useEffect(() => {
    if (icons || !focusSearch.current || !input.current) return
    focusSearch.current = false
    input.current?.focus()
  }, [icons])
  const folder = account?.folders?.find((f) => f.id === folderId)
  const members = folder && new Set(folder.keys)
  const incomingChat = rows.find((c) => c.key === incoming?.key && c.unread > 0)
  useEffect(() => {
    if (!incoming) return
    const t = setTimeout(() => alertChat(null), 6500)
    return () => clearTimeout(t)
  }, [incoming])
  function folderContext(e, p, folder) {
    e.preventDefault()
    openFolderMenu({
      p,
      folder,
      x: Math.min(innerWidth - 248, e.clientX),
      y: Math.min(innerHeight - 132, e.clientY),
    })
  }
  const existing = profileList.find((p) => p.slot === login?.slot)
  const loginOpen = !!existing || login?.newAccount || !ready.length
  function choose(key, slot) {
    folderPick('')
    alertChat(null)
    auth(null)
    configure(false)
    add(false)
    showBeacon(false)
    pop(null)
    mode('all')
    search('')
    pick(key)
    if (slot !== undefined) route(slot)
  }
  function navigate(slot) {
    folderPick('')
    route(slot)
    pick('')
    mode('all')
    search('')
  }
  useEffect(() => {
    if (beacon || loginOpen || config || contact || prompt || edit || menu) return
    const switchAccount = (e) => {
      if (
        e.defaultPrevented ||
        e.repeat ||
        e.isComposing ||
        e.shiftKey ||
        e.altKey ||
        !(e.ctrlKey || e.metaKey) ||
        !/^Digit[0-9]$/.test(e.code) ||
        document.querySelector('dialog[open], .recording, .composer audio') ||
        e.target.closest?.('input,textarea,[contenteditable=true]')
      )
        return
      const n = Number(e.code.slice(-1))
      const target = n === 0 ? '' : ready[n - 1]?.slot
      if (target === undefined) return
      e.preventDefault()
      if (target !== tab) navigate(target)
    }
    window.addEventListener('keydown', switchAccount)
    return () => window.removeEventListener('keydown', switchAccount)
  }, [beacon, profileList, tab, loginOpen, config, contact, prompt, edit, menu])
  useIncoming(settings)
  useEffect(() => {
    invoke('get').then((data) => {
      profiles(data.profiles)
      if (data.links) setRules(data.links)
      prefs(data.settings)
      setAgent(data.agent)
      windowState(data.frame)
      setRelease(data.release)
      init(data)
    })
    const off = subscribe((name, v) => {
      if (name === 'release') setRelease(v)
      if (name === 'profiles') profiles(v)
      if (name === 'frame') {
        windowState(v)
        document.documentElement.dataset.full = v.full ? 'yes' : 'no'
      }
      if (name === 'settings') prefs(v)
      if (name === 'open') choose(v, '')
      if (name === 'task') showBeacon(v)
      if (name === 'incoming') alertChat(v)
      if (name === 'preferences') configure(true)
    })
    const msg = (e) => {
      show(e.detail)
      clearTimeout(timer.current)
      timer.current = setTimeout(() => show(''), 4300)
    }
    function key(e) {
      if (e.key === 'F11' && !document.querySelector('.viewer[open]')) {
        e.preventDefault()
        invoke('frame', 'full')
      }
      if (e.key === 'Escape') {
        pop(null)
        openFolderMenu(null)
        if (document.fullscreenElement || document.querySelector('dialog[open]')) return
        if (document.documentElement.dataset.full === 'yes') invoke('frame', 'full')
      }
      if (e.ctrlKey || e.metaKey) {
        if (e.key === ',') {
          e.preventDefault()
          configure(true)
        }
        if (e.key.toLowerCase() === 'k') {
          e.preventDefault()
          openSearch()
        }
      }
    }
    window.addEventListener('keydown', key)
    window.addEventListener('notice', msg)
    return () => {
      off()
      window.removeEventListener('keydown', key)
      window.removeEventListener('notice', msg)
    }
  }, [])
  useEffect(() => {
    if (!settings) return
    const m = window.matchMedia('(prefers-color-scheme: dark)')
    function change() {
      document.documentElement.dataset.theme =
        settings.theme === 'system' ? (m.matches ? 'dark' : 'light') : settings.theme
    }
    change()
    m.addEventListener('change', change)
    return () => m.removeEventListener('change', change)
  }, [settings])
  if (!state)
    return (
      <div className="empty">
        <Spin />
      </div>
    )
  let hiddenUnread = 0
  const list = directory
    .filter(
      (c) => {
        if ((!all && c.slot !== tab) || (members && !members.has(c.key))) return false
        if (c.pref.archived) hiddenUnread += c.unread || 0
        return !!c.pref.archived === (filter === 'archive') &&
        (filter !== 'unread' || c.unread > 0) &&
        channels(c)
          .flatMap((x) => [chatTitle(x), x.preview, accountName(x.p)])
          .join(' ')
          .toLowerCase()
          .includes(q.trim().toLowerCase())
      }
    )
    .sort(
      (a, b) =>
        Number(!!b.pref.favoriteFirst) - Number(!!a.pref.favoriteFirst) ||
        Number(!!b.pref.pinned) - Number(!!a.pref.pinned) ||
        (a.pref.favoriteRank ?? Infinity) - (b.pref.favoriteRank ?? Infinity) ||
        (b.lastTime || 0) - (a.lastTime || 0)
    )
  const total = ready.filter((p) => p.connected).length
  const scope = account ? [account] : ready
  function openMenu(e, c) {
    e.preventDefault()
    e.stopPropagation()
    pop({
      c,
      x: Math.min(innerWidth - 248, e.clientX),
      y: Math.max(44, Math.min(innerHeight - 325, e.clientY)),
    })
  }
  function preference(c, action) {
    if (action === 'archived' && c.channels)
      return Promise.all(c.channels.map(channel => preference(channel, action)))
    if (c.channels && (action === 'pinned' || action === 'favoriteFirst')) {
      const pinned = c.channels.filter(x => x.pref.pinned)
      if (action === 'pinned' && pinned.length) return Promise.all(pinned.map(x => preference(x, action)))
      c = pinned.find(x => x.pref.favoriteFirst) || pinned[0] || c.channels[0]
    }
    return invoke('pref', { slot: c.slot, key: c.key, action, value: !c.pref[action] })
  }
  function reorder(c, next) {
    if (next && !c.pref.pinned) {
      const first = channels(c)[0]
      const keys = next.flatMap(row => row === c ? [first.key] : channels(row).filter(x=>x.pref.pinned).map(x=>x.key))
      return invoke('pref', {slot:first.slot,key:first.key,action:'favoriteInsert',value:keys}).catch(fail)
    }
    const keys = next?.flatMap(row => channels(row).filter(x=>x.pref.pinned).map(x=>x.key))
    return invoke('pref', {slot:c.slot,key:c.key,action:'favoriteOrder',value:keys ?? null}).catch(fail)
  }
  function act(action) {
    const c = menu.c
    if (action === 'task') {
      invoke('pref', { slot: c.slot, key: c.key, action: 'beacon', value: 'focus' })
        .then(() => showBeacon({ slot: c.slot, key: c.key }))
        .catch(fail)
    } else if (action === 'folders') setFolderChat(c)
    else if (action === 'edit') rename(c)
    else if (action === 'remove')
      confirm({
        title: 'Удалить чат из списка?',
        text:
          chatTitle(c) +
          ' будет скрыт вместе с прежними сообщениями на этом компьютере. При новом сообщении чат появится снова. Оригиналы останутся в ' +
          c.p.source +
          '.',
        action: 'Удалить из списка',
        accept: async () => {
          await preference(c, action)
          if (selected === c.key) pick('')
        },
      })
    else
      preference(c, action)
        .then(() => {
          if (action === 'archived' && channels(c).some(x => x.key === selected)) pick('')
        })
        .catch(fail)
  }
  function addAccount(p) {
    configure(false)
    auth(p || { newAccount: ++loginSequence.current })
  }
  function success(slot) {
    auth(null)
    navigate(slot)
  }
  return (
    <div
      className={'app ' + settings.density}
      data-accent={settings.accent === '#c1fa45' ? undefined : 'custom'}
      style={{ '--accent': settings.accent, '--outline-color': settings.accent }}
      data-power={settings.lowPower ? 'low' : 'normal'}
      data-glow={settings.outlineGlow && !settings.lowPower ? 'on' : 'off'}
      data-incoming={settings.incomingColor}
      data-outgoing={settings.outgoingColor}
    >
      {!loginOpen && <AmbientPattern mode={settings.wallpaper} intensity={settings.wallIntensity} />}
      <Chrome frame={frame} login={loginOpen} />
      {loginOpen ? (
        <Login
          key={existing?.slot || login?.newAccount || 'new'}
          existing={existing}
          profiles={profileList}
          success={success}
          back={ready.length ? () => auth(null) : null}
          settings={() => configure(true)}
        />
      ) : (
        <div className="workspace" data-width={width}>
          <aside className="rail">
            <Button title="Все чаты" className={all ? 'current' : ''} onClick={() => navigate('')}>
              <Inbox />
            </Button>
            <div className="profiles">
              {ready.map((p, index) => (
                <FolderStack
                  key={p.slot}
                  p={p}
                  open={p.slot === tab}
                  active={folderId}
                  select={(id) => {
                    navigate(p.slot)
                    folderPick(folderId === id ? '' : id)
                  }}
                  menu={folderContext}
                >
                  <ProfileButton
                    p={p}
                    index={index}
                    active={p.slot === tab}
                    menu={folderContext}
                    select={() => navigate(p.slot)}
                  />
                </FolderStack>
              ))}
            </div>
            <Button title="Добавить аккаунт" onClick={() => addAccount()}>
              <Plus />
            </Button>
            <div className="stretch" />
            {release?.version && (
              <Button
                title={
                  release.percent == null
                    ? 'Обновить до ' +
                      release.version +
                      ' и перезапустить' +
                      (release.bytes
                        ? ' · ' +
                          (release.delta ? 'Только изменения' : 'Полный пакет') +
                          ' · ' +
                          (release.bytes / 1048576).toFixed(1) +
                          ' МБ'
                        : '')
                    : 'Обновление · ' + release.percent + '%'
                }
                className="updateRail"
                disabled={release.percent != null}
                onClick={() => invoke('installRelease', { version: release.version }).catch(fail)}
              >
                {release.percent == null ? (
                  <ArrowUpCircle />
                ) : (
                  <strong style={{ fontSize: 12 }}>{release.percent}%</strong>
                )}
              </Button>
            )}
            <Button title="Задачи" onClick={() => showBeacon(true)}>
              <ListChecks />
              {taskCount > 0 && (
                <b className="railCount taskCount" aria-label={'В фокусе ' + taskCount}>
                  {taskCount > 99 ? '99+' : taskCount}
                </b>
              )}
            </Button>
            <Button title="Настройки" onClick={() => configure(true)}>
              <Gear />
            </Button>
          </aside>
          <aside className="sidebar">
            <ListDivider width={width} preview={preview} />
            <div className="listHeader">
              <div className="iconTools" inert={!icons}>
                <Button
                  title="Поиск чатов"
                  className={q || filter !== 'all' ? 'current' : ''}
                  onClick={openSearch}
                >
                  <Search />
                </Button>
                <Button title="Создать чат" onClick={() => add(true)}>
                  <SquarePen />
                </Button>
              </div>
              <div className="listTools" inert={icons}>
                <div className="sideHead row">
                  <div className="stretch">
                    <h2 className="clip">
                      {filter === 'archive' ? 'Скрытые' : folder?.name || account?.name || 'Все чаты'}{' '}
                      {account && <i className={'dot ' + (account.connected ? 'online' : '')} />}
                    </h2>
                    <small className="clip">
                      {account?.phone ||
                        (account ? account.source : total + ' из ' + ready.length + ' онлайн')}
                    </small>
                  </div>
                  <Button title="Новый чат" onClick={() => add(true)}>
                    <SquarePen />
                  </Button>
                  <Button
                    title="Обновить"
                    disabled={refresh}
                    onClick={async () => {
                      reload(true)
                      try {
                        await Promise.all(scope.map((p) => invoke('refresh', { slot: p.slot })))
                      } catch (e) {
                        fail(e)
                      } finally {
                        reload(false)
                      }
                    }}
                  >
                    <RefreshCw className={refresh ? 'spin' : ''} />
                  </Button>
                </div>
                <div className="search row">
                  <Search />
                  <input
                    placeholder="Поиск чатов"
                    ref={input}
                    value={q}
                    onChange={(e) => search(e.target.value)}
                  />
                  {q && (
                    <Button title="Сбросить" onClick={() => search('')}>
                      <X />
                    </Button>
                  )}
                </div>
                <div className="filters">
                  {[
                    ['all', 'Все'],
                    ['unread', 'Непрочитанные'],
                    ['archive', 'Скрытые'],
                  ].map(([id, t]) => (
                    <button key={id} className={filter === id ? 'active' : ''} onClick={() => mode(id)}>
                      {t}
                      {id === 'archive' && hiddenUnread > 0 && (
                        <span className="hiddenCount" title={`Непрочитанных сообщений: ${hiddenUnread}`}>
                          {hiddenUnread > 99 ? '99+' : hiddenUnread}
                        </span>
                      )}
                    </button>
                  ))}
                </div>
              </div>
            </div>
            {scope
              .filter((p) => !p.connected)
              .map((p) => (
                <button
                  key={p.slot}
                  className="offline"
                  title={p.error ? errorText(p.error) : 'Восстановление соединения'}
                  onClick={() =>
                    p.error === 'LOGIN_REQUIRED'
                      ? addAccount(p)
                      : invoke('refresh', { slot: p.slot }).catch(fail)
                  }
                >
                  {p.name} ·{' '}
                  {p.error === 'LOGIN_REQUIRED'
                    ? 'Войти снова'
                    : p.error
                      ? 'Повторить подключение'
                      : 'Подключение…'}
                  <ArrowRight />
                </button>
              ))}
            <Favorites
              key={JSON.stringify([tab, folderId, filter, !!q.trim()])}
              items={list} settings={settings} icons={icons} searching={!!q.trim()}
              reorder={reorder}
              pin={(c) => preference(c, 'pinned').catch(fail)}
              empty={(
                <div className="empty">
                  {icons
                    ? 'Нет чатов'
                    : q
                      ? 'Чатов не найдено'
                      : filter === 'archive'
                        ? 'Нет скрытых чатов'
                        : filter === 'unread'
                          ? 'Все сообщения прочитаны'
                          : 'Пока нет чатов'}
                </div>
              )}
            >
                  {(c, index, size, handlers) => (
                    <button
                      aria-posinset={index + 1}
                      aria-setsize={size}
                      {...handlers}
                      className={'chatRow ' + (chat?.key === c.key ? 'selected' : '')}
                      key={c.key}
                      aria-label={
                        icons ? chatTitle(c) + (c.unread ? ', непрочитанных ' + c.unread : '') : undefined
                      }
                      title={chatTitle(c) + ' · ' + accountName(c.p)}
                      onClick={() => pick(c.key)}
                      onContextMenu={(e) => openMenu(e, c)}
                    >
                      {c.channels ? (
                        <span className="combinedAvatar">
                          <Avatar c={c} p={c.p} badge={false} />
                          <span>
                            {c.channels.map((x) => (
                              <Logo key={x.key} p={x.p} size={16} />
                            ))}
                          </span>
                        </span>
                      ) : (
                        <Avatar c={c} p={c.p} badge={all} />
                      )}
                      <div className="stretch">
                        <div className="row">
                          <strong className="clip">{chatTitle(c)}</strong>
                          {c.pref.muted && <BellOff />}
                          <time>{stamp(c.lastTime)}</time>
                        </div>
                        <div className="row">
                          <span className="clip preview">{c.preview || 'Нет сообщений'}</span>
                          {c.pref.favoriteFirst ? <Star /> : c.pref.pinned && <Pin />}
                          {c.unread > 0 && (
                            <b className={'unread ' + (c.pref.muted ? 'muted' : '')}>
                              {c.unread > 99 ? '99+' : c.unread}
                            </b>
                          )}
                        </div>
                      </div>
                    </button>
                  )}
            </Favorites>
          </aside>
          {chat ? (
            <Chat
              key={thread(chat)}
              {...{ directory, rules, saveLinks }}
              showBadge={all}
              p={chat.p}
              c={chat}
              settings={settings}
              active={
                frame.focused &&
                !folderChat &&
                !folderEdit &&
                !folderMenu &&
                !config &&
                !beacon &&
                !contact &&
                !prompt &&
                !edit &&
                !menu
              }
              openMenu={openMenu}
              choose={choose}
            />
          ) : (
            <div className="start">
              <GlomOrbit
                accent={settings.accent}
                slot={account?.slot}
                unread={list.some((c) => c.unread > 0)}
                enabled={
                  !settings.lowPower &&
                  frame.visible &&
                  !config &&
                  !beacon &&
                  !contact &&
                  !prompt &&
                  !edit &&
                  !folderEdit &&
                  !folderChat
                }
              />
              <h2>Выберите чат</h2>
              <p>
                {account
                  ? 'Начните диалог или откройте переписку слева.'
                  : 'Все ваши мессенджеры в одном окне'}
              </p>
              <button className="primary" onClick={() => add(true)}>
                <SquarePen />
                Новый чат
              </button>
            </div>
          )}
        </div>
      )}
      {folderMenu && <FolderMenu data={folderMenu} edit={editFolder} close={() => openFolderMenu(null)} />}
      {folderChat && (
        <ChatFolders
          chat={folderChat}
          close={() => setFolderChat(null)}
          create={() => {
            editFolder({ p: folderChat.p, chatKey: folderChat.key })
            setFolderChat(null)
          }}
        />
      )}
      {folderEdit && (
        <FolderEditor
          {...folderEdit}
          close={() => {
            if (!folderEdit.chatKey) navigate(folderEdit.p.slot)
            editFolder(null)
          }}
        />
      )}
      {incomingChat && !note && !loginOpen && (
        <button className="notice" onClick={() => choose(incomingChat.key, '')}>
          <Logo p={incomingChat.p} size={22} />
          {settings.preview ? chatTitle(incomingChat) : 'Новое сообщение'} · {incomingChat.unread}{' '}
          <ArrowRight />
        </button>
      )}
      {config && (
        <Settings
          {...{
            settings,
            profiles: profileList,
            agent,
            setAgent,
            release,
            core: state.core,
            version: state.version,
          }}
          close={() => configure(false)}
          login={addAccount}
        />
      )}
      {beacon && (
        <Beacon
          key={beacon.key || 'tasks'}
          initial={beacon}
          rows={rows}
          close={() => showBeacon(false)}
          choose={choose}
        />
      )}
      {contact && ready.length > 0 && (
        <Contact profiles={ready} slot={account?.slot} choose={choose} close={() => add(false)} />
      )}
      {prompt && <Confirm {...prompt} close={() => confirm(null)} />}
      {edit && <Rename chat={edit} close={() => rename(null)} />}
      {menu && (
        <div
          className="shield"
          onClick={() => pop(null)}
          onContextMenu={(e) => {
            e.preventDefault()
            pop(null)
          }}
        >
          <div className="menu" style={{ left: menu.x, top: menu.y }}>
            <button onClick={() => act('pinned')}>
              {menu.c.pref.pinned ? (
                <>
                  <PinOff />
                  Открепить
                </>
              ) : (
                <>
                  <Pin />
                  Закрепить чат
                </>
              )}
            </button>
            {menu.c.pref.pinned && (
              <button onClick={() => act('favoriteFirst')}>
                <Star />{menu.c.pref.favoriteFirst ? 'Не держать первым' : 'Всегда первым'}
              </button>
            )}
            {menu.c.pref.pinned && menu.c.pref.favoriteRank != null && (
              <button onClick={() => reorder(menu.c, null)}>
                <RefreshCw />По времени сообщений
              </button>
            )}
            <button onClick={() => act('muted')}>
              {menu.c.pref.muted ? (
                <>
                  <Bell />
                  Включить уведомления
                </>
              ) : (
                <>
                  <BellOff />
                  Без уведомлений
                </>
              )}
            </button>
            <button onClick={() => act('task')}>
              <ListChecks />
              {menu.c.pref.beacon ? 'Вернуть в фокус' : 'Добавить в задачи'}
            </button>
            <button onClick={() => act('folders')}>
              <FolderPlus />
              Добавить в папку
            </button>
            <button onClick={() => act('edit')}>
              <Pencil />
              Переименовать
            </button>
            <button onClick={() => act('archived')}>
              {menu.c.pref.archived ? (
                <>
                  <Eye />
                  Вернуть в список
                </>
              ) : (
                <>
                  <EyeOff />Скрыть чат
                </>
              )}
            </button>
            <button className="red" onClick={() => act('remove')}>
              <Trash2 />
              Удалить из списка
            </button>
          </div>
        </div>
      )}
      {note && (
        <button className="notice" role="status" onClick={() => show('')}>
          {note}
        </button>
      )}
    </div>
  )
}
createRoot(document.getElementById('root')).render(location.hash === '#viewer' ? <FullViewer /> : <App />)
