import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { Wallpaper } from './Wallpaper'
import { ContactCard } from './ContactCard'
import { channels, combinedPage, personal } from './contacts.mjs'
import { VirtualRows } from './VirtualRows'
import {
  ArrowDown,
  Phone,
  Video,
  Search,
  Ellipsis,
  Check,
  CheckCheck,
  Clock3,
  Reply,
  Copy,
  Forward,
  Pencil,
  Trash2,
  X,
  ChevronDown,
  ChevronUp,
  AlertCircle,
  BellOff,
  Pin,
} from 'lucide-react'
import {
  Button,
  Logo,
  Avatar,
  Dialog,
  Confirm,
  Spin,
  chatTitle,
  accountName,
  clock,
  date,
  invoke,
  sdk,
  own,
  toast,
  fail,
  errorText,
} from './shared'
import { Composer } from './Composer'
import { Media } from './Media'
const PAGE = 48
export function merge(old, rows) {
  const all = new Map(old.map((m) => [m.id, m]))
  for (const row of rows) all.set(row.id, row)
  return [...all.values()].sort(
    (a, b) =>
      a.time - b.time ||
      (a.channel && b.channel ? b.channel.localeCompare(a.channel) : 0) ||
      (a.cursor?.row || 0) - (b.cursor?.row || 0)
  )
}
function Delivery({ value }) {
  const labels = {
    accepted: 'Принято сервисом',
    delivered: 'Доставлено',
    delivered_some: 'Доставлено части участников',
    read: 'Прочитано',
    read_some: 'Прочитано частью участников',
    pending: 'Отправляется',
    failed: 'Ошибка отправки',
  }
  if (!labels[value]) return null
  const Icon =
    value === 'accepted'
      ? Check
      : value === 'pending'
        ? Clock3
        : value === 'failed'
          ? AlertCircle
          : CheckCheck
  return (
    <span className={'delivery ' + value} title={labels[value]}>
      <Icon />
    </span>
  )
}
const callTitles = {
  пропущен: 'Пропущенный вызов',
  отменён: 'Отменённый вызов',
  отклонён: 'Отклонённый вызов',
  занято: 'Абонент занят',
  'не состоялся': 'Вызов не состоялся',
  'соединение прервано': 'Вызов прерван',
}
// 0.9.45 stores call records as exact provider labels, including in offline history.
function callInfo(m, me) {
  if (m.files?.length || m.reply || m.forwarded) return null
  const match = /^(Аудиозвонок|Видеозвонок|Звонок)(?: · (.+))?$/.exec(m.body)
  if (!match || !match[2]) return null
  const [, kind, detail] = match
  const duration = /^(?:\d+:)?\d{1,2}:[0-5]\d$/.test(detail)
  const status = Object.hasOwn(callTitles, detail) ? callTitles[detail] : null
  if (detail && !duration && !status) return null
  const video = kind === 'Видеозвонок'
  const mode = video ? 'Видео' : kind === 'Аудиозвонок' ? 'Аудио' : 'Звонок'
  return {
    video,
    failed: !!status,
    title: status || (me ? 'Исходящий вызов' : 'Входящий вызов'),
    subtitle: duration ? mode + ' · ' + detail : mode,
  }
}
function CallCard({ call, children }) {
  const Icon = call.video ? Video : Phone
  return (
    <div className="callCard">
      <span className="callIcon" aria-hidden="true">
        <Icon size={22} fill="currentColor" strokeWidth={1.6} />
        {call.failed && <X className="callCross" size={13} strokeWidth={3.5} />}
      </span>
      <strong>{call.title}</strong>
      <span className="callMode">{call.subtitle}</span>
      {children}
    </div>
  )
}
function Text({ body }) {
  return body.split(/(https?:\/\/[^\s<>]+)/giu).map((text, i) =>
    i % 2 ? (
      <a
        key={i}
        href={text}
        onClick={(e) => {
          e.preventDefault()
          invoke('external', text).catch(fail)
        }}
      >
        {text}
      </a>
    ) : (
      text
    )
  )
}
function day(m) {
  const now = new Date(),
    d = new Date(m.time)
  if (now.toDateString() === d.toDateString()) return 'Сегодня'
  now.setDate(now.getDate() - 1)
  if (now.toDateString() === d.toDateString()) return 'Вчера'
  return d.toLocaleDateString('ru', { day: 'numeric', month: 'long', year: 'numeric' })
}
export function Chat({ p, c, directory, rules, saveLinks, showBadge, settings, active, openMenu, choose }) {
  const [rows, setRows] = useState([]),
    [status, setStatus] = useState('loading'),
    [older, loading] = useState(''),
    [bottom, near] = useState(true),
    [context, setContext] = useState(null),
    [drop, add] = useState(null),
    [drag, setDrag] = useState(false),
    [menu, pop] = useState(null),
    [search, find] = useState(false),
    [q, setQ] = useState(''),
    [prompt, confirm] = useState(null),
    [forward, forwardTo] = useState(null),
    [readIssue, warn] = useState(false)
  const scroll = useRef(),
    box = useRef(),
    end = useRef(true),
    anchor = useRef(null),
    live = useRef(true),
    inflight = useRef(false),
    lastRead = useRef(''),
    ticket = useRef(0),
    lastQuery = useRef(''),
    waiting = useRef(null),
    initial = useRef(true)
  const [card, showCard] = useState(false)
  useEffect(() => {
    if (!card) return
    const escape = (e) => {
      if (e.key === 'Escape' && !document.querySelector('dialog[open]')) showCard(false)
    }
    window.addEventListener('keydown', escape)
    return () => window.removeEventListener('keydown', escape)
  }, [card])
  const list = channels(c)
  const versions = JSON.stringify(list.map((x) => [x.p.revision, x.p.connected, x.lastId, x.unread]))
  const origin = (m) => (m.channel ? list.find((x) => x.key === m.channel) : c)
  const command = (m, op, input) => sdk(origin(m).slot, op, { key: origin(m).key, ...input })
  const [unavailable, missing] = useState([])
  const call = async (op, input = {}) => {
    if (!c.channels || op !== 'messages') return sdk(p.slot, op, { key: c.key, ...input })
    const failed = []
    const result = await combinedPage(list, input, async (slot, method, params) => {
      try {
        return await sdk(slot, method, params)
      } catch (e) {
        failed.push(list.find((x) => x.slot === slot).p.source)
        return []
      }
    })
    if (failed.length === list.length) throw Error('OFFLINE')
    if (!input.before) missing(failed)
    return result
  }
  const newest = rows.at(-1),
    byId = useMemo(() => new Map(rows.map((m) => [m.id, m])), [rows])
  function remember() {
    const s = scroll.current
    if (!s) return
    const top = s.getBoundingClientRect().top
    const el = Array.from(s.querySelectorAll('[data-id]')).find(
      (el) => el.getBoundingClientRect().bottom >= top
    )
    if (el) anchor.current = { id: el.dataset.id, offset: el.getBoundingClientRect().top - top }
  }
  function update(data, replace = false, prepend = false, fullPage = false) {
    if (!live.current) return
    if (prepend || !end.current) remember()
    if (prepend) {
      end.current = false
      near(false)
    }
    setRows((old) => {
      if (replace) return merge([], data)
      if (!prepend && fullPage && c.channels) {
        if (!data.length) return old
        const ids = new Set(data.map((m) => m.id))
        const boundary = old.findIndex((m) => ids.has(m.id))
        return merge(
          boundary < 0
            ? old
            : old.filter((m, i) => i < boundary || !data.some((x) => x.channel === m.channel)),
          data
        )
      }
      if (!prepend && fullPage) {
        const edge = data.at(-1)?.cursor
        if (!edge) return []
        // The returned range replaces the tail. Anything above the boundary was
        // loaded separately and stays in place, even when a remote edit arrives.
        const history = old.filter((m) => m.time < edge.t || (m.time === edge.t && m.cursor?.row < edge.row))
        return merge(history, data)
      }
      return merge(old, data)
    })
    setStatus('ready')
  }
  function toEnd() {
    end.current = true
    near(true)
    const s = scroll.current
    if (s) s.scrollTop = s.scrollHeight
  }
  useLayoutEffect(() => {
    const s = scroll.current
    if (!s) return
    if (end.current) toEnd()
    else if (anchor.current) {
      const el = Array.from(s.querySelectorAll('[data-id]')).find((n) => n.dataset.id === anchor.current.id)
      if (el)
        s.scrollTop += el.getBoundingClientRect().top - s.getBoundingClientRect().top - anchor.current.offset
    }
    anchor.current = null
  }, [rows])
  useEffect(() => {
    const ob = new ResizeObserver(() => {
      if (end.current) toEnd()
    })
    ob.observe(box.current)
    return () => {
      live.current = false
      ob.disconnect()
    }
  }, [])
  async function refresh(network = false) {
    const n = ++ticket.current,
      change = q !== lastQuery.current
    lastQuery.current = q
    if (change) {
      toEnd()
      setRows([])
      loading('')
      waiting.current = null
      setStatus('loading')
    }
    try {
      const data = await call('messages', { take: PAGE, query: q, localOnly: !q })
      if (n !== ticket.current || !live.current) return
      update(
        data,
        change || !!q,
        false,
        c.channels ? data.length === PAGE : p.source !== 'Telegram' || data.length === PAGE
      )
      if (network && !q) {
        const fresh = await call('messages', { take: PAGE })
        if (n === ticket.current && live.current) update(fresh, false, false, true)
      }
    } catch {
      if (n === ticket.current) setStatus('error')
    }
  }
  useEffect(() => {
    const first = initial.current
    initial.current = false
    const t = setTimeout(() => refresh(first || (!!p.connected && !q && rows.length === 0)), q ? 240 : 0)
    return () => clearTimeout(t)
  }, [versions, q])
  async function page(manual = false) {
    if (
      inflight.current ||
      !rows.length ||
      older === 'end' ||
      (!manual && ['request', 'failed', 'waiting'].includes(older))
    )
      return
    const first = rows[0],
      query = q
    inflight.current = true
    loading('loading')
    try {
      let local = await call('messages', { before: first.cursor, localOnly: true, take: PAGE, query })
      if (query !== lastQuery.current) return
      if (local.length) update(local, false, true)
      if (!query && !c.channels && p.source === 'WhatsApp' && !local.length) {
        if (manual) {
          const result = await call('requestHistory', { lastId: first.id })
          if (!result.ok) throw Error(result.error)
          waiting.current = first.cursor
          loading('waiting')
        } else loading('request')
        return
      }
      if (!query && (c.channels || p.source !== 'WhatsApp') && local.length < PAGE) {
        const fresh = await call('messages', { before: first.cursor, take: PAGE })
        if (query !== lastQuery.current) return
        if (fresh.length) update(fresh, false, true)
        if (fresh.length > local.length) local = fresh
      }
      loading(local.length ? '' : p.connected ? 'end' : 'failed')
    } catch (e) {
      loading('failed')
      if (manual) fail(e)
    } finally {
      inflight.current = false
    }
  }
  useEffect(() => {
    if (!waiting.current || older !== 'waiting') return
    const before = waiting.current
    let ok = true
    call('messages', { localOnly: true, before, take: PAGE })
      .then((data) => {
        if (data.length && ok) {
          waiting.current = null
          update(data, false, true)
          loading('')
        }
      })
      .catch(() => {})
    return () => {
      ok = false
    }
  }, [p.revision, older])
  useEffect(() => {
    if (older === 'waiting') {
      const t = setTimeout(() => {
        waiting.current = null
        loading('request')
      }, 30000)
      return () => clearTimeout(t)
    }
  }, [older])
  useEffect(() => {
    invoke('view', { key: c.key, keys: list.map((x) => x.key), bottom: bottom && !search && active && !card })
    return () => {
      invoke('view', { key: '', bottom: false })
    }
  }, [bottom, active, search, card])
  useEffect(() => {
    if (
      !c.channels ||
      !settings.autoRead ||
      !active ||
      card ||
      menu ||
      prompt ||
      forward ||
      !bottom ||
      search
    )
      return
    const visible = list.filter(
      (x) =>
        x.p.connected &&
        x.unread &&
        x.lastId &&
        rows.some((m) => m.channel === x.key && m.raw.id === x.lastId)
    )
    const t = setTimeout(() => {
      if (!end.current || !live.current) return
      for (const x of visible)
        sdk(x.slot, 'markRead', { key: x.key, lastId: x.lastId, remote: true }).catch(() => warn(true))
    }, 450)
    return () => clearTimeout(t)
  }, [versions, rows, active, card, bottom, search, menu, prompt, forward, settings.autoRead])
  useEffect(() => {
    if (
      c.channels ||
      card ||
      !settings.autoRead ||
      !active ||
      !!menu ||
      !!prompt ||
      !!forward ||
      !bottom ||
      search ||
      !p.connected ||
      !c.unread ||
      !c.lastId ||
      newest?.id !== c.lastId ||
      lastRead.current === c.lastId
    )
      return
    const t = setTimeout(() => {
      if (!end.current || !live.current) return
      lastRead.current = c.lastId
      call('markRead', { lastId: c.lastId, remote: true })
        .then((r) => {
          if (r?.ok === false) throw Error()
          warn(false)
        })
        .catch((e) => {
          lastRead.current = ''
          if (e.message !== 'NOT_VISIBLE') warn(true)
        })
    }, 450)
    return () => clearTimeout(t)
  }, [
    settings.autoRead,
    card,
    active,
    menu,
    prompt,
    forward,
    bottom,
    p.connected,
    c.unread,
    c.lastId,
    newest?.id,
    search,
    readIssue,
  ])
  useEffect(() => {
    if (!readIssue) return
    const t = setTimeout(() => warn(false), 15000)
    return () => clearTimeout(t)
  }, [readIssue])
  useEffect(() => {
    function key(e) {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f') {
        e.preventDefault()
        find(true)
      }
      if (e.key === 'Escape') {
        pop(null)
        find(false)
        setQ('')
      }
    }
    window.addEventListener('keydown', key)
    return () => window.removeEventListener('keydown', key)
  }, [])
  function onScroll() {
    const s = scroll.current
    const atBottom = s.scrollHeight - s.scrollTop - s.clientHeight < 38
    if (atBottom !== end.current) {
      end.current = atBottom
      near(atBottom)
    }
    if (s.scrollTop < 130 && !end.current && !q) page()
  }
  function actions(e, m) {
    e.preventDefault()
    e.stopPropagation()
    pop({
      m,
      x: Math.max(14, Math.min(innerWidth - 248, e.clientX)),
      y: Math.max(44, Math.min(innerHeight - 320, e.clientY)),
    })
  }
  async function cmd(m, op, extra) {
    await command(m, 'command', { request: { id: m.raw?.id ?? m.id, op, ...extra } })
    if (op === 'deleteMessage') setRows((old) => old.filter((row) => row.id !== m.id))
    else if (op === 'pin') toast('Запрос на закрепление отправлен')
    refresh()
  }
  function react(m, emoji) {
    pop(null)
    command(m, 'react', { id: m.raw?.id ?? m.id, emoji })
      .then((result) => {
        if (!live.current) return
        if (!Array.isArray(result?.reactions)) return refresh()
        if (!end.current) remember()
        setRows((old) => old.map((row) =>
          row.id === m.id && row.channel === m.channel ? { ...row, reactions: result.reactions } : row
        ))
      })
      .catch(fail)
  }
  const group = c.id?.endsWith?.('@g.us') || String(c.id).startsWith('-')
  return (
    <section
      className="conversation"
      onDragOver={(e) => {
        e.preventDefault()
        setDrag(true)
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget)) setDrag(false)
      }}
      onDrop={(e) => {
        e.preventDefault()
        setDrag(false)
        add(e.dataTransfer.files[0])
      }}
    >
      <div className="chatHead row">
        <div
          className="chatIdentity row"
          {...(personal(c) ? {
            role: 'button',
            tabIndex: 0,
            title: 'О контакте',
            'aria-expanded': card,
            onClick: () => showCard(true),
            onKeyDown: (e) => {
              if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault()
                showCard(true)
              }
            },
          } : {})}
        >
          <Avatar c={c} p={p} size={38} badge={showBadge} />
          <div className="stretch">
            <h3 className="clip">{chatTitle(c)} {c.pref.muted && <BellOff size={14} />}</h3>
          </div>
        </div>
        <Button
          title="Поиск в переписке"
          onClick={() => {
            find(!search)
            setQ('')
          }}
        >
          <Search />
        </Button>
        <Button title="Меню чата" onClick={(e) => openMenu(e, c)}>
          <Ellipsis />
        </Button>
      </div>
      {search && (
        <div className="search row">
          <Search />
          <input placeholder="Поиск в переписке" autoFocus value={q} onChange={(e) => setQ(e.target.value)} />
          <Button
            title="Скрыть поиск"
            onClick={() => {
              find(false)
              setQ('')
            }}
          >
            <X />
          </Button>
        </div>
      )}
      {!!unavailable.length && (
        <button className="inlineError" onClick={() => refresh(true)}>
          История недоступна: {unavailable.join(', ')}. Повторить
        </button>
      )}
      {(status === 'error' || readIssue) && (
        <button
          className="inlineError"
          onClick={() => {
            warn(false)
            refresh(true)
          }}
        >
          {readIssue ? 'Не удалось отметить прочитанным.' : 'Не удалось обновить историю.'} Повторить
        </button>
      )}
      <div className="chatSurface">
        <Wallpaper mode={settings.wallpaper} intensity={settings.wallIntensity}
          still={settings.lowPower || !active} latest={bottom && !search ? newest?.id : null}
          outgoing={newest && own(newest)} />
      <div
        className="messages"
        ref={scroll}
        onScroll={onScroll}
        onWheel={(e) => {
          if (e.deltaY < 0 && scroll.current.scrollTop <= 100) page()
        }}
      >
        <div ref={box} className="content" style={{ '--font': (settings.scale / 100) * 15 + 'px' }}>
          {!rows.length ? (
            <div className="empty">
              {status === 'loading' ? (
                <Spin />
              ) : q ? (
                'Ничего не найдено'
              ) : p.connected ? (
                'Здесь пока нет сообщений'
              ) : (
                'Локальная история пока пуста'
              )}
            </div>
          ) : (
            <div className="older">
              {older === 'loading' ? (
                <Spin />
              ) : older === 'end' ? (
                <small>Начало доступной истории</small>
              ) : older === 'waiting' ? (
                <small>История запрошена у телефона…</small>
              ) : (
                <button onClick={() => page(true)}>
                  {older === 'request'
                    ? 'Запросить историю с телефона'
                    : older === 'failed'
                      ? 'Повторить загрузку'
                      : 'Загрузить предыдущие'}
                </button>
              )}
            </div>
          )}
          <VirtualRows
            items={rows}
            field="id"
            viewport={scroll}
            estimate={68}
            end={end}
            low={settings.lowPower}
          >
            {(m, i) => {
              const previous = rows[i - 1],
                me = own(m),
                newDay = !previous || day(previous) !== day(m),
                lead = newDay || previous.author !== m.author || m.time - previous.time > 300000
              const quoted = byId.get(m.reply) || m.quote
              const call = callInfo(m, me)
              const timestamp = (
                <span className="time" title={date(m.time).toLocaleString('ru')}>
                  {c.channels && (
                    <span title={origin(m).p.source}>
                      <Logo p={origin(m).p} size={14} />
                    </span>
                  )}
                  {clock(m.time)}
                  {me && <Delivery value={m.delivery} />}
                </span>
              )
              const body =
                m.files?.length &&
                (/^[[［].*[\]］]$/u.test(m.body) ||
                  ['Голосовое сообщение', 'Фото', 'Файл', 'Видео', 'Аудио'].includes(m.body))
                  ? ''
                  : m.body
              return (
                <div key={m.id} data-id={m.id}>
                  {newDay && (
                    <div className="day">
                      <span>{day(m)}</span>
                    </div>
                  )}
                  <div className={'line ' + (me ? 'out ' : '') + (lead ? 'lead' : '')}>
                    <div
                      className={'bubble ' + (call ? 'callBubble' : m.files?.length ? 'rich' : '')}
                      onContextMenu={(e) => actions(e, m)}
                      onDoubleClick={() => setContext({ reply: m })}
                    >
                      {group && !me && lead && <strong className="sender">{m.author}</strong>}
                      {m.forwarded && (
                        <div className="forwardLabel">
                          <Forward size={14} />
                          Пересланное сообщение
                        </div>
                      )}
                      {m.reply && (
                        <div className="quote">
                          <b>{quoted?.author || 'Ответ'}</b>
                          <span>{quoted?.body || 'Сообщение из истории'}</span>
                        </div>
                      )}
                      {(m.files || []).map((file, index) => (
                        <Media
                          key={m.id + ':' + index + ':' + file.kind}
                          {...{ file, index, p: origin(m).p, m: m.raw || m, settings }}
                        />
                      ))}
                      {!call && body && (
                        <span className="body">
                          <Text body={body} />
                        </span>
                      )}
                      {call ? <CallCard call={call}>{timestamp}</CallCard> : timestamp}
                      {m.reactions?.length > 0 && (
                        <div className="reactions">
                          {m.reactions.map((r, j) => (
                            <button key={j} onClick={() => react(m, r.emoji)}>
                              {r.emoji} {r.count}
                            </button>
                          ))}
                        </div>
                      )}
                    </div>
                    <Button
                      title="Действия с сообщением"
                      className="messageMenu"
                      onClick={(e) => actions(e, m)}
                    >
                      <ChevronDown />
                    </Button>
                  </div>
                </div>
              )
            }}
          </VirtualRows>
        </div>
      </div>
      </div>
      {!bottom && (
        <Button title="Вниз" className="toEnd" onClick={toEnd}>
          <ArrowDown />
          {c.unread > 0 && <b className="railCount">{c.unread > 99 ? '99+' : c.unread}</b>}
        </Button>
      )}
      {card && (
        <ContactCard
          {...{ c, directory, rules, settings, choose }}
          all={showBadge}
          save={saveLinks}
          close={() => showCard(false)}
        />
      )}
      <Composer
        incoming={c.channels && !q && rows.findLast((m) => !own(m))?.channel}
        {...{ p, c, settings, context, setContext, drop }}
        onSent={() => {
          find(false)
          setQ('')
          toEnd()
          refresh(true)
        }}
      />
      {drag && <div className="drop">Перетащите файл в чат</div>}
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
            <div className="reactions">
              {['👍', '❤️', '🔥', '👏', '😂', '😮'].map((emoji) => (
                <button key={emoji} onClick={() => react(menu.m, emoji)}>
                  {emoji}
                </button>
              ))}
            </div>
            <button onClick={() => setContext({ reply: menu.m })}>
              <Reply />
              Ответить
            </button>
            <button onClick={() => invoke('copy', menu.m.body || '').catch(fail)}>
              <Copy />
              Копировать
            </button>
            <button onClick={() => forwardTo(menu.m)}>
              <Forward />
              Переслать
            </button>
            <button onClick={() => cmd(menu.m, 'pin').catch(fail)}>
              <Pin />
              Закрепить
            </button>
            {own(menu.m) && !menu.m.files?.length && (
              <button onClick={() => setContext({ edit: menu.m })}>
                <Pencil />
                Изменить
              </button>
            )}
            {own(menu.m) && (
              <button
                className="red"
                onClick={() =>
                  confirm({
                    title: 'Удалить сообщение?',
                    text:
                      'Запрос на удаление будет отправлен в ' +
                      p.source +
                      '. Сообщение может исчезнуть и у собеседников.',
                    action: 'Удалить',
                    accept: () => cmd(menu.m, 'deleteMessage'),
                  })
                }
              >
                <Trash2 />
                Удалить
              </button>
            )}
          </div>
        </div>
      )}
      {prompt && <Confirm {...prompt} close={() => confirm(null)} />}
      {forward && (
        <ForwardDialog
          p={origin(forward).p}
          message={forward.raw || forward}
          close={() => forwardTo(null)}
          send={(to) =>
            command(forward, 'command', { request: { id: forward.raw?.id ?? forward.id, op: 'forward', to } })
          }
          refresh={() => refresh()}
        />
      )}
    </section>
  )
}

function ForwardDialog({ p, message, close, send, refresh }) {
  const [query, search] = useState('')
  const [selected, select] = useState([])
  const [busy, setBusy] = useState(false)
  const [done, mark] = useState([])
  const [errors, report] = useState({})
  const [copyable, allowCopy] = useState([])
  const lock = useRef(false)
  const rows = p.chats.filter((row) =>
    [chatTitle(row), row.title, row.phone, row.nickname]
      .filter(Boolean)
      .join(' ')
      .toLowerCase()
      .includes(query.trim().toLowerCase())
  )
  const targets = selected.filter((key) => p.chats.some((row) => row.key === key))
  const canCopy = targets.length > 0 && targets.every((k) => copyable.includes(k))
  async function submit(copy = false) {
    if (lock.current || !targets.length || (copy && !canCopy)) return
    const rejected = []
    lock.current = true
    setBusy(true)
    const failed = {}
    for (const to of targets) {
      try {
        if (copy) await sdk(p.slot, 'send', { key: to, text: message.body })
        else await send(to)
        mark((old) => [...old, to])
        select((old) => old.filter((k) => k !== to))
      } catch (e) {
        if (
          !copy &&
          p.source === 'MAX' &&
          !message.files?.length &&
          message.body?.trim() &&
          !message.body.startsWith('［') &&
          ['MAX_FORWARD_REJECTED', 'MAX_FORWARD_FORMAT'].includes(e.message)
        )
          rejected.push(to)
        failed[to] =
          e.message === 'UNSUPPORTED_MESSAGE' ? 'Этот тип сообщения нельзя переслать' : errorText(e)
      }
    }
    refresh()
    lock.current = false
    setBusy(false)
    if (!Object.keys(failed).length) {
      toast(
        copy
          ? 'Текст отправлен копией'
          : targets.length === 1
            ? 'Сообщение переслано'
            : 'Переслано в чаты · ' + targets.length
      )
      close()
    } else {
      allowCopy(rejected)
      report(failed)
      search('')
    }
  }
  return (
    <Dialog
      title="Кому переслать"
      close={() => {
        if (!lock.current) close()
      }}
    >
      <div className="forwardPreview">
        <small>{accountName(p)}</small>
        <span className="clip">{message.body || message.files?.[0]?.name || 'Вложение'}</span>
      </div>
      <div className="input">
        <Search />
        <input
          autoFocus
          type="search"
          aria-label="Поиск по чатам"
          placeholder="Поиск по чатам"
          value={query}
          onChange={(e) => search(e.target.value)}
        />
      </div>
      {!!targets.length && (
        <div className="chosenRecipients">
          {targets.map((key) => (
            <button disabled={busy} key={key} onClick={() => select((old) => old.filter((k) => k !== key))}>
              <span className="clip">{chatTitle(p.chats.find((row) => row.key === key))}</span>
              <X size={13} />
            </button>
          ))}
        </div>
      )}
      <div className="pickChat forwardList">
        {rows.map((row) => {
          const chosen = selected.includes(row.key),
            sent = done.includes(row.key)
          return (
            <button
              className="row"
              key={row.key}
              aria-pressed={chosen}
              disabled={busy || sent}
              onClick={() => select((old) => (chosen ? old.filter((k) => k !== row.key) : [...old, row.key]))}
            >
              <Avatar c={row} p={p} size={34} />
              <span className="stretch clip">
                {chatTitle(row)}
                {errors[row.key] && !sent && <small className="red">{errors[row.key]}</small>}
              </span>
              {sent ? 'Отправлено' : <span className="recipientMark">{chosen && <Check size={14} />}</span>}
            </button>
          )
        })}
        {!rows.length && <p>Чаты не найдены</p>}
      </div>
      {canCopy ? (
        <>
          <small>Копия будет отправлена от вашего имени без отметки о пересылке.</small>
          <button className="ghost" disabled={busy || !p.connected} onClick={() => submit(true)}>
            Отправить копию · {targets.length}
          </button>
        </>
      ) : (
        Object.keys(errors).length > 0 && (
          <small role="alert">Часть отправок не подтверждена. Проверьте чаты перед повтором.</small>
        )
      )}
      <button className="primary" disabled={!targets.length || busy || !p.connected} onClick={() => submit()}>
        {busy ? <Spin /> : <Forward />}
        {!p.connected
          ? 'Нет связи'
          : busy
            ? 'Пересылаем…'
            : 'Переслать' + (targets.length ? ' · ' + targets.length : '')}
      </button>
    </Dialog>
  )
}
