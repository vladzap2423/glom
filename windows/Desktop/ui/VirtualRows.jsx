import { useLayoutEffect, useMemo, useRef, useState, memo } from 'react'
import { flushSync } from 'react-dom'

const Row = memo(function Row({ render, item, index }) {
  return render(item, index)
})

// Keep the scroll extent in two spacers. Measure real message heights, including
// replies, date separators and media, and reuse them when scrolling back.
export function VirtualRows({ items, field, viewport, end, estimate, low, children }) {
  const box = useRef(null)
  const heights = useRef(new Map())
  const [range, setRange] = useState(null)
  const [revision, measure] = useState(0)
  const count = items.length
  const previousWindow = useRef(null)
  const buffer = low && !end ? 480 : 720
  const offsets = useMemo(() => {
    const result = [0]
    for (const item of items)
      result.push(result.at(-1) + ((end && heights.current.get(item[field])) || estimate))
    return result
  }, [items, field, end, estimate, revision])
  const size = end && count <= 48 ? count : range?.size || (low ? 24 : 36)
  let start = previousWindow.current?.range === range ? previousWindow.current.start : range?.start || 0
  if (end && previousWindow.current?.items !== items) {
    const old = previousWindow.current
    if (end.current || !old?.items.length) start = count - size
    else start = items.findIndex((m) => m.id === old.id)
  }

  start = Math.max(0, Math.min(start, count - size))
  const stop = Math.min(count, start + size)
  const [media, setMedia] = useState([])
  const pins = [...new Set([...(range?.pins || []), ...media])]
  const indices = []
  for (let i = start; i < stop; i++) indices.push(i)
  for (const id of pins) {
    const index = items.findIndex((item) => item[field] === id)
    if (index >= 0 && (index < start || index >= stop)) indices.push(index)
  }
  if (pins.length) indices.sort((a, b) => a - b)

  useLayoutEffect(() => {
    previousWindow.current = { items, start, range, id: items[start]?.[field] }
    const root = viewport.current,
      list = box.current
    if (!root || !count) return
    const origin = list.getBoundingClientRect().top - root.getBoundingClientRect().top + root.scrollTop
    function update(sync) {
      const top = root.scrollTop - origin
      const bottom = top + root.clientHeight
      if (
        (!start || top >= offsets[start] + buffer / 3) &&
        (stop === count || bottom <= offsets[stop] - buffer / 3)
      )
        return
      let lo = 0,
        hi = count
      while (lo < hi) {
        const mid = (lo + hi) >> 1
        if (offsets[mid + 1] < top - buffer) lo = mid + 1
        else hi = mid
      }
      let last = lo
      while (last < count && offsets[last] < bottom + buffer) last++
      const length = Math.max(low && !end ? 24 : 36, last - lo)
      const first = Math.max(0, Math.min(lo, count - length))
      if (first === start && Math.min(count, first + length) === stop) return
      const keep = []
      for (const node of list.children) {
        if (node.matches(':focus-within') || node.querySelector('[data-keep=true],dialog[open]')) {
          const index = indices[Number(node.dataset.windowRow)]
          if (index != null) keep.push(items[index][field])
        }
      }
      const apply = () => setRange({ start: first, size: length, pins: keep })
      if (sync) flushSync(apply)
      else apply()
    }
    // A prepend can replace the visible window before a scroll event arrives.
    const mediaObserver = new MutationObserver(() => {
      const active = [...list.querySelectorAll('[data-keep=true]')]
        .map((node) => node.closest('[data-id]')?.dataset.id)
        .filter(Boolean)
      setMedia(active)
    })
    if (end) mediaObserver.observe(list, { subtree: true, attributes: true, attributeFilter: ['data-keep'] })
    const scroll = () => update(true)
    root.addEventListener('scroll', scroll, { passive: true })
    const observer = new ResizeObserver((entries) => {
      let changed = false
      for (const entry of entries) {
        if (entry.target === root) continue
        const id = items[indices[Number(entry.target.dataset.windowRow)]].id
        const h = entry.borderBoxSize[0].blockSize
        if (h > 0 && heights.current.get(id) !== h) {
          heights.current.set(id, h)
          changed = true
        }
      }
      if (changed) measure((n) => n + 1)
      update(false)
    })
    observer.observe(root)
    let k = 0
    for (const node of list.children) {
      if (node.hasAttribute('data-gap')) continue
      node.dataset.windowRow = k++
      if (end) observer.observe(node)
    }
    return () => {
      mediaObserver.disconnect()
      observer.disconnect()
      root.removeEventListener('scroll', scroll)
    }
  }, [items, start, stop, range, offsets, buffer, viewport, end, field, count, media])
  const nodes = []
  let previous = 0
  function gap(to) {
    if (to > previous)
      nodes.push(
        <div
          key={'gap:' + previous}
          data-gap=""
          aria-hidden="true"
          style={{ height: offsets[to] - offsets[previous] }}
        />
      )
  }
  for (const i of indices) {
    gap(i)
    nodes.push(<Row key={'item:' + items[i][field]} render={children} item={items[i]} index={i} />)
    previous = i + 1
  }
  gap(count)
  return (
    <div ref={box} className="windowRows" data-total={count}>
      {nodes}
    </div>
  )
}
