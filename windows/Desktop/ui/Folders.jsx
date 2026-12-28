import { useState, useRef, useLayoutEffect } from 'react'
import {
  Folder,
  BriefcaseBusiness,
  House,
  Heart,
  Users,
  Contact,
  Bot,
  Newspaper,
  MessageCircle,
  Star,
  GraduationCap,
  BookOpen,
  ShoppingBag,
  Car,
  Plane,
  Gamepad2,
  Music,
  Camera,
  Film,
  CodeXml,
  Stethoscope,
  Wallet,
  Landmark,
  Globe,
  Trophy,
  Dog,
  Coffee,
  Gift,
  Package,
  Shield,
  Smile,
  Bookmark,
  Monitor,
  Mail,
  Music2,
  School,
  MapPin,
  CalendarDays,
  Utensils,
  Palette,
  Check,
  Search,
  Trash2,
  Pencil,
  FolderPlus,
} from 'lucide-react'
import { Dialog, Avatar, chatTitle, invoke, errorText } from './shared'
const icons = {
  Folder,
  BriefcaseBusiness,
  House,
  Heart,
  Users,
  Contact,
  Bot,
  Newspaper,
  MessageCircle,
  Star,
  GraduationCap,
  BookOpen,
  ShoppingBag,
  Car,
  Plane,
  Gamepad2,
  Music,
  Camera,
  Film,
  CodeXml,
  Stethoscope,
  Wallet,
  Landmark,
  Globe,
  Trophy,
  Dog,
  Coffee,
  Gift,
  Package,
  Shield,
  Smile,
  Bookmark,
  Monitor,
  Mail,
  Music2,
  School,
  MapPin,
  CalendarDays,
  Utensils,
  Palette,
}
const names =
  'Папка|Работа|Дом|Семья|Группы|Контакты|Боты|Новости|Общение|Избранное|Учёба|Книги|Покупки|Авто|Поездки|Игры|Музыка|Фото|Кино|Разработка|Здоровье|Финансы|Организации|Интернет|Спорт|Питомцы|Отдых|Подарки|Заказы|Безопасность|Друзья|На потом|Техника|Почта|Концерты|Школа|Места|События|Еда|Творчество'.split(
    '|'
  )
const colors = ['#287de0', '#8754db', '#c38212', '#148673', '#c74c78', '#54627d', '#c95d33', '#558d38']
export const countUnread = (chats) => chats.reduce((n, c) => n + Math.max(0, Number(c.unread) || 0), 0)
export function Count({ chats }) {
  const n = countUnread(chats)
  return n > 0 ? (
    <b className="railCount" aria-label={'Непрочитанных ' + n}>
      {n > 99 ? '99+' : n}
    </b>
  ) : null
}
function FolderButton({ folder, p, active, select, menu }) {
  const [top, set] = useState(null)
  const Icon = icons[folder.icon] || Folder
  const keys = new Set(folder.keys),
    chats = p.chats.filter((c) => keys.has(c.key))
  const show = (e) =>
    set(Math.max(42, Math.min(innerHeight - 86, e.currentTarget.getBoundingClientRect().top - 18)))
  return (
    <button
      aria-label={folder.name}
      aria-pressed={active}
      className="folderIcon"
      data-plain={folder.noBackground || undefined}
      style={{ '--folder-color': folder.color }}
      onClick={() => {
        set(null)
        select(folder.id)
      }}
      onContextMenu={(e) => {
        set(null)
        menu(e, p, folder)
      }}
      onFocus={(e) => {
        if (e.currentTarget.matches(':focus-visible')) show(e)
      }}
      onBlur={() => set(null)}
      onMouseEnter={show}
      onMouseLeave={() => set(null)}
      onKeyDown={(e) => {
        if (e.key === 'Escape') set(null)
      }}
    >
      <Icon size={17} />
      <Count chats={chats} />
      {top !== null && (
        <span className="profileHint" role="tooltip" style={{ top }}>
          <strong>{folder.name}</strong>
          <small>
            Чатов · {chats.length}　Непрочитанных · {countUnread(chats)}
          </small>
        </span>
      )}
    </button>
  )
}
// Measurements are in the SVG coordinate system. Keep the same continuous path
// for the dim outline and all moving layers, including the badge shoulders.
function outlinePath(height, account, folders) {
  let d = 'M17 1.5'
  if (account) {
    const radius = account.height / 2 + 3
    const left = account.left + account.height / 2
    const right = account.right - account.height / 2
    const cy = account.cy,
      top = cy - radius
    const tangent = radius / Math.SQRT2
    d += `H${Math.max(17, left - 14)} C${left - 6} 1.5 ${left - 7} ${top} ${left} ${top}
         H${right} A${radius} ${radius} 0 0 1 ${right + tangent} ${cy + tangent}
         Q48.5 ${cy + 2 * tangent + right - 48.5} 48.5 ${cy + radius + 4}`
  } else d += 'H33Q48.5 1.5 48.5 17'
  if (height <= 67) return d + 'V33Q48.5 48.5 33 48.5H17Q1.5 48.5 1.5 33V17Q1.5 1.5 17 1.5Z'
  const bottom = height + 1.5
  let y = 42,
    x = 48.5
  for (const badge of folders) {
    if (badge.cy + 14 > bottom - 6) break
    const cx = badge.right + 3,
      cy = badge.cy
    const start = Math.max(y, cy - 16)
    d += `V${start} C${x} ${start + 6} ${cx} ${cy - 7} ${cx} ${cy}
         C${cx} ${cy + 7} 44.5 ${cy + 9} 44.5 ${cy + 16}`
    y = cy + 16
    x = 44.5
  }
  if (x === 48.5) d += 'V42Q48.5 48 46.5 51Q44.5 54 44.5 58'
  return (
    d +
    'V' +
    Math.max(x === 48.5 ? 58 : y, bottom - 12) +
    ' Q44.5 ' +
    bottom +
    ' 32.5 ' +
    bottom +
    'H17.5q-12 0 -12 -12V58Q5.5 54 3.5 51Q1.5 48 1.5 42V17Q1.5 1.5 17 1.5Z'
  )
}
export function Outline({ sample = false, profile }) {
  const ref = useRef()
  const [{ height, d }, set] = useState({
    height: 46,
    d: sample
      ? 'M13 1.5H27Q38.5 1.5 38.5 13V27Q38.5 38.5 27 38.5H13Q1.5 38.5 1.5 27V13Q1.5 1.5 13 1.5Z'
      : outlinePath(46, null, []),
  })
  useLayoutEffect(() => {
    if (sample) return
    const svg = ref.current,
      parent = svg.parentElement
    const account = parent.querySelector('.profile .railCount')
    const folders = [...parent.querySelectorAll('.folderIcon .railCount')]
    const measure = () => {
      const origin = svg.getBoundingClientRect()
      const box = (el) => {
        const r = el.getBoundingClientRect()
        return {
          height: r.height,
          left: r.left - origin.left,
          right: r.right - origin.left,
          cy: r.top - origin.top + r.height / 2,
        }
      }
      const height = parent.offsetHeight
      const d = outlinePath(height, account && box(account), folders.map(box))
      set((old) => (old.d === d && old.height === height ? old : { height, d }))
    }
    const observer = new ResizeObserver(measure)
    for (const el of [parent, account, ...folders]) if (el) observer.observe(el)
    measure()
    return () => observer.disconnect()
  }, [sample, profile])
  return (
    <svg
      ref={ref}
      className="folderContour"
      width={sample ? 40 : 50}
      height={sample ? 40 : height + 4}
      style={{ '--lap': Math.max(6, 5 + height / 48) + 's' }}
      aria-hidden="true"
      fill="none"
      stroke="var(--outline-color)"
      strokeWidth="1"
    >
      <path d={d} className="outlineBase" />
      {/* All arcs share a centre so the wave fades equally in both directions. */}
      <g className="outlineWave" strokeLinecap="round">
        {[68, 60, 52, 44, 36, 28, 20, 12].map((length) => (
          <path
            key={length}
            className="orbit"
            d={d}
            pathLength="100"
            strokeDasharray={length + ' ' + (100 - length)}
            style={{
              '--offset': length / 2 + 'px',
              '--end-offset': length / 2 - 100 + 'px',
            }}
          />
        ))}
      </g>
    </svg>
  )
}
export function FolderStack({ p, open, active, select, menu, children, simple }) {
  const folders = p.folders || []
  return (
    <div className={'profileStack' + (open ? ' expanded' : '')}>
      {children}
      {open && !simple && <Outline profile={p} />}
      <div className="folderTrack" inert={!open}>
        <div className="folderClip">
          {folders.map((f) => (
            <FolderButton
              key={f.id}
              p={p}
              folder={f}
              active={active === f.id}
              select={select}
              menu={menu}
            />
          ))}
        </div>
      </div>
    </div>
  )
}
export function FolderMenu({ data, edit, close }) {
  const { x, y, p, folder } = data
  return (
    <div
      className="shield"
      onClick={close}
      onContextMenu={(e) => {
        e.preventDefault()
        close()
      }}
    >
      <div className="menu" style={{ left: x, top: y }}>
        {folder && (
          <button onClick={() => edit({ p, folder })}>
            <Pencil />
            Изменить папку
          </button>
        )}
        <button onClick={() => edit({ p })}>
          <FolderPlus />
          Создать папку
        </button>
      </div>
    </div>
  )
}
export function FolderEditor({ p, folder, close, chatKey }) {
  const [name, setName] = useState(folder?.name || ''),
    [icon, pick] = useState(folder?.icon || 'Folder'),
    [color, paint] = useState(folder?.color || colors[(p.folders?.length || 0) % colors.length])
  const [noBackground, plain] = useState(folder?.noBackground ?? false)
  const [keys, choose] = useState(folder?.keys || (chatKey ? [chatKey] : [])),
    [query, search] = useState(''),
    [busy, wait] = useState(false),
    [error, warn] = useState(''),
    [removing, remove] = useState(false)
  const rows = p.chats.filter((c) =>
    [chatTitle(c), c.title, c.phone].join(' ').toLowerCase().includes(query.trim().toLowerCase())
  )
  async function submit() {
    if (busy) return
    wait(true)
    try {
      await invoke('folder', {
        slot: p.slot,
        id: folder?.id,
        keys,
        name,
        icon,
        color,
        noBackground,
        remove: removing,
      })
      close()
    } catch (e) {
      warn(errorText(e))
      wait(false)
    }
  }
  return (
    <Dialog title={removing ? 'Удалить папку?' : folder ? 'Изменить папку' : 'Новая папка'} close={close}>
      {removing ? (
        <p>Папка «{folder.name}» будет удалена. Все чаты останутся на месте.</p>
      ) : (
        <div className="folderForm">
          <input
            autoFocus
            aria-label="Название папки"
            placeholder="Название папки"
            maxLength={48}
            value={name}
            onChange={(e) => setName(e.target.value)}
          />
          <div className="folderChoices">
            {Object.entries(icons).map(([k, I], i) => (
              <button
                key={k}
                title={names[i]}
                aria-pressed={icon === k}
                data-plain={(noBackground && icon === k) || undefined}
                style={
                  icon === k
                    ? { '--folder-color': color, background: noBackground ? 'transparent' : color }
                    : undefined
                }
                onClick={() => {
                  pick(k)
                  if (!name || name === names[Object.keys(icons).indexOf(icon)]) setName(names[i])
                }}
              >
                <I size={18} />
              </button>
            ))}
          </div>
          <div className="folderPaint">
            <div className="bubblePalette">
              {colors.map((c, i) => (
                <button
                  title={
                    [
                      'Синий',
                      'Фиолетовый',
                      'Золотой',
                      'Мятный',
                      'Розовый',
                      'Серый',
                      'Оранжевый',
                      'Зелёный',
                    ][i]
                  }
                  key={c}
                  aria-pressed={c === color}
                  style={{ background: c, color: 'white' }}
                  onClick={() => paint(c)}
                >
                  {color === c && <Check size={15} />}
                </button>
              ))}
            </div>
            <label className="plainToggle">
              <input type="checkbox" checked={noBackground} onChange={(e) => plain(e.target.checked)} />
              Без фона
            </label>
          </div>
          <div className="input">
            <Search />
            <input
              placeholder="Найти чат или группу"
              value={query}
              onChange={(e) => search(e.target.value)}
            />
          </div>
          <div className="pickChat folderRows">
            {rows.map((c) => (
              <button
                key={c.key}
                className="row"
                aria-pressed={keys.includes(c.key)}
                onClick={() =>
                  choose((old) =>
                    old.includes(c.key) ? old.filter((k) => k !== c.key) : [...old, c.key]
                  )
                }
              >
                <Avatar c={c} p={p} size={30} />
                <span className="clip stretch">{chatTitle(c)}</span>
                <span className="recipientMark">{keys.includes(c.key) && <Check size={14} />}</span>
              </button>
            ))}
            {!rows.length && <small>Нет подходящих чатов</small>}
          </div>
        </div>
      )}
      {error && <small role="alert">{error}</small>}
      <div className="actions">
        {folder && !removing && (
          <button className="icon red" title="Удалить папку" onClick={() => remove(true)}>
            <Trash2 />
          </button>
        )}
        <button
          disabled={busy || !name.trim()}
          className={removing ? 'danger' : 'primary'}
          onClick={submit}
        >
          {removing ? 'Удалить папку' : 'Сохранить · ' + keys.length}
        </button>
      </div>
    </Dialog>
  )
}

export function ChatFolders({ chat, close, create }) {
  const folders = chat.p.folders || []
  const [ids, set] = useState(() => folders.filter((f) => f.keys.includes(chat.key)).map((f) => f.id))
  const [busy, wait] = useState(false),
    [error, warn] = useState('')
  const dirty = folders.some((f) => ids.includes(f.id) !== f.keys.includes(chat.key))
  async function save() {
    if (busy) return
    wait(true)
    try {
      await invoke('folder', { slot: chat.p.slot, chatKey: chat.key, folderIds: ids })
      close()
    } catch (e) {
      warn(errorText(e))
      wait(false)
    }
  }
  return (
    <Dialog
      title="Папки чата"
      close={() => {
        if (!busy) close()
      }}
    >
      <div className="row">
        <Avatar c={chat} p={chat.p} size={34} />
        <strong className="stretch clip">{chatTitle(chat)}</strong>
      </div>
      {folders.length ? (
        <div className="pickChat forwardList chatFolders">
          {folders.map((f) => {
            const Icon = icons[f.icon] || Folder,
              selected = ids.includes(f.id)
            return (
              <button
                key={f.id}
                className="row"
                aria-pressed={selected}
                disabled={busy}
                onClick={() => set(selected ? ids.filter((id) => id !== f.id) : [...ids, f.id])}
              >
                <Icon size={20} color={f.color} />
                <span className="stretch clip">{f.name}</span>
                <span className="recipientMark">{selected && <Check size={14} />}</span>
              </button>
            )
          })}
        </div>
      ) : (
        <small>Создайте первую папку для этого аккаунта. Чат уже будет выбран.</small>
      )}
      {error && <small role="alert">{error}</small>}
      <div className="actions">
        {!dirty && (
          <button className="row" onClick={create}>
            <FolderPlus size={18} />
            Создать папку
          </button>
        )}
        {!!folders.length && (
          <button className="primary" disabled={!dirty || busy} onClick={save}>
            Сохранить · {ids.length}
          </button>
        )}
      </div>
    </Dialog>
  )
}
