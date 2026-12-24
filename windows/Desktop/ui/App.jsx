import { createRoot } from 'react-dom/client'
import { useEffect, useRef, useState } from 'react'
import {
  Archive,
  ArchiveRestore,
  Inbox,
  Search,
  Plus,
  Settings as Gear,
  SquarePen,
  Pin,
  PinOff,
  Bell,
  BellOff,
  Pencil,
  Trash2,
  X,
  RefreshCw,
  MessageCircle,
  SlidersHorizontal,
  ArrowRight,
  ChevronLeft,
  Sailboat,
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
function Contact({ profiles, slot, close, choose }) {
  const [id, pick] = useState(slot || profiles[0].slot),
    [phone, set] = useState(''),
    [name, title] = useState(''),
    [found, result] = useState(null),
    [error, err] = useState(''),
    [busy, wait] = useState(false)
  const p = profiles.find((a) => a.slot === id)
  async function submit(e) {
    e.preventDefault()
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
              result(null)
              title('')
              err('')
            }}
          >
            {profiles.map((a) => (
              <option key={a.slot} value={a.slot}>
                {a.source} · {accountName(a)}
              </option>
            ))}
          </select>
        </label>
        <label>
          {p?.source === 'Telegram' ? 'Телефон или @имя' : 'Номер телефона'}
          <input
            autoFocus
            value={phone}
            placeholder="+7 900 000-00-00"
            onChange={(e) => {
              set(e.target.value)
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
        <button className="primary" disabled={!phone || busy || !p?.connected}>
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
    <Dialog title="Имя в PingVela" close={close}>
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
function App() {
  const [state, init] = useState(null),
    [profileList, profiles] = useState([]),
    [settings, prefs] = useState(null),
    [agent, setAgent] = useState(null),
    [frame, windowState] = useState({}),
    [tab, route] = useState(''),
    [selected, pick] = useState(''),
    [q, search] = useState(''),
    [filter, mode] = useState('all'),
    [login, auth] = useState(null),
    [config, configure] = useState(false),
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
  const chat = rows.find((c) => c.key === selected)
  const all = !account
  const existing = profileList.find((p) => p.slot === login?.slot)
  const loginOpen = !!existing || login?.newAccount || !ready.length
  function choose(key, slot) {
    auth(null)
    configure(false)
    add(false)
    pop(null)
    mode('all')
    search('')
    pick(key)
    if (slot !== undefined) route(slot)
  }
  function navigate(slot) {
    route(slot)
    pick('')
    mode('all')
    search('')
  }
  useEffect(() => {
    if (loginOpen || config || contact || prompt || edit || menu) return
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
  }, [profileList, tab, loginOpen, config, contact, prompt, edit, menu])
  useIncoming(settings)
  useEffect(() => {
    invoke('get').then((data) => {
      profiles(data.profiles)
      prefs(data.settings)
      setAgent(data.agent)
      windowState(data.frame)
      init(data)
    })
    const off = subscribe((name, v) => {
      if (name === 'profiles') profiles(v)
      if (name === 'frame') {
        windowState(v)
        document.documentElement.dataset.full = v.full ? 'yes' : 'no'
      }
      if (name === 'settings') prefs(v)
      if (name === 'open') choose(v, '')
      if (name === 'preferences') configure(true)
    })
    const msg = (e) => {
      show(e.detail)
      clearTimeout(timer.current)
      timer.current = setTimeout(() => show(''), 4300)
    }
    function key(e) {
      if (e.key === 'F11') {
        e.preventDefault()
        invoke('frame', 'full')
      }
      if (e.key === 'Escape') {
        pop(null)
        if (document.fullscreenElement) return
        if (document.documentElement.dataset.full === 'yes') invoke('frame', 'full')
      }
      if (e.ctrlKey || e.metaKey) {
        if (e.key === ',') {
          e.preventDefault()
          configure(true)
        }
        if (e.key.toLowerCase() === 'k') {
          e.preventDefault()
          input.current?.focus()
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
  const list = rows
    .filter(
      (c) =>
        (all || c.slot === tab) &&
        !!c.pref.archived === (filter === 'archive') &&
        (filter !== 'unread' || c.unread > 0) &&
        [chatTitle(c), c.preview, accountName(c.p)]
          .join(' ')
          .toLowerCase()
          .includes(q.trim().toLowerCase())
    )
    .sort(
      (a, b) => Number(!!b.pref.pinned) - Number(!!a.pref.pinned) || (b.lastTime || 0) - (a.lastTime || 0)
    )
  const total = ready.filter((p) => p.connected).length
  const scope = account ? [account] : ready
  function openMenu(e, c) {
    e.preventDefault()
    e.stopPropagation()
    pop({
      c,
      x: Math.min(innerWidth - 248, e.clientX),
      y: Math.max(44, Math.min(innerHeight - 248, e.clientY)),
    })
  }
  function preference(c, action) {
    return invoke('pref', { slot: c.slot, key: c.key, action, value: !c.pref[action] })
  }
  function act(action) {
    const c = menu.c
    if (action === 'edit') rename(c)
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
          if (action === 'archived' && selected === c.key) pick('')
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
    <div className={'app ' + settings.density}>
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
        <div className="workspace">
          <aside className="rail">
            <Button title="Все чаты" className={all ? 'current' : ''} onClick={() => navigate('')}>
              <Inbox />
            </Button>
            <div className="profiles">
              {ready.map((p, index) => (
                <button
                  key={p.slot}
                  className={'profile ' + (p.slot === tab ? 'current' : '')}
                  title={accountName(p) + (index < 9 ? ' · Ctrl+' + (index + 1) : '')}
                  aria-label={accountName(p)}
                  onClick={() => navigate(p.slot)}
                >
                  <Logo p={p} />
                  <i className={'dot ' + (p.connected ? 'online' : '')} />
                </button>
              ))}
            </div>
            <Button title="Добавить аккаунт" onClick={() => addAccount()}>
              <Plus />
            </Button>
            <div className="stretch" />
            <Button
              title="Архив"
              className={filter === 'archive' ? 'current' : ''}
              onClick={() => mode(filter === 'archive' ? 'all' : 'archive')}
            >
              <Archive />
            </Button>
            <Button title="Настройки" onClick={() => configure(true)}>
              <Gear />
            </Button>
          </aside>
          <aside className="sidebar">
            <div className="sideHead row">
              <div className="stretch">
                <h2 className="clip">
                  {filter === 'archive' ? 'Архив' : account?.name || 'Все чаты'}{' '}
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
                ['archive', 'Архив'],
              ].map(([id, t]) => (
                <button key={id} className={filter === id ? 'active' : ''} onClick={() => mode(id)}>
                  {t}
                </button>
              ))}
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
            <div className="chatList">
              {list.length ? (
                list.map((c) => (
                  <button
                    className={'chatRow ' + (selected === c.key ? 'selected' : '')}
                    key={c.key}
                    title={chatTitle(c) + ' · ' + accountName(c.p)}
                    onClick={() => pick(c.key)}
                    onContextMenu={(e) => openMenu(e, c)}
                  >
                    <Avatar c={c} p={c.p} />
                    <div className="stretch">
                      <div className="row">
                        <strong className="clip">{chatTitle(c)}</strong>
                        {c.pref.muted && <BellOff />}
                        <time>{stamp(c.lastTime)}</time>
                      </div>
                      <div className="row">
                        <span className="clip preview">{c.preview || 'Нет сообщений'}</span>
                        {c.pref.pinned && <Pin />}
                        {c.unread > 0 && (
                          <b className={'unread ' + (c.pref.muted ? 'muted' : '')}>
                            {c.unread > 99 ? '99+' : c.unread}
                          </b>
                        )}
                      </div>
                      {all && (
                        <small className="clip origin">
                          <i style={{ background: c.p.color }} />
                          {c.p.name}
                          {ready.filter((p) => p.name === c.p.name).length > 1 && c.p.phone
                            ? ' · ' + c.p.phone
                            : ''}
                        </small>
                      )}
                    </div>
                  </button>
                ))
              ) : (
                <div className="empty">
                  {q
                    ? 'Чатов не найдено'
                    : filter === 'archive'
                      ? 'Архив пуст'
                      : filter === 'unread'
                        ? 'Все сообщения прочитаны'
                        : 'Пока нет чатов'}
                </div>
              )}
            </div>
          </aside>
          {chat ? (
            <Chat
              key={chat.key}
              p={chat.p}
              c={chat}
              settings={settings}
              active={frame.focused && !config && !contact && !prompt && !edit && !menu}
              openMenu={openMenu}
              choose={choose}
            />
          ) : (
            <div className="start">
              <div className="startImage" />
              <Sailboat />
              <h2>Выберите чат</h2>
              <p>
                {account
                  ? 'Начните диалог или откройте переписку слева.'
                  : 'Здесь собраны чаты всех ваших аккаунтов.'}
              </p>
              <button className="primary" onClick={() => add(true)}>
                <SquarePen />
                Новый чат
              </button>
            </div>
          )}
        </div>
      )}
      {config && (
        <Settings
          {...{ settings, profiles: profileList, agent, setAgent, version: state.version }}
          close={() => configure(false)}
          login={addAccount}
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
            <button onClick={() => act('edit')}>
              <Pencil />
              Переименовать
            </button>
            <button onClick={() => act('archived')}>
              {menu.c.pref.archived ? (
                <>
                  <ArchiveRestore />
                  Вернуть из архива
                </>
              ) : (
                <>
                  <Archive />В архив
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
createRoot(document.getElementById('root')).render(<App />)
