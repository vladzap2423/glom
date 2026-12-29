import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { ChevronDown, ChevronUp, Pin } from 'lucide-react'
import { VirtualRows } from './VirtualRows'
import { invoke, fail } from './shared'

const clamp = (n) => Math.max(1, Math.min(5, n))

export function Favorites({ items, settings, icons, searching, pin, children, empty }) {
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
  }, [open, pins[0]?.key, height, low])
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
      x = e.clientX,
      y = e.clientY
    let ghost,
      moved = false
    const hold = setTimeout(() => {
      blocked.current = true
      ghost = node.cloneNode(true)
      ghost.classList.add('favoriteGhost')
      ghost.setAttribute('aria-hidden', 'true')
      ghost.inert = true
      ghost.style.width = node.offsetWidth + 'px'
      box.current.appendChild(ghost)
      position(x, y)
      dragging(c)
    }, 350)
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
        if (event.pointerId !== e.pointerId) return
        if (Math.hypot(event.clientX - x, event.clientY - y) > 5) moved = true
        if (!ghost) {
          if (moved) clearTimeout(hold)
          return
        }
        position(event.clientX, event.clientY)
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
        ghost.remove()
        box.current?.classList.remove('overTarget')
        dragging(null)
        freeze(null)
        show(false)
        if (target(event)) {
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
      onPointerDown: (e) => press(e, c),
      onDragStart: (e) => e.preventDefault(),
      onPointerEnter: () => {
        if (!gesture.current && !order) freeze(new Map(items.map((item, index) => [item.key, index])))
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
      {active ? (
        <div
          className="favoriteBlock"
          onPointerLeave={exitPinned}
          onPointerEnter={() => clearTimeout(leave.current)}
        >
          <div
            className="favoriteRail"
            ref={rail}
            data-scroll={low || open || undefined}
            style={{
              height: rows * height,
              transition: preview !== null || low || drag ? 'none' : undefined,
            }}
          >
            {pins.map((c, i) => (
              <div key={c.key} style={{ height }} inert={!low && !open && i >= visible}>
                {row(c, i, pins.length, true)}
              </div>
            ))}
          </div>
          <div className="favoriteLine" ref={divider} onPointerEnter={stopHover}>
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
      ) : (
        drag && (
          <div ref={rail} className="favoriteDrop">
            <Pin size={17} />
            {!icons && 'Добавить в избранное'}
          </div>
        )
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
