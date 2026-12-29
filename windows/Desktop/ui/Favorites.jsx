import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { ChevronDown, ChevronUp } from 'lucide-react'
import { VirtualRows } from './VirtualRows'
import { invoke, fail } from './shared'

const clamp = (n) => Math.max(1, Math.min(5, n))

export function Favorites({ items, settings, icons, searching, pin, reorder, children, empty }) {
  const box = useRef(),
    rail = useRef(),
    scroll = useRef(),
    divider = useRef()
  const hover = useRef(),
    leave = useRef(),
    gesture = useRef(),
    blocked = useRef(false)
  const [locked, lock] = useState(false),
    [peek, show] = useState(false)
  const [insert, mark] = useState(null)
  const [drag, dragging] = useState(null),
    [preview, resize] = useState(null)
  const [order, freeze] = useState(null),
    [limit, setLimit] = useState(5)
  const low = settings.lowPower
  const height = icons ? 65 : settings.density === 'compact' ? 57 : 69
  const count = settings.favoriteRows || 3
  const active = !searching && items.some((c) => c.pref.pinned)
  const ordered = order
    ? [...items].sort((a, b) => (order.get(a.key) ?? Infinity) - (order.get(b.key) ?? Infinity))
    : items
  const pins = active ? ordered.filter((c) => c.pref.pinned) : []
  const rest = active ? ordered.filter((c) => !c.pref.pinned) : ordered
  const visible = Math.min(preview ?? count, limit, pins.length)
  const hidden = pins.length - visible
  const unread = pins.slice(visible).filter((c) => c.unread).length
  const open = hidden > 0 && (locked || (peek && !low))
  const expanded = Math.min(limit, pins.length)
  const rows = open || (preview !== null && (peek || locked)) ? expanded : visible
  const display = pins.slice()
  const incoming = drag && !drag.pref.pinned
  if (drag && (!active || insert !== null)) {
    const source = pins.findIndex(row => row.key === drag.key)
    if (source >= 0) display.splice(source, 1)
    display.splice(source >= 0 && insert > source ? insert - 1 : insert ?? 0, 0, null)
  }
  const oldHead = useRef()
  const entering = useRef()
  useLayoutEffect(() => {
    const key = entering.current
    if (!key || !pins.some((c) => c.key === key)) return
    entering.current = null
    if (low || matchMedia('(prefers-reduced-motion: reduce)').matches) return
    const index = pins.findIndex((c) => c.key === key)
    rail.current?.children[index]?.animate(
      [
        { opacity: 0.35, transform: 'translateY(8px)' },
        { opacity: 1, transform: 'none' },
      ],
      { duration: 190 }
    )
    divider.current?.animate([{ color: 'var(--accent)' }, { color: 'var(--muted)' }], { duration: 600 })
  }, [items, low])
  const save = (n) => invoke('setting', { key: 'favoriteRows', value: clamp(n) }).catch(fail)
  function stopHover() {
    clearTimeout(hover.current)
    clearTimeout(leave.current)
  }
  useLayoutEffect(() => {
    const observer = new ResizeObserver(([entry]) =>
      setLimit(Math.max(1, Math.floor((entry.contentRect.height * 0.6) / height)))
    )
    observer.observe(box.current)
    return () => observer.disconnect()
  }, [height])
  useEffect(
    () => () => {
      stopHover()
      gesture.current?.()
    },
    []
  )
  useEffect(() => {
    if (!active || (!hidden && preview === null) || low) {
      stopHover()
      show(false)
      lock(false)
    }
  }, [active, hidden, low, preview])
  useLayoutEffect(() => {
    if (rail.current && !open && !low) rail.current.scrollTop = 0
  }, [open, pins[0]?.key, height, low, !!drag])
  useEffect(() => {
    const head = pins.map((c) => [c.key, c.lastTime, c.unread])
    const old = oldHead.current
    oldHead.current = head
    if (!old || low || !divider.current || matchMedia('(prefers-reduced-motion: reduce)').matches) return
    if (
      head.some(
        ([key, t, n]) => n && old.slice(visible).some(([k, time, u]) => k === key && (t > time || n > u))
      )
    )
      divider.current.animate([{ color: 'var(--accent)' }, { color: 'var(--muted)' }], { duration: 800 })
  }, [items, low, visible])

  // Only watch pointer motion for the duration of a press, even if it leaves the sidebar.
  function track(e, move, finish) {
    const id = e.pointerId
    function end(event) {
      if (event.type === 'blur' && event.target !== window) return
      if (event.pointerId != null && event.pointerId !== id) return
      if (event.type === 'keydown' && event.key !== 'Escape') return
      window.removeEventListener('pointermove', move)
      for (const name of ['pointerup', 'pointercancel', 'keydown', 'blur'])
        window.removeEventListener(name, end, true)
      gesture.current = null
      finish(event.type === 'pointerup' ? event : null)
    }
    gesture.current = () => end({ type: 'cancel' })
    window.addEventListener('pointermove', move)
    for (const name of ['pointerup', 'pointercancel', 'keydown', 'blur'])
      window.addEventListener(name, end, true)
  }
  function press(e, c) {
    if (e.button !== 0 || !e.isPrimary || gesture.current || searching) return
    stopHover()
    const node = e.currentTarget,
      bounds = node.getBoundingClientRect()
    let x = e.clientX,
      y = e.clientY,
      ghost,
      moved = false
    let autoScroll,
      direction = 0
    const source = pins.findIndex((row) => row.key === c.key)
    function insertion(py) {
      const area = rail.current
      if (!area || !pins.length || c.pref.favoriteFirst) return null
      const top = area.getBoundingClientRect().top
      const index = Math.max(
        pins[0]?.pref.favoriteFirst ? 1 : 0,
        Math.min(pins.length, source < 0 ? Math.floor((py - top + area.scrollTop) / height) : Math.round((py - top + area.scrollTop) / height))
      )
      return source >= 0 && (index === source || index === source + 1) ? null : index
    }
    function aim(event) {
      if (!rail.current || c.pref.favoriteFirst) return
      const area = rail.current
      const r = area.getBoundingClientRect()
      const inside =
        moved &&
        event.clientX >= r.left &&
        event.clientX < r.right &&
        event.clientY >= r.top &&
        event.clientY < r.bottom
      const py = event.clientY
      mark(inside ? insertion(py) : null)
      const edge =
        inside && area.scrollHeight > area.clientHeight
          ? py < r.top + 16
            ? -1
            : py > r.bottom - 16
              ? 1
              : 0
          : 0
      if (direction === edge) return
      direction = edge
      clearInterval(autoScroll)
      if (edge)
        autoScroll = setInterval(() => {
          const before = area.scrollTop
          area.scrollTop += edge * height
          mark(insertion(py))
          if (area.scrollTop === before) clearInterval(autoScroll)
        }, 350)
    }
    const hold = setTimeout(() => {
      if (!node.isConnected) return
      blocked.current = true
      ghost = node.cloneNode(true)
      ghost.classList.add('favoriteGhost')
      ghost.setAttribute('aria-hidden', 'true')
      ghost.inert = true
      ghost.style.width = node.offsetWidth + 'px'
      box.current.appendChild(ghost)
      position(x, y)
      dragging(c)
    }, 200)
    function position(px, py) {
      ghost.style.transform = 'translate3d(' + (px + 10) + 'px,' + (py + 8) + 'px,0)'
    }
    function target(event) {
      const area = c.pref.pinned ? scroll.current : rail.current
      if (!area || !event || !moved) return false
      const r = area.getBoundingClientRect()
      return (
        event.clientX >= r.left &&
        event.clientX <= r.right &&
        event.clientY >= r.top &&
        event.clientY < r.bottom
      )
    }
    track(
      e,
      (event) => {
        if (event.pointerId !== e.pointerId || !(event.buttons & 1)) return
        if (!ghost) {
          x = event.clientX
          y = event.clientY
          if (x < bounds.left || x >= bounds.right || y < bounds.top || y >= bounds.bottom) clearTimeout(hold)
          return
        }
        if (Math.hypot(event.clientX - x, event.clientY - y) > 3) moved = true
        position(event.clientX, event.clientY)
        aim(event)
        box.current.classList.toggle('overTarget', target(event))
      },
      (event) => {
        clearTimeout(hold)
        if (!ghost) {
          if (!box.current?.matches(':hover')) {
            freeze(null)
            show(false)
          }
          return
        }
        clearInterval(autoScroll)
        mark(null)
        const dest =
          event && moved && rail.current?.contains(document.elementFromPoint(event.clientX, event.clientY))
            ? insertion(event.clientY)
            : null
        ghost.remove()
        box.current?.classList.remove('overTarget')
        dragging(null)
        freeze(null)
        show(false)
        if (dest !== null) {
          const next = pins.slice()
          if (source >= 0) next.splice(source, 1)
          next.splice(source >= 0 && dest > source ? dest - 1 : dest, 0, c)
          freeze(new Map(next.map((row, i) => [row.key, i])))
          reorder(c, next).finally(() => freeze(null))
        } else if (target(event)) {
          if (!c.pref.pinned) entering.current = c.key
          pin(c)
        }
        // Suppress the click synthesized by the same pointer release.
        setTimeout(() => {
          blocked.current = false
        }, 0)
      }
    )
  }
  function resizeStart(e) {
    if (e.button !== 0 || gesture.current) return
    e.preventDefault()
    stopHover()
    const start = e.clientY
    let next = visible
    resize(next)
    track(
      e,
      (event) => {
        next = clamp(visible + Math.round((event.clientY - start) / height))
        resize(next)
      },
      (event) => {
        resize(null)
        if (!box.current?.matches(':hover')) freeze(null)
        if (event && next !== visible) {
          save(next)
          lock(false)
          show(false)
        } else if (!locked && !box.current?.matches(':hover')) show(false)
      }
    )
  }
  function enterPinned() {
    stopHover()
    if (!low && hidden && !gesture.current && !open) hover.current = setTimeout(() => show(true), 250)
  }
  function exitPinned() {
    clearTimeout(hover.current)
    if (!gesture.current && peek) leave.current = setTimeout(() => show(false), 500)
  }
  function row(c, i, total, pinned) {
    return children(c, i, total, {
      'data-moving': drag?.key === c.key || undefined,
      onPointerDown: (e) => press(e, c),
      onDragStart: (e) => e.preventDefault(),
      onPointerEnter: () => {
        if (!blocked.current && !gesture.current && !order) freeze(new Map(items.map((item, index) => [item.key, index])))
        if (pinned) enterPinned()
      },
      onPointerLeave: () => clearTimeout(hover.current),
    })
  }
  return (
    <div
      ref={box}
      className="conversationLists"
      data-drag={drag ? (drag.pref.pinned ? 'out' : 'in') : undefined}
      onPointerLeave={() => {
        if (!gesture.current) freeze(null)
      }}
      onClickCapture={(e) => {
        if (blocked.current) {
          e.preventDefault()
          e.stopPropagation()
        }
      }}
    >
      {(active || drag) && (
        <div
          className="favoriteBlock"
          onPointerLeave={exitPinned}
          onPointerEnter={() => clearTimeout(leave.current)}
        >
          <div
            className="favoriteRail"
            ref={rail}
            data-scroll={low || open || !!drag || undefined}
            style={{
              height: (active ? Math.min(limit, rows + (incoming && insert !== null ? 1 : 0)) : 1) * height,
              transition: preview !== null || low || drag ? 'none' : undefined,
            }}
          >
            {display.map((c, i) => !c ? (
              <div key="preview" className="favoritePreview" inert style={{ height }}>
                {children({ ...drag, pref: { ...drag.pref, pinned: true } }, i, display.length, {})}
              </div>
            ) : (
              <div
                key={c.key}
                style={{ height }}
                inert={!low && !open && !drag && i >= visible}
              >
                {row(c, i, pins.length, true)}
              </div>
            ))}
          </div>
          <div className="favoriteLine" inert={!active} ref={divider} onPointerEnter={stopHover}>
            <div
              className="favoriteGrip"
              role="separator"
              aria-label="Высота избранного"
              aria-orientation="horizontal"
              aria-valuemin={1}
              aria-valuemax={5}
              aria-valuenow={preview ?? count}
              title="Потяните для изменения высоты · Двойной щелчок — 3 чата"
              tabIndex={0}
              onPointerDown={resizeStart}
              onDoubleClick={() => {
                save(3)
                lock(false)
                show(false)
              }}
              onKeyDown={(e) => {
                if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) {
                  e.preventDefault()
                  save(e.key === 'Home' ? 1 : e.key === 'End' ? 5 : count + (e.key === 'ArrowDown' ? 1 : -1))
                }
              }}
            />
            {preview !== null ? (
              <span>
                {icons ? '' : 'Показывать '}
                {preview}
              </span>
            ) : (
              hidden > 0 && (
                <button
                  aria-expanded={open}
                  aria-pressed={locked}
                  title={locked ? 'Свернуть избранное' : 'Раскрыть и зафиксировать избранное'}
                  onClick={() => {
                    stopHover()
                    show(false)
                    lock(!locked)
                  }}
                >
                  {open ? <ChevronUp /> : <ChevronDown />}
                  {open
                    ? icons
                      ? ''
                      : locked
                        ? 'Свернуть'
                        : 'Зафиксировать'
                    : (icons ? '' : 'Ещё ') + hidden}
                  {!open && unread > 0 && <b>{unread}</b>}
                </button>
              )
            )}
          </div>
        </div>
      )}
      <div className="chatList" ref={scroll}>
        {rest.length ? (
          <VirtualRows items={rest} field="key" viewport={scroll} low={low} estimate={height}>
            {(c, i) => row(c, i, rest.length, false)}
          </VirtualRows>
        ) : !items.length ? (
          empty
        ) : null}
      </div>
    </div>
  )
}
